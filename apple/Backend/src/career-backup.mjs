import {digest,randomToken} from './apple-auth.mjs';
import {cupError} from './cup-rules.mjs';

const expired = () => cupError(409,'Another device changed this backup. Refresh and choose a save.');
export async function backup(db,owner,method,read) {
  if (method==='GET') {
    const save=await db.prepare('SELECT revision,updated,payload,checksum FROM career_backups WHERE owner=?').bind(owner).first();
    return {save:save ?? null};
  }
  if (method!=='POST') throw cupError(405,'Method not allowed.');
  const {expected,payload,checksum,remove}=await read() ?? {};
  if(typeof expected!=='string'||(expected!==''&&!/^[a-f0-9]{64}$/.test(expected))) throw expired();
  if(remove===true) {
    const result=await db.prepare('DELETE FROM career_backups WHERE owner=? AND revision=?').bind(owner,expected).run();
    if(!result.meta.changes) throw expired();
    return {removed:true};
  }
  if(typeof payload!=='string'||payload.length<8||payload.length>1600000||
      !/^[a-zA-Z0-9+/]+={0,2}$/.test(payload)||payload.length%4||await digest(payload)!==checksum)
    throw cupError(400,'Invalid career data. Your previous backup is unchanged.');
  const revision=randomToken(), updated=Date.now();
  const result=await (expected===''
    ? db.prepare('INSERT OR IGNORE INTO career_backups(owner,revision,updated,payload,checksum) VALUES(?,?,?,?,?)')
      .bind(owner,revision,updated,payload,checksum)
    : db.prepare('UPDATE career_backups SET revision=?,updated=?,payload=?,checksum=? WHERE owner=? AND revision=?')
      .bind(revision,updated,payload,checksum,owner,expected)).run();
  if(!result.meta.changes) throw expired();
  return {revision,updated};
}

const stages=new Set(['opened','authenticated','joined','challenged','ready','firstPoint','saved','inviteFailed',
  'express','fullTour','pilot','loss','continued','review','more','enough','disconnect','abandon']);
export async function pilotSteps(db,owner,body,now=Date.now()) {
  const steps=body?.steps;
  if (!Array.isArray(steps)||!steps.length||steps.length>50 || steps.some(s=>
    !stages.has(s?.stage)||Object.keys(s).some(k=>!['stage','run','stamp'].includes(k))||
    typeof s.run!=='string'||!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(s.run)||
    !Number.isSafeInteger(s.stamp)||s.stamp>now+300000||s.stamp<now-90*86400000))
    throw cupError(400,'Invalid pilot metrics.');
  await db.batch([db.prepare('DELETE FROM pilot_steps WHERE stamp<?').bind(now-90*86400000),
    ...steps.map(s=>db.prepare('INSERT OR IGNORE INTO pilot_steps VALUES(?,?,?,?)').bind(owner,s.run,s.stage,s.stamp))]);
  return {ok:true};
}
