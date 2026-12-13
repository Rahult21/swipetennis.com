// Metres from team A's baseline. Team B sees both axes reversed on its device.
const length = 23.77, net = length / 2;
const clamp = (x, lo, hi) => Math.max(lo, Math.min(hi, x));
const point = (x, y) => ({x, y});
const side = seat => Math.floor(seat / 2);
const distance = (a, b) => Math.hypot(a.x-b.x, a.y-b.y);
export function perspective(p, team) { return team ? point(-p.x, length-p.y) : p; }

export class DoublesPoint {
  constructor(number) {
    // Singles-style seven-point tiebreak, with service rotating through all four partners.
    this.server = [0,2,1,3][Math.floor((number+1)/2)%4];
    const serving = side(this.server), box = number%2 ? -1 : 1;
    this.receiver = (1-serving)*2 + number%2;
    this.players = Array.from({length:4}, (_, i) => {
      const serverTeam = side(i) === serving;
      const deep = i === this.server || i === this.receiver;
      const lane = (deep ? box : -box);
      return perspective(point(lane*(deep ? 2.6 : 2.2), deep ? (serverTeam ? -0.3 : 2.2) : 8.8), side(i));
    });
    this.targets = this.players.slice();
    this.swings = [null,null,null,null];
    this.hitter = this.server;
    this.origin = this.landing = this.players[this.server];
    this.time = this.elapsed = this.contacts = 0;
    this.duration = this.initialHeight = 1;
    this.lob = false;
    this.waiting = true;
    this.winner = null;
  }
  get ball() {
    const t = this.elapsed/this.duration;
    return point(this.origin.x+(this.landing.x-this.origin.x)*t,this.origin.y+(this.landing.y-this.origin.y)*t);
  }
  get height() {
    const t = this.elapsed/this.duration;
    if (t <= 1) return this.initialHeight*(1-t)+(this.lob ? 22 : 5.4)*t*(1-t);
    const bounce = (this.elapsed-this.duration)/this.bounceTime;
    return Math.max(0, 4*bounce*(1-bounce));
  }
  get bounceTime() { return this.contacts === 1 ? 1.12 : 0.65; }
  input(seat, command) {
    if (this.winner !== null) return;
    const team = side(seat);
    if (command.kind === 'move' && Number.isFinite(command.x) && Number.isFinite(command.y)) {
      if (this.waiting && seat === this.server) return;
      this.targets[seat] = perspective(point(clamp(command.x,-6,6),clamp(command.y,-2,net-0.5)),team);
    }
    if (command.kind !== 'swing' || !Number.isFinite(command.x) || !Number.isFinite(command.y)) return;
    if (this.waiting) {
      if (seat !== this.server) return;
      const local = perspective(this.players[seat],team);
      this.strike(seat,perspective(point(-Math.sign(local.x)*2.65,net+5.8),team),false,2.65);
      this.waiting = false;
    } else {
      this.swings[seat] = {until:this.time+0.48, x:clamp(command.x,-1,1)*5.1,
        y:15.6+clamp(command.y,0,1)*6.9,lob:command.lob === true};
    }
  }
  strike(seat, target, lob, height) {
    this.origin = this.ball;
    this.landing = target;
    this.initialHeight = height;
    this.hitter = seat;
    this.lob = lob;
    this.duration = lob ? 2.75 : Math.max(0.95,distance(this.origin,target)/10);
    this.elapsed = 0;
    this.contacts++;
    this.swings.fill(null);
  }
  tick(dt) {
    if (this.winner !== null) return;
    this.time += dt;
    for (let i=0;i<4;i++) {
      const p = this.players[i], target = this.targets[i], k = Math.min(1,6.6*dt/Math.max(0.001,distance(p,target)));
      this.players[i] = point(p.x+(target.x-p.x)*k,p.y+(target.y-p.y)*k);
    }
    if (this.waiting) return;
    this.elapsed += dt;
    const ball = this.ball, height = this.height;
    for (let seat=0;seat<4;seat++) {
      const swing = this.swings[seat];
      if (side(seat) === side(this.hitter) || !swing || swing.until < this.time) continue;
      if (perspective(ball,side(seat)).y > net) continue;
      if (this.contacts === 1 && (seat !== this.receiver || this.elapsed < this.duration)) continue;
      if (height < 0.06 || height > 2.65 || distance(ball,this.players[seat]) > 1.45) continue;
      this.strike(seat,perspective(point(swing.x,swing.y),side(seat)),swing.lob,height);
      return;
    }
    if (this.elapsed >= this.duration+this.bounceTime) this.winner = side(this.hitter);
  }
  frame() {
    const {players,targets,hitter,server,contacts,time,elapsed,origin,landing,duration,initialHeight,lob,waiting} = this;
    return {players,targets,hitter,server,contacts,time,elapsed,origin,landing,duration,initialHeight,lob,waiting,height:this.height};
  }
}
