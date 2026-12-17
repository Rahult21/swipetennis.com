import {cupError, completedScore} from './cup-rules.mjs';
import {DoublesPoint} from './doubles-court.mjs';

const check = (test, msg, status=409) => { if (!test) throw cupError(status,msg); };
const key = id => 'event:'+id;
const match = (id,a,b) => ({id,teams:[a.id,b.id],seats:[...a.players,...b.players],score:[0,0],winner:null});
const participant = (event,user) => event.teams.find(t => t.players.includes(user));

export function enterTeam(event, user, partner, avatar) {
  check(event.status === 'lobby','Registration is closed.');
  check(partner && partner !== user,'Choose another club member.',400);
  const prior = participant(event,user);
  if (prior?.players[0] === user && prior.players[1] === partner) return;
  check(!prior && !participant(event,partner),'One of these players already has a team or a pending invitation.');
  check(event.teams.length < event.size,'The draw is full.');
  event.teams.push({id:user,players:[user,partner],avatars:[avatar,null],confirmed:false});
}
export function startTeams(event,user,random=Math.random) {
  check(event.host === user,'Only the host can start the draw.',403);
  if (event.status !== 'lobby') return;
  check(event.teams.length === event.size && event.teams.every(t => t.confirmed),'Wait for every team to enter and confirm.');
  const draw = [...event.teams];
  for (let i=draw.length-1;i>0;i--) { const j=Math.floor(random()*(i+1)); [draw[i],draw[j]]=[draw[j],draw[i]]; }
  event.matches = draw.length === 2 ? [match('final',...draw)] :
    [match('semi-1',draw[0],draw[1]),match('semi-2',draw[2],draw[3])];
  event.status='playing';
}
export function finishTeamMatch(event,game,side,reason='played') {
  if (game.winner !== null) return;
  game.reason=reason;
  game.completedAt=Date.now();
  game.pairs=[game.seats.slice(0,2).sort(),game.seats.slice(2).sort()];
  game.winner = game.teams[side];
  if (game.id === 'final') { event.champion=game.winner; event.status='complete'; }
  else if (event.matches.every(m => m.winner !== null)) {
    event.matches.push(match('final',...event.matches.map(m=>event.teams.find(t=>t.id===m.winner))));
  }
}

