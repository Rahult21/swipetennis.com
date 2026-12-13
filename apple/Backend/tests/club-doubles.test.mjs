import assert from 'node:assert/strict';
import test from 'node:test';
import {enterTeam,startTeams,finishTeamMatch} from '../src/club-doubles.mjs';
import {DoublesPoint,perspective} from '../src/doubles-court.mjs';

test('partners are unique and must accept; semifinal winners meet as intact teams',()=>{
  const e={size:4,host:'a',teams:[],status:'lobby'};
  for(const [a,b] of [['a','b'],['c','d'],['e','f'],['g','h']]) enterTeam(e,a,b,'Bea');
  assert.throws(()=>enterTeam(e,'i','b','Nico'));
  assert.throws(()=>startTeams(e,'a'));
  e.teams.forEach(t=>t.confirmed=true);
  assert.throws(()=>startTeams(e,'b'));
  startTeams(e,'a',()=>0.5);
  const [first,second]=e.matches;
  finishTeamMatch(e,first,1); finishTeamMatch(e,second,0);
  assert.deepEqual(e.matches[2].seats,[...first.seats.slice(2),...second.seats.slice(0,2)]);
  finishTeamMatch(e,e.matches[2],1);
  assert.equal(e.champion,second.teams[0]);
});
test('service rotates through partners and a missed serve return scores for the serving team',()=>{
  for(let point=0;point<8;point++) {
    const rally=new DoublesPoint(point);
    rally.input(rally.server^1,{kind:'swing',x:0,y:1});
    assert.equal(rally.waiting,true);
    rally.input(rally.server,{kind:'swing',x:0,y:1});
    for(let i=0;i<300;i++) rally.tick(1/60);
    assert.equal(rally.winner,Math.floor(rally.server/2));
  }
});
test('far-side input is mirrored; only the designated receiver can return the opening bounce',()=>{
  const r=new DoublesPoint(0);
  r.input(r.server,{kind:'swing',x:0,y:1});
  const target=perspective(r.landing,1);
  r.input(r.receiver,{kind:'move',...target});
  for(let i=0;i<240 && r.contacts===1;i++) {
    r.input(r.receiver,{kind:'swing',x:0.7,y:1,lob:true});
    r.tick(1/60);
    if(r.elapsed < r.duration && r.contacts===1) assert.equal(r.hitter,r.server);
  }
  assert.equal(r.hitter,r.receiver);
  assert.equal(r.contacts,2);
  assert.ok(r.landing.y<5 && r.landing.x<0 && r.lob);
});
