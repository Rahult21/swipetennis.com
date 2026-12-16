import {ClubDoubles} from './club-doubles.mjs';
import {eliminationTournament, tournamentIdleTime, completedScore, cupError, cheerText, matchSocket, createCup, joinCup, startCup, advanceCup, recordResult, forfeitMatch, publicCup} from './cup-rules.mjs';
import {writeClubMatches} from './clubs.mjs';
import {eligibleSTMatch, settleSTMatch, ratingFor} from './st-ratings.mjs';
import {attachBotProfiles, refreshBotRatings, eligibleBotMatch, observeBotSnapshot, settleBotMatch} from './bot-profiles.mjs';
import {attachAvatarBots} from './avatar-bots.mjs';
import {shown} from './st-rating-policy.mjs';

const needsRating = (cup, game) => !game.stSettled && (eligibleSTMatch(cup,game) || eligibleBotMatch(cup,game));

const json = (value, status = 200) => Response.json(value, {status, headers: {'Cache-Control': 'no-store'}});
const reconnectWindow = 60000;

// One durable room serializes each cup's roster, bracket and match results. Native
// peers relay controls through it; the first human in a match owns its simulation.
// Ratings are settled by the service; the court simulation remains peer-authoritative.
export class CupRoom {
  constructor(ctx, env) {
    this.doubles = new ClubDoubles(ctx,env.DB);
    this.ctx = ctx; this.env = env; this.cup = null;
    ctx.blockConcurrencyWhile(async () => { this.cup = await ctx.storage.get('cup') ?? null; });
  }
  sockets(matchID) {
    return this.ctx.getWebSockets().filter(ws => ws.readyState === 1 && (!matchID || ws.deserializeAttachment()?.matchID === matchID));
  }
  send(ws, value) { try { ws.send(JSON.stringify(value)); } catch { /* Close is handled by the presence deadline. */ } }
  broadcast(value, matchID) { for (const ws of this.sockets(matchID)) this.send(ws, value); }
  async save() {
    this.cup.version++;
    await this.ctx.storage.put('cup', this.cup);
  }
  async announce() {
    // Persist the finished match before the external transaction, so a room restart
    // can retry safely even if D1 committed and its response was lost.
    if (this.cup.clubID) this.cup.clubSyncPending = true;
    await this.save();
    await this.settleRatings();
    this.broadcast({type: 'cup', cup: publicCup(this.cup)});
  }
  async settleRatings() {
    let changed = false;
    for (const game of this.cup.matches.filter(game => needsRating(this.cup, game))) {
      try {
        game.ratingChanges = eligibleSTMatch(this.cup,game)
          ? await settleSTMatch(this.env.DB,this.cup,game) : await settleBotMatch(this.env.DB,this.cup,game);
        for (const id of this.humans(game)) {
          this.cup.participants.find(p => p.id === id).stRating = await ratingFor(this.env.DB, id);
        }
        if (eligibleBotMatch(this.cup, game)) await refreshBotRatings(this.env.DB, this.cup);
        game.stSettled = true; changed = true;
      } catch {
        // Keep the bracket usable during a transient database outage, then retry.
        await this.ctx.storage.setAlarm(Date.now() + 30000);
      }
    }
    if (this.pendingTrophy()) {
      try {
        await this.env.DB.prepare('INSERT OR IGNORE INTO tour_trophies SELECT ?,id,?,?,?,? FROM users WHERE id=?')
          .bind(this.cup.code,this.cup.title,this.cup.division ?? 'Open',this.cup.size ?? 4,
            this.cup.finishedAt ?? Date.now(),this.cup.championID).run();
        this.cup.archived = true; changed = true;
      } catch { await this.ctx.storage.setAlarm(Date.now() + 30000); }
    }
    if (this.cup.clubSyncPending) {
      try {
        await writeClubMatches(this.env.DB, this.cup);
        this.cup.activitySyncedAt = Date.now();
        this.cup.clubSyncPending = false;
        changed = true;
      } catch (error) {
        console.error('Club history sync failed', error.message);
        await this.ctx.storage.setAlarm(Date.now() + 30000);
      }
    }
    if (changed) await this.save();
  }
  pendingTrophy() {
    return this.cup.status === 'complete' && this.cup.size !== 2 && !this.cup.archived &&
      this.cup.participants.some(p => p.id === this.cup.championID && p.kind === 'human');
  }
  humans(game) { return game.playerIDs.filter(id => this.cup.participants.find(p => p.id === id)?.kind === 'human'); }
  connected(game) {
    return new Set(this.sockets(game.id).map(ws => ws.deserializeAttachment())
      .filter(meta => !meta.watching).map(meta => meta.userID));
  }
  async canWatch(userID) {
    return this.cup.clubID && this.cup.size !== 2 && !!await this.env.DB.prepare(
      'SELECT 1 FROM club_members WHERE club_id=? AND user_id=?'
    ).bind(this.cup.clubID, userID).first();
  }
  spectatorBoard(game, closing) {
    const watching = this.sockets(game.id).some(ws => ws !== closing && ws.deserializeAttachment().watching);
    return {type: 'spectator-board', watching, text: watching ? game.latestCheer ?? null : null};
  }
  async cheer(ws, meta, game, message) {
    if (!meta.watching || !await this.canWatch(meta.userID)) throw cupError(403, 'Only club spectators can send cheers.');
    const state = game.snapshot;
    const point = game.score?.reduce((a, b) => a + b, 0);
    const resultOpen = game.reason === 'played' && Date.now() - (game.completedAt ?? 0) <= 8000;
    if (!point || message.point !== point || (state?.phase !== 'point' && !resultOpen)
        || (this.cup.status !== 'playing' && !resultOpen)) {
      throw cupError(409, 'Send your cheer between points.');
    }
    if (meta.cheerPoint === point || this.cheers?.get(game.id)?.get(meta.userID) === point) {
      throw cupError(409, 'You can send one cheer per point.');
    }
    const text = cheerText(message.text);
    const cheerID=crypto.randomUUID();
    await this.env.DB.batch([
      this.env.DB.prepare('DELETE FROM club_cheers WHERE created<? AND reported<>1').bind(Date.now()-86400000),
      this.env.DB.prepare('INSERT INTO club_cheers(id,code,author,message,created) VALUES(?,?,?,?,?)')
        .bind(cheerID,this.cup.code,meta.userID,text,Date.now())
    ]);
    // Keep the current billboard through WebSocket reconnects and room hibernation.
    const matches = this.cup.matches.map(match => match === game ? {...game, latestCheer: text} : match);
    await this.ctx.storage.put('cup', {...this.cup, matches});
    game.latestCheer = text;
    this.cheers ??= new Map();
    if (!this.cheers.has(game.id)) this.cheers.set(game.id, new Map());
    this.cheers.get(game.id).set(meta.userID, point);
    ws.serializeAttachment({...meta, cheerPoint: point});
    this.broadcast({type: 'cheer', point, text, cheerID}, game.id);
    this.send(ws, {type: 'cheer-sent', point});
  }
  async presence(game) {
    if (game.status === 'complete' || this.cup.status !== 'playing') return;
    const online = this.connected(game), humans = this.humans(game), now = Date.now();
    game.missingSince ??= {};
    for (const id of humans) {
      if (online.has(id)) delete game.missingSince[id];
      else game.missingSince[id] ??= now;
    }
    // Both players must be connected. Never substitute a bot into a human's match.
    const deadline = Object.values(game.missingSince).length ? Math.min(...Object.values(game.missingSince)) + reconnectWindow : null;
    const ready = humans.every(id => online.has(id));
    if (!ready) this.interruptPoint(game);
    const presence = {type: 'presence', matchID: game.id, ready, connected: [...online], deadline,
      epoch: game.pointEpoch ?? 0, restartPoint: game.restartPoint};
    for (const ws of this.sockets(game.id)) {
      const host = ws.deserializeAttachment().userID === game.authorityID;
      this.send(ws, ready && host && game.restartPoint != null ? {...presence, snapshot: game.snapshot} : presence);
    }
    const point = game.snapshot?.scoring?.points?.reduce((a, b) => a + b, 0) ?? 0;
    if (ready && game.restartPoint == null && game.advancePoint === point
      && (!game.snapshot || ['ready', 'point'].includes(game.snapshot.phase))) {
      this.broadcast({type: 'advance', point}, game.id);
    }
    await this.save();
    await this.schedule();
  }
  async schedule() {
    const deadlines = this.cup.matches.flatMap(m => this.cup.status === 'playing' && m.status === 'live'
      ? Object.values(m.missingSince ?? {}).map(time => time + reconnectWindow) : []);
    if (this.cup.clubSyncPending || this.pendingTrophy() || this.cup.matches.some(game => needsRating(this.cup, game))) deadlines.push(Date.now() + 30000);
    await this.ctx.storage.setAlarm(Math.max(Date.now() + 1000, Math.min(this.cup.expiresAt, ...deadlines)));
  }
  markActivity(now = Date.now()) {
    if ((this.cup.size ?? 4) <= 2 || !['lobby', 'playing'].includes(this.cup.status)) return;
    this.cup.expiresAt = now + tournamentIdleTime;
  }
  async expireIfIdle(now = Date.now()) {
    if (now < this.cup.expiresAt || !['lobby', 'playing'].includes(this.cup.status)) return;
    this.cup.status = (this.cup.size ?? 4) > 2 ? 'abandoned' : 'expired';
    if (this.cup.status === 'abandoned') this.cup.reason = 'rain';
    await this.announce();
    for (const ws of this.sockets()) ws.close(1000, 'Cup closed');
  }
  interruptPoint(game) {
    if (!game.netRecovery || game.restartPoint != null || !game.snapshot ||
        !['serving', 'serveFault', 'live'].includes(game.snapshot.phase)) return;
    game.pointEpoch = (game.pointEpoch ?? 0) + 1;
    game.restartPoint = game.score.reduce((a, b) => a + b, 0);
    game.nextReady = [];
  }
  setCourtNames(game, state) {
    if (!state?.settings) return;
    const names = game.playerIDs.map(id => this.cup.participants.find(p => p.id === id)?.name);
    [state.settings.playerName, state.settings.opponentName] = names;
  }
  async refreshNames() {
    const humans = this.cup.participants.filter(p => p.kind === 'human');
    if (!humans.length) return;
    const slots = humans.map(() => '?').join(',');
    const rows = await this.env.DB.prepare(`SELECT user_id,display_name FROM player_profiles WHERE user_id IN (${slots})`)
      .bind(...humans.map(p => p.id)).all();
    let changed = false;
    for (const row of rows.results) {
      const player = humans.find(p => p.id === row.user_id);
      if (player.name !== row.display_name) { player.name = row.display_name; changed = true; }
    }
    if (changed) {
      for (const game of this.cup.matches) this.setCourtNames(game, game.snapshot);
      await this.save();
      this.broadcast({type: 'cup', cup: publicCup(this.cup)});
    }
  }
  async fetch(request) {
    return this.ctx.blockConcurrencyWhile(async () => {
      try {
        const user = JSON.parse(request.headers.get('X-Cup-User') || 'null');
        if (!user?.id) throw cupError(401, 'Sign in to play a cup.');
        const path = new URL(request.url).pathname;
        const data = request.method === 'POST' ? await request.json() : {};
        if (path === '/doubles' || path.startsWith('/doubles/')) return await this.doubles.fetch(path,user.id,data,request);
        if (path === '/create') {
          if (this.cup?.hostID === user.id && this.cup.clubID === data.clubID) {
            await this.settleRatings();
            return json(publicCup(this.cup));
          }
          if (this.cup) throw cupError(409, 'This invite code is already in use. Please retry.');
          const draw = createCup(data.code, user, data);
          if (draw.rankedAvatar) {
            startCup(draw, user.id, Math.random, true);
            await attachAvatarBots(this.env.DB, draw);
            advanceCup(draw);
          }
          this.cup = draw;
          await this.announce(); await this.schedule();
          return json(publicCup(this.cup));
        }
        if (!this.cup) throw cupError(404, 'Cup not found. Check the eight-character invite code.');
        // A deleted club has no draw index. Never treat its persisted room as a public cup.
        if (this.cup.clubID && path!=='/delete-account' && !await this.env.DB.prepare(
          'SELECT 1 FROM club_members WHERE club_id=? AND user_id=?').bind(this.cup.clubID,user.id).first())
          throw cupError(404,'Club membership required.');
        await this.expireIfIdle();
        if (path === '/join') {
          if (this.cup.size === 8 && data.clientVersion !== 3) throw cupError(409, 'Update SwipeTennis for eight-player cups.');
          const count = this.cup.participants.length;
          joinCup(this.cup, user, data);
          if (this.cup.participants.length > count) this.markActivity();
          if (this.cup.size === 2 && this.cup.participants.length === 2 && this.cup.status === 'lobby') {
            this.cup.participants.forEach(p => { p.ready = true; });
            startCup(this.cup, this.cup.hostID);
          }
          await this.announce(); await this.schedule();
          return json(publicCup(this.cup));
        }
        const member = this.cup.participants.find(p => p.id === user.id);
        const watcher = path.match(matchSocket)?.[2] === 'watch';
        const clubViewer = (watcher || (!member && path === '/')) && await this.canWatch(user.id);
        if (!member && !clubViewer) throw cupError(403, 'Join this cup with its invite code first.');
        if (path === '/' || path.endsWith('/socket') || watcher) await this.refreshNames();
        if (path === '/' && request.method === 'GET') {
          await this.settleRatings();
          if (this.cup.participants.some(p => p.kind === 'bot') && Date.now() - (this.botRatingsReadAt ?? 0) >= 60000) {
            this.botRatingsReadAt = Date.now();
            try {
              if (await refreshBotRatings(this.env.DB, this.cup)) await this.save();
            } catch { /* Keep the frozen match profile when ratings are temporarily unavailable. */ }
          }
          return json(publicCup(this.cup));
        }
        if (path === '/rematch-offer' && request.method === 'POST') {
          const game = this.cup.matches.find(m => m.id === data.match && m.status === 'complete' && m.playerIDs.includes(user.id));
          if (eliminationTournament(this.cup) || !game || this.humans(game).length !== 2) throw cupError(403, 'This match cannot offer a rematch.');
          if (!game.rematchRequestedBy) { game.rematchRequestedBy = user.id; await this.announce(); }
        } else if (path === '/ready') {
          if (this.cup.status !== 'lobby') throw cupError(409, 'The draw has already started.');
          const ready = data.ready === true;
          if (member.ready !== ready) this.markActivity();
          member.ready = ready; await this.announce(); await this.schedule();
        } else if (path === '/start') {
          if (this.cup.status === 'lobby') {
            const draw = structuredClone(this.cup);
            const deferPlay = draw.rankingVersion === 2;
            startCup(draw, user.id, Math.random, deferPlay);
            if (deferPlay && draw.participants.some(p => p.kind === 'bot')) {
              const named = draw.avatarBots && draw.participants.every(p =>
                p.kind === 'bot' || p.id === draw.hostID || p.avatarBots);
              await (named ? attachAvatarBots : attachBotProfiles)(this.env.DB, draw);
            }
            if (deferPlay) advanceCup(draw);
            this.cup = draw;
            this.markActivity();
          } else { startCup(this.cup, user.id); }
          await this.announce(); await this.schedule();
        } else if (path === '/leave' || path === '/delete-account') {
          if (this.cup.status === 'lobby') {
            this.cup.participants = this.cup.participants.filter(p => p.id !== user.id);
            if (this.cup.hostID === user.id) this.cup.status = 'cancelled';
          } else if (this.cup.status === 'playing') {
            this.markActivity();
            member.withdrawn = true;
            for (const game of [...this.cup.matches]) forfeitMatch(this.cup, game, user.id);
          }
          if (path === '/delete-account') member.name = 'Deleted player';
          for (const ws of this.sockets().filter(ws => ws.deserializeAttachment().userID === user.id)) ws.close(1000, 'Left cup');
          await this.announce();
        } else {
          const socketRoute = path.match(matchSocket);
          if (!socketRoute || request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') throw cupError(404, 'Not found');
          const game = this.cup.matches.find(m => m.id === socketRoute[1]);
          if (watcher) {
            if (!clubViewer || !game || game.playerIDs.includes(user.id)) throw cupError(403, 'This live match is for club spectators.');
            if (game.status !== 'live') throw cupError(409, 'This match is no longer live.');
          } else if (!game?.playerIDs.includes(user.id)) {
            throw cupError(403, 'This match belongs to other players.');
          }
          if (this.cup.status !== 'playing' || game.status === 'complete') throw cupError(409, 'This match has ended.');
          const pair = new WebSocketPair(), [client, server] = Object.values(pair);
          const net = request.headers.get('X-Cup-Net') === '1';
          const previous = this.sockets(game.id).filter(ws => ws.deserializeAttachment().userID === user.id);
          if (!watcher && game.authorityID === user.id) {
            game.netRecovery = net;
            if (!net) delete game.restartPoint;
          }
          if (!watcher && previous.length) this.interruptPoint(game);
          for (const ws of previous) ws.close(1000, 'Reconnected on another connection');
          this.ctx.acceptWebSocket(server);
          server.serializeAttachment({userID: user.id, matchID: game.id, watching: watcher, net, expiresAt: Date.now() + 1800000,
            window: Date.now(), count: 0});
          if (game.status !== 'live') {
            game.status = 'live'; game.startedAt ??= Date.now();
            this.markActivity();
            await this.announce();
          }
          this.send(server, {type: 'welcome', cup: publicCup(this.cup), matchID: game.id,
            side: watcher ? 0 : game.playerIDs.indexOf(user.id),
            authority: !watcher && game.authorityID === user.id, snapshot: game.snapshot ?? null, epoch: game.pointEpoch ?? 0});
          if (watcher) {
            const online = this.connected(game);
            this.send(server, {type: 'presence', ready: this.humans(game).every(id => online.has(id)),
              epoch: game.pointEpoch ?? 0, restartPoint: game.restartPoint});
            this.broadcast(this.spectatorBoard(game), game.id);
          } else {
            if (this.cup.clubID) this.send(server, this.spectatorBoard(game));
            await this.presence(game);
          }
          return new Response(null, {status: 101, webSocket: client});
        }
        return json(publicCup(this.cup));
      } catch (error) { return json({error: error.status ? error.message : 'Cup unavailable. Please retry.'}, error.status ?? 503); }
    });
  }
  async webSocketMessage(ws, raw) {
    if (ws.deserializeAttachment()?.doubles) return this.ctx.blockConcurrencyWhile(() => this.doubles.message(ws,raw));
    return this.ctx.blockConcurrencyWhile(async () => {
      try {
        const meta = ws.deserializeAttachment(), now = Date.now();
        if (!meta || ws.readyState !== 1 || now > meta.expiresAt) { ws.close(1008, 'Please reconnect'); return; }
        if (typeof raw !== 'string' || raw.length > 128000) throw cupError(413, 'Match message too large.');
        if (now - meta.window >= 1000) { meta.window = now; meta.count = 0; }
        if (++meta.count > 90) { ws.close(1008, 'Too many match messages'); return; }
        ws.serializeAttachment(meta);
        const game = this.cup.matches.find(m => m.id === meta.matchID), message = JSON.parse(raw);
        if (!game) return;
        if (message.type === 'ping') { this.send(ws, {type: 'pong'}); return; }
        if (meta.watching) {
          if (message.type !== 'cheer') throw cupError(403, 'Spectators cannot control the court.');
          await this.cheer(ws, meta, game, message);
          return;
        }
        if (game.status === 'complete' || this.cup.status !== 'playing') return;
        if (message.type === 'forfeit') {
          this.markActivity(now);
          forfeitMatch(this.cup, game, meta.userID); await this.announce(); return;
        }
        const allHere = this.humans(game).every(id => this.connected(game).has(id));
        if (!allHere || (meta.net && (message.epoch ?? 0) !== (game.pointEpoch ?? 0))) return;
        if (game.restartPoint != null && message.type !== 'snapshot') return;
        if (message.type === 'input') {
          if (!message.input || JSON.stringify(message.input).length > 2000) throw cupError(400, 'Invalid control.');
          for (const peer of this.sockets(game.id).filter(peer => peer.deserializeAttachment().userID === game.authorityID)) {
            this.send(peer, {type: 'input', side: game.playerIDs.indexOf(meta.userID), input: message.input});
          }
        } else if (message.type === 'next') {
          const point = game.snapshot?.scoring?.points?.reduce((a, b) => a + b, 0) ?? 0;
          if (message.point !== point || game.advancePoint === point) return;
          if (game.snapshot && !['ready', 'point'].includes(game.snapshot.phase)) return;
          game.nextReady ??= [];
          if (!game.nextReady.includes(meta.userID)) game.nextReady.push(meta.userID);
          if (this.humans(game).every(id => game.nextReady.includes(id))) {
            if (this.humans(game).length === 2) {
              if (this.cup.clubID && !game.clubRanks) {
                const rows = await this.env.DB.prepare(`SELECT user_id,${shown('points','practice_offset')} AS points FROM st_ratings WHERE user_id IN (?,?)`)
                  .bind(...game.playerIDs).all();
                game.clubRanks = game.playerIDs.map(id => rows.results.find(row => row.user_id === id)?.points ?? 4);
              }
              game.ratedPlayStarted = true;
            }
            game.nextReady = []; game.advancePoint = point;
            this.markActivity(now);
            this.broadcast({type: 'advance', point}, game.id);
            await this.save(); await this.schedule();
          }
        } else if (message.type === 'snapshot') {
          if (meta.userID !== game.authorityID) throw cupError(403, 'Only the match host can send court state.');
          const state = message.snapshot;
          if (!state || !Array.isArray(state.players) || state.players.length !== 2 || !state.players.every(p =>
            p.pos && Number.isFinite(p.pos.x) && Number.isFinite(p.pos.y)) || state.scoring?.format !== 'Tiebreak'
            || !Array.isArray(state.scoring.points) || state.scoring.points.length !== 2
            || !state.scoring.points.every(n => Number.isSafeInteger(n) && n >= 0 && n <= 1000)
            || !['ready', 'serving', 'serveFault', 'live', 'point', 'finished'].includes(state.phase)
            || state.settings?.tournament !== true || state.settings.local !== (this.humans(game).length === 2)) {
            throw cupError(400, 'Invalid court state.');
          }
          const previous = game.snapshot?.scoring?.points ?? [0, 0];
          const change = state.scoring.points.map((n, i) => n - previous[i]);
          if (change.some(n => n < 0) || change[0] + change[1] > 1) throw cupError(409, 'Court score is out of sequence.');
          const total = previous[0] + previous[1];
          const scored = change[0] + change[1] > 0;
          if (!scored && ['serving','serveFault','live'].includes(state.phase) && game.advancePoint !== total) {
            throw cupError(409, 'Waiting for both players to advance.');
          }
          if (scored && (game.advancePoint !== total || !['point','finished'].includes(state.phase))) {
            throw cupError(409, 'Both players must advance before scoring a point.');
          }
          if (completedScore(state.scoring.points) !== (state.phase === 'finished')) {
            throw cupError(409, 'Match phase and tiebreak result disagree.');
          }
          const restarted = game.restartPoint != null;
          if (restarted) {
            if (scored || state.phase !== 'serving' || state.servePreparation?.number !== 1) return;
            delete game.restartPoint;
          }
          if (scored) game.nextReady = [];
          const changedPhase = state.phase !== game.snapshot?.phase;
          if (scored || state.contactSerial !== game.snapshot?.contactSerial ||
              (changedPhase && state.phase !== 'ready')) {
            this.markActivity(now);
          }
          observeBotSnapshot(this.cup, game, state.settings);
          this.setCourtNames(game, state);
          game.snapshot = state; game.score = state.scoring.points;
          const frame = JSON.stringify(message);
          for (const peer of this.sockets(game.id).filter(peer => peer !== ws)) {
            try { peer.send(frame); } catch { /* Presence handles closed sockets. */ }
          }
          if (state.phase === 'finished') {
            recordResult(this.cup, game.id, meta.userID, state.scoring.points); await this.announce();
          } else if (scored || restarted || changedPhase || now - (game.lastSavedAt ?? 0) >= 2000) {
            game.lastSavedAt = now;
            if (this.cup.clubID && now - (this.cup.activitySyncedAt ?? 0) >= 300000) {
              await this.announce();
            } else { await this.save(); }
          }
        }
      } catch (error) { this.send(ws, {type: 'error', message: error.status ? error.message : 'Match connection could not be updated.'}); }
    });
  }
  async webSocketClose(ws) {
    if (ws.deserializeAttachment()?.doubles) { this.doubles.close(ws); return; }
    return this.ctx.blockConcurrencyWhile(async () => {
      const meta = ws.deserializeAttachment();
      const game = this.cup?.matches.find(m => m.id === meta?.matchID);
      if (game && meta?.watching) {
        this.broadcast(this.spectatorBoard(game, ws), game.id);
      } else if (game) {
        const id = meta?.userID;
        if (!this.connected(game).has(id)) game.nextReady = (game.nextReady ?? []).filter(ready => ready !== id);
        await this.presence(game);
      }
    });
  }
  async webSocketError(ws) { try { ws.close(1011, 'Reconnect to resume'); } catch {} await this.webSocketClose(ws); }
  async alarm() {
    return this.ctx.blockConcurrencyWhile(async () => {
      if (!this.cup) return;
      await this.settleRatings();
      if (Date.now() >= this.cup.expiresAt) {
        await this.expireIfIdle();
        // Retain results for 30 days, then remove the room and its account index.
        if (Date.now() >= this.cup.expiresAt + 30 * 86400000 && !this.cup.clubSyncPending && !this.pendingTrophy() && !this.cup.matches.some(g => !g.stSettled && eligibleSTMatch(this.cup,g))) {
          await this.env.DB.prepare('DELETE FROM cup_memberships WHERE cup_code=?').bind(this.cup.code).run();
          await this.ctx.storage.deleteAll(); this.cup = null;
        } else await this.ctx.storage.setAlarm(this.cup.clubSyncPending || this.pendingTrophy() || this.cup.matches.some(game => needsRating(this.cup, game))
          ? Date.now() + 30000 : this.cup.expiresAt + 30 * 86400000);
        return;
      }
      for (const game of [...this.cup.matches].filter(m => m.status === 'live')) {
        const online = this.connected(game);
        const absent = this.humans(game).filter(id => !online.has(id) && Date.now() - (game.missingSince?.[id] ?? Date.now()) >= reconnectWindow);
        if (absent.length && online.size === 0 && (this.cup.size ?? 4) > 2) {
          // A deserted court can reopen until the tournament's inactivity deadline.
          game.status = 'waiting';
          game.missingSince = {};
          game.nextReady = [];
        } else if (absent.length === 1 && online.size > 0) {
          forfeitMatch(this.cup, game, absent[0], 'disconnect');
        } else if (absent.length === this.humans(game).length) {
          this.cup.status = 'cancelled';
          for (const ws of this.sockets()) ws.close(1000, 'Both players left');
        }
      }
      await this.announce(); await this.schedule();
    });
  }
}