// This namespace is keyed by club, separate from the invite-code singles rooms.
// The bracket and completed points are durable. A lost connection replays the unfinished point.
export class ClubDoubles {
  constructor(ctx,db) { this.ctx=ctx; this.db=db; this.courts=new Map(); }
  peers(tag) { return this.ctx.getWebSockets(tag).filter(ws=>ws.readyState === 1); }
  async fetch(path,user,data,request) {
    const [, ,id,action,gameID] = path.split('/');
    if (!id) {
      if (request.method === 'GET') {
        const all=await this.ctx.storage.list({prefix:'event:'});
        return Response.json([...all.values()].sort((a,b)=>b.created-a.created));
      }
      check(typeof data.title === 'string' && data.title.trim().length > 0 && data.title.length <= 60,'Enter a tournament name (up to 60 characters).',400);
      check(/^[a-f0-9-]{36}$/i.test(data.requestID) && [2,4].includes(data.size),'Choose a two- or four-team draw.',400);
      const prior=await this.ctx.storage.get(key(data.requestID));
      if (prior) { check(prior.host===user,'Draw ID in use.'); return Response.json(prior); }
      const event={id:data.requestID,clubID:data.clubID,created:Date.now(),title:data.title.trim(),size:data.size,status:'lobby',host:user,teams:[],matches:[],champion:null};
      enterTeam(event,user,data.partner,data.avatar);
      await this.ctx.storage.put(key(event.id),event);
      return Response.json(event);
    }
    const event=await this.ctx.storage.get(key(id));
    check(event,'Tournament not found.',404);
    if (!action && request.method==='GET') return Response.json(event);
    if (action==='court') {
      const game=event.matches.find(m=>m.id===gameID);
      check(game && game.winner===null && game.seats.includes(user),'This court is reserved for the two teams.',403);
      check(request.headers.get('Upgrade')?.toLowerCase()==='websocket','Open a live court connection.',400);
      const tag=id+'/'+gameID;
      const pair=new WebSocketPair(), ws=pair[1];
      for (const prior of this.peers(tag).filter(s=>s.deserializeAttachment().user===user)) prior.close(1000,'Reconnected');
      this.ctx.acceptWebSocket(ws,[tag]);
      const now = Date.now();
      ws.serializeAttachment({doubles:true,id,gameID,tag,user,expiresAt:now+1800000,window:now,count:0});
      this.courts.delete(tag);
      await this.update(ws,{kind:'poll'});
      return new Response(null,{status:101,webSocket:pair[0]});
    }
    check(request.method==='POST','Method not allowed.',405);
    const team=participant(event,user);
    if (action==='enter') enterTeam(event,user,data.partner,data.avatar);
    else if (action==='swap') {
      check(event.status==='lobby','Registration is closed.');
      check(team?.players[0]===user,'Only the inviting player may change partners.',403);
      if(team.players[1]===data.partner) return Response.json(event);
      check(team.players[1]===data.previous && !participant(event,data.partner),'Refresh the roster and choose a free partner.');
      team.players[1]=data.partner;
      team.avatars[1]=null;
      team.confirmed=false;
    } else if (action==='confirm') {
      check(event.status==='lobby' && team?.players[1]===user,'Only the invited partner can accept.',403);
      team.confirmed=true; team.avatars[1]=data.avatar;
    } else if (action==='withdraw') {
      check(event.status==='lobby','Registration is closed.');
      event.teams=event.teams.filter(t=>t!==team);
    } else if (action==='start') {
      if (event.status==='lobby') {
        check(event.host===user,'Only the host can start the draw.',403);
        const roster=await this.db.prepare('SELECT user_id FROM club_members WHERE club_id=?').bind(event.clubID).all();
        const members=new Set(roster.results.map(p=>p.user_id));
        check(event.teams.every(t=>t.players.every(id=>members.has(id))),'Remove teams with former members before starting.');
      }
      startTeams(event,user);
    } else if (action==='remove') {
      check(event.host===user && event.status==='lobby','Only the host may remove a team before play.',403);
      event.teams=event.teams.filter(t=>t.id!==data.team);
    }
    else if (action==='concede') {
      const game=event.matches.find(m=>m.id===gameID);
      check(game && game.seats.includes(user),'Only a player on this court can concede.',403);
      finishTeamMatch(event,game,1-Math.floor(game.seats.indexOf(user)/2),'conceded');
    } else throw cupError(404,'Unknown tournament action.');
    await this.ctx.storage.put(key(id),event);
    if (action==='concede') this.end(id+'/'+gameID,event);
    return Response.json(event);
  }
  end(tag,event) {
    for (const ws of this.peers(tag)) { ws.send(JSON.stringify({event})); ws.close(1000,'Match finished'); }
    this.courts.delete(tag);
  }
  async update(ws,command) {
    const {tag,id,gameID,user}=ws.deserializeAttachment();
    let live=this.courts.get(tag);
    if (!live) {
      const event=await this.ctx.storage.get(key(id)), game=event?.matches.find(m=>m.id===gameID);
      if (!game || game.winner!==null) { ws.close(1000,'Match finished'); return; }
      live={epoch:crypto.randomUUID(),seats:game.seats,score:game.score,point:new DoublesPoint(game.score[0]+game.score[1]),last:Date.now(),sent:0};
      this.courts.set(tag,live);
    }
    const peers=this.peers(tag), count=new Set(peers.map(p=>p.deserializeAttachment().user)).size;
    const now=Date.now(), dt=Math.min(0.18,Math.max(0,(now-live.last)/1000));
    live.last=now;
    if (count===4) {
      for (let remaining=dt;remaining>0;remaining-=1/60) live.point.tick(Math.min(remaining,1/60));
      if (command.epoch===live.epoch && command.point===live.score[0]+live.score[1]) live.point.input(live.seats.indexOf(user),command);
      if (live.point.winner!==null) {
        const event=await this.ctx.storage.get(key(id)),game=event.matches.find(m=>m.id===gameID);
        game.score[live.point.winner]++;
        if (completedScore(game.score)) finishTeamMatch(event,game,live.point.winner);
        await this.ctx.storage.put(key(id),event);
        if (game.winner!==null) { this.end(tag,event); return; }
        live.score=game.score;
        live.point=new DoublesPoint(game.score[0]+game.score[1]);
      }
    }
    if (now-live.sent<50 && command.kind==='poll') return;
    live.sent=now;
    const packet=JSON.stringify({frame:live.point.frame(),score:live.score,connected:count,epoch:live.epoch});
    for (const peer of peers) peer.send(packet);
  }
  async message(ws,raw) {
    if(typeof raw!=='string' || raw.length>512) { ws.close(1008,'Invalid input'); return; }
    const now=Date.now(), meta=ws.deserializeAttachment();
    if (now>=meta.expiresAt) { ws.close(1008,'Reconnect to resume'); return; }
    if (now-meta.window>=1000) { meta.window=now; meta.count=0; }
    if (++meta.count>75) { ws.close(1008,'Too many court inputs'); return; }
    ws.serializeAttachment(meta);
    let command;
    try { command=JSON.parse(raw); } catch { return; }
    if (command && ['poll','move','swing'].includes(command.kind)) await this.update(ws,command);
  }
  close(ws) {
    const {tag,user} = ws.deserializeAttachment();
    if (!this.peers(tag).some(p=>p!==ws && p.deserializeAttachment().user===user)) this.courts.delete(tag);
  }
}
