import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {readFileSync, readdirSync} from 'node:fs';
import {digest} from '../src/apple-auth.mjs';
import worker from '../src/worker.mjs';
import {createCup, joinCup} from '../src/cup-rules.mjs';
import {CupRoom} from '../src/cup-room.mjs';

test('confirmed names follow account IDs through renames, duplicate names and existing results', async () => {
  const sql = new DatabaseSync(':memory:');
  const migrations = new URL('../migrations/', import.meta.url);
  for (const file of readdirSync(migrations).sort()) sql.exec(readFileSync(new URL(file, migrations), 'utf8'));
  const db = {prepare(query) {
    const stmt = sql.prepare(query);
    const bound = (values = []) => ({bind: (...args) => bound(args),
      run: () => stmt.run(...values), first: () => stmt.get(...values), all: () => ({results: stmt.all(...values)})});
    return bound();
  }};
  try {
    const tokens = ['1'.repeat(64), '2'.repeat(64)];
    for (const [i, id] of ['a','b'].entries()) {
      sql.prepare('INSERT INTO users VALUES(?,?,?,1)').run(id,'apple-'+id,'alias');
      sql.prepare('INSERT INTO auth_sessions VALUES(?,?,?)').run(await digest(tokens[i]),id,Date.now()+60000);
      sql.prepare('INSERT INTO play_sessions VALUES(?,?,?)').run(id,id,'tennis');
      sql.prepare('INSERT INTO coach_points VALUES(?,?,?,1,1,0,?,\'[]\',0,0,1)').run(id,id,id,4-i);
    }
    async function api(path, token, name) {
      const request = new Request('https://local.test'+path, {method: name ? 'PUT' : 'GET',
        headers: token ? {Authorization:'Bearer '+token} : {}, body: name ? JSON.stringify(name) : undefined});
      return worker.fetch(request,{DB:db});
    }
    const name = {city:'',state:'',country:'',firstName:'Zoë-Marie',lastName:'de la Cruz'};
    for (const token of tokens) {
      const result = await api('/me/profile', token, {...name,userID:'b'});
      assert.equal(result.status,200);
      assert.deepEqual(await result.json(),name);
    }
    const board = async () => (await (await api('/leaderboard')).json()).entries;
    assert.deepEqual((await board()).map(p=>[p.id,p.displayName,p.score]), [
      ['a','Zoë-Marie de la Cruz',4],['b','Zoë-Marie de la Cruz',3]]);
    assert.equal((await api('/me/profile', null, name)).status,401);
    assert.equal((await api('/me/profile',tokens[0],{firstName:'   ',lastName:'Smith'})).status,400);
    const rename = {city:'Queens',state:'NY',country:'United States',firstName:'River',lastName:'O’Neill'};
    await api('/me/profile',tokens[0],rename);
    const stats = async (path, token, status = 200) => {
      const result = await api('/stats?' + path, token);
      assert.equal(result.status, status);
      return result.json();
    };
    const rate = sql.prepare(`INSERT INTO st_ratings(user_id,points,human_matches,wins) VALUES(?,?,8,?)
      ON CONFLICT(user_id) DO UPDATE SET points=excluded.points,human_matches=8,wins=excluded.wins`);
    rate.run('a',6,2);
    rate.run('b',5,5);
    sql.exec("INSERT INTO clubs VALUES('private-club','Queens Tennis','Queens','NY','United States','private','a',1,'queens tennis')");
    const world = await stats('scope=world&metric=rating', tokens[1]);
    assert.deepEqual(world.entries.map(p => [p.name,p.rank,p.score,p.tentative]),
      [['River O’Neill',1,6,true],['Zoë-Marie de la Cruz',2,5,true]]);
    assert.equal(world.player.id, 'b');
    assert.equal((await stats('scope=world&metric=wins')).entries[0].id, 'b');
    assert.deepEqual((await stats('scope=city&metric=cp', tokens[0])).entries.map(p => [p.id,p.score]), [['a',4]]);
    assert.equal((await stats('scope=city&metric=cp', tokens[1], 422)).error.includes('Add your city'), true);
    assert.equal((await stats('scope=city', null, 401)).error.includes('Sign in'), true);
    assert.deepEqual((await stats('scope=club&club=private-club&metric=cp', tokens[0])).entries.map(p => p.id), ['a']);
    assert.equal((await stats('scope=club&club=private-club', tokens[1], 404)).error, 'Club membership required.');
    assert.equal((await stats('scope=world&metric=invalid', null, 400)).error, 'Unknown standings filter');
    sql.exec("DELETE FROM clubs WHERE id='private-club'");
    const me = await (await api('/me',tokens[0])).json();
    assert.equal(me.userID,'a'); assert.deepEqual(me.profile,rename);
    assert.equal((await board())[0].score,4);
    assert.equal((await board())[1].displayName,'Zoë-Marie de la Cruz');
    const cleared = await (await api('/me/profile',tokens[0],{...rename,lastName:'',city:''})).json();
    assert.deepEqual(cleared,{...rename,lastName:'',city:''});
    await api('/me/profile',tokens[0],rename);
    let forwarded;
    const CUPS = {idFromName: code => code, get: () => ({fetch: request => {
      forwarded = JSON.parse(request.headers.get('X-Cup-User'));
      return Response.json({});
    }})};
    const response = await worker.fetch(new Request('https://local.test/cups/ABCDEFGH',
      {headers: {Authorization:'Bearer '+tokens[0]}}),{DB:db,CUPS});
    assert.equal(response.status,200);
    assert.equal(forwarded.display_name,'River O’Neill');
    const cup = createCup('ABCDEFGH',{id:'a',display_name:'River O’Neill'},{level:'easy',surface:'clay',name:'Avatar'});
    joinCup(cup,{id:'b',display_name:'Zoë-Marie de la Cruz'},{name:'Avatar'});
    assert.deepEqual(cup.participants.map(p=>p.name), ['River O’Neill','Zoë-Marie de la Cruz']);
    cup.participants[0].name='Previous name';
    cup.matches=[{playerIDs:['b','a'],snapshot:{settings:{}}}];
    const room=Object.assign(Object.create(CupRoom.prototype),{cup,env:{DB:db},save:async()=>{},broadcast(){}});
    await room.refreshNames();
    assert.equal(cup.matches[0].snapshot.settings.opponentName,'River O’Neill');
    assert.equal(cup.matches[0].snapshot.settings.playerName,'Zoë-Marie de la Cruz');
    sql.exec("DELETE FROM users WHERE id='a'");
    assert.equal(sql.prepare('SELECT count(*) n FROM player_profiles').get().n,1);
  } finally { sql.close(); }
});
