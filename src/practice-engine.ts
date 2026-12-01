export type Side = 0 | 1;
export type Difficulty = "easy" | "medium" | "tough";
export type Profile =
  | "baseline"
  | "aggressive"
  | "volley"
  | "allcourt"
  | "retriever";
export type Vec = { x: number; y: number };
export type ShotKind = "cross" | "line" | "angle" | "lob";
export const COURT = { width: 8.23, length: 23.77, net: 11.885 };
export const LEVELS = {
  easy: {
    accuracy: 1,
    reaction: 0.52,
    speed: 0.9,
    botAccuracy: 0.92,
    riskPenalty: 0.22,
    pace: 0.92,
  },
  medium: {
    accuracy: 0.9,
    reaction: 0.32,
    speed: 1,
    botAccuracy: 0.96,
    riskPenalty: 0.17,
    pace: 1,
  },
  tough: {
    accuracy: 0.8,
    reaction: 0.19,
    speed: 1.07,
    botAccuracy: 0.98,
    riskPenalty: 0.12,
    pace: 1.08,
  },
};
export const PROFILES = {
  baseline: {
    name: "Baseline",
    description:
      "Steady depth. Crosscourt patterns. Recovers behind the baseline.",
    speed: 5.3,
    pace: 1,
    risk: 0.12,
    depth: 1.5,
    loft: 1,
  },
  aggressive: {
    name: "Aggressive baseliner",
    description: "Takes time away, changes direction, and attacks the corners.",
    speed: 5.6,
    pace: 1.22,
    risk: 0.58,
    depth: 0.7,
    loft: 0.8,
  },
  volley: {
    name: "Serve and volley",
    description:
      "Follows the serve forward, closes the net, and looks for volleys.",
    speed: 5.5,
    pace: 1.1,
    risk: 0.36,
    depth: 3,
    loft: 0.8,
  },
  allcourt: {
    name: "All-court player",
    description: "Builds from the baseline and approaches behind a short ball.",
    speed: 5.7,
    pace: 1.08,
    risk: 0.3,
    depth: 1.8,
    loft: 1,
  },
  retriever: {
    name: "Retriever",
    description:
      "Runs down width, uses height and depth, and waits for an opening.",
    speed: 6.1,
    pace: 0.82,
    risk: 0.06,
    depth: 1.6,
    loft: 1.7,
  },
};
export type Settings = {
  mode: "bot" | "local";
  profile: Profile;
  difficulty: Difficulty;
};
type NetStroke = "volley" | "overhead" | "dive" | "jump";
type AirContact = {stroke: NetStroke; t: number; point: Vec; height: number; reachable: boolean};
type NetEffort = AirContact & {rally: number; start: number; impact: number; from: Vec; landing: Vec};
export type Player = {
  pos: Vec;
  destination: Vec;
  velocity: Vec;
  settled: number;
  aim: Vec | null;
  kind: ShotKind;
  madeNetVolley: boolean;
  resetRally?: number;
  netEffort?: NetEffort;
  splitForReturn?: number;
  lastReturn?: { split: boolean; base: number; accuracy: number; lesson: string };
};
export type Flight = {
  from: Vec;
  landing: Vec;
  contact: Vec;
  elapsed: number;
  duration: number;
  hitter: Side;
  red: boolean;
  fault: string | null;
  explanation: string;
  loft: number;
  serve: boolean;
  backhand?: boolean;
  volley?: boolean;
  netStroke?: NetStroke;
  originHeight?: number;
  returnedShort?: boolean;
};
export type Feedback = {
  title: string;
  reason: string;
  tip: string;
  tone: "positive" | "neutral" | "risk";
};
export type Practice = {
  settings: Settings;
  players: [Player, Player];
  score: [number, number];
  server: Side;
  phase: "ready" | "live" | "point" | "finished";
  flight: Flight | null;
  ball: Vec;
  rally: number;
  time: number;
  reactAt: number;
  approach: boolean;
  feedback: Feedback;
  lastContact: string;
  history: Feedback[];
  balanced: [number, number];
  attempts: [number, number];
  winsInRow: number;
  reactionCooldown: number;
  racketReaction: boolean;
  resultElapsed: number;
};
export const other = (side: Side): Side => (side === 0 ? 1 : 0);
export const distance = (a: Vec, b: Vec) => Math.hypot(a.x - b.x, a.y - b.y);
const clamp = (n: number, low: number, high: number) =>
  Math.max(low, Math.min(high, n));
export function ownPosition(side: Side, p: Vec): Vec {
  return {
    x: clamp(p.x, -1.6, COURT.width + 1.6),
    y:
      side === 0
        ? clamp(p.y, COURT.net + 0.7, COURT.length + 2.5)
        : clamp(p.y, -2.5, COURT.net - 0.7),
  };
}
export function aimPosition(side: Side, p: Vec): Vec {
  return {
    x: clamp(p.x, 0.15, COURT.width - 0.15),
    y:
      side === 0
        ? clamp(p.y, 0.15, COURT.net - 0.5)
        : clamp(p.y, COURT.net + 0.5, COURT.length - 0.15),
  };
}
export function redZone(p: Vec) {
  const edge = Math.min(p.x, COURT.width - p.x);
  const baseline = Math.min(p.y, COURT.length - p.y);
  return (
    edge < 0.85 || baseline < 0.8 || (Math.abs(p.y - COURT.net) < 5 && edge < 2)
  );
}
export function recoverySpot(side: Side, opponent: Vec, speed = 0): Vec {
  const center = COURT.width / 2;
  const limit = 3 * 0.3048;
  const depth = side === 0 ? opponent.y : COURT.length - opponent.y;
  const offset = clamp(Math.min(depth, limit * (1 - speed / 2.2)), -limit, limit);
  return { x: center + clamp(center - opponent.x, -limit, limit), y: side === 0 ? COURT.length + offset : -offset };
}

export function resetGuide(s: Practice, side: Side): Vec {
  const opponent = s.players[other(side)];
  return recoverySpot(side, opponent.pos, Math.hypot(opponent.velocity.x, opponent.velocity.y));
}

/** Commit a tap or completed swipe to a fixed spot on the hitter's half. */
export function resetPlayer(s: Practice, side: Side, point: Vec, start?: Vec): boolean {
  if (s.phase !== "live" || s.flight?.hitter !== side || (side === 1 && s.settings.mode !== "local")) return false;
  const player = s.players[side], white = resetGuide(s, side);
  let toWhite = distance(point, white) <= 0.85;
  if (start && distance(start, player.pos) <= 0.85) {
    const dx = point.x - start.x, dy = point.y - start.y, length = Math.hypot(dx, dy);
    const wx = white.x - player.pos.x, wy = white.y - player.pos.y, gap = Math.hypot(wx, wy);
    toWhite ||= length > 0 && length <= Math.min(1.2, gap) && dx * wx + dy * wy >= 0.95 * length * gap;
  }
  player.destination = ownPosition(side, toWhite ? white : point);
  player.resetRally = s.rally;
  return true;
}
export function createPractice(settings: Settings): Practice {
  const player = (y: number): Player => ({
    pos: { x: 4.115, y },
    destination: { x: 4.115, y },
    velocity: { x: 0, y: 0 },
    settled: 0,
    aim: null,
    kind: "cross",
    madeNetVolley: false,
  });
  return {
    settings,
    players: [player(24.6), player(-0.8)],
    score: [0, 0],
    server: 1,
    phase: "ready",
    flight: null,
    ball: { x: 4.115, y: -0.8 },
    rally: 0,
    time: 0,
    reactAt: 0,
    approach: false,
    lastContact: "Get ready",
    history: [],
    balanced: [0, 0],
    attempts: [0, 0],
    winsInRow: 0,
    reactionCooldown: 0,
    racketReaction: false,
    resultElapsed: 0,
    feedback: {
      title: "Read. Move. Settle.",
      reason:
        "Move toward the landing marker early, then give yourself room to stop before contact.",
      tip: "After hitting, recover toward the dashed coverage circle. Your shot is played automatically when the ball reaches you.",
      tone: "neutral",
    },
  };
}
export function presetAim(side: Side, kind: ShotKind, position: Vec): Vec {
  const oppositeX = position.x < COURT.width / 2 ? COURT.width - 1.4 : 1.4;
  const x =
    kind === "line"
      ? clamp(position.x, 0.5, COURT.width - 0.5)
      : kind === "angle"
        ? oppositeX < 4
          ? 0.55
          : COURT.width - 0.55
        : oppositeX;
  const depth = kind === "angle" ? 8.4 : kind === "lob" ? 2.2 : 1.8;
  return { x, y: side === 0 ? depth : COURT.length - depth };
}
export function movePlayer(player: Player, dt: number, maxSpeed: number, acceleration = 11) {
  const d = distance(player.pos, player.destination);
  const targetSpeed = Math.min(maxSpeed, Math.sqrt(2 * acceleration * d));
  const desired =
    d > 0.02
      ? {
          x: ((player.destination.x - player.pos.x) / d) * targetSpeed,
          y: ((player.destination.y - player.pos.y) / d) * targetSpeed,
        }
      : { x: 0, y: 0 };
  const delta = distance(player.velocity, desired);
  const fraction = delta > 0 ? Math.min(1, (acceleration * dt) / delta) : 1;
  player.velocity.x += (desired.x - player.velocity.x) * fraction;
  player.velocity.y += (desired.y - player.velocity.y) * fraction;
  player.pos.x += player.velocity.x * dt;
  player.pos.y += player.velocity.y * dt;
}
export function contactChance(
  difficulty: Difficulty,
  settled: number,
  gap: number,
  speed: number,
  risky: boolean,
) {
  if (gap > 1.35) return 0;
  if (gap <= 0.85 && settled >= 0.18 && speed < 2.2)
    return LEVELS[difficulty].accuracy;
  const stretchPenalty = Math.max(0, gap - 0.6) * 0.3;
  return clamp(
    LEVELS[difficulty].accuracy -
      0.22 -
      stretchPenalty -
      (speed > 3 ? 0.13 : 0) -
      (risky ? 0.14 : 0),
    0.12,
    0.78,
  );
}
export function flightPosition(f: Flight): Vec {
  const t = Math.min(1, f.elapsed / f.duration);
  if (t < 0.8)
    return {
      x: f.from.x + ((f.landing.x - f.from.x) * t) / 0.8,
      y: f.from.y + ((f.landing.y - f.from.y) * t) / 0.8,
    };
  return {
    x: f.landing.x + ((f.contact.x - f.landing.x) * (t - 0.8)) / 0.2,
    y: f.landing.y + ((f.contact.y - f.landing.y) * (t - 0.8)) / 0.2,
  };
}

export function ballHeight(f: Flight, t = f.elapsed / f.duration) {
  if (t >= 0.8) return 1.14 * Math.sin(clamp((t - 0.8)/0.2, 0, 1) * Math.PI/2);
  const u = t / 0.8;
  return (f.originHeight ?? (f.serve ? 2.73 : 0.93)) * (1-u) + Math.sin(u*Math.PI) * f.loft * 1.7;
}

export function inServiceBox(p: Vec, side: Side) {
  const depth = (p.y-COURT.net) * (side === 0 ? 1 : -1);
  return p.x >= 0 && p.x <= COURT.width && depth >= 0 && depth <= 6.4;
}

export function airContact(s: Practice, side: Side, after: number): AirContact | undefined {
  const f = s.flight;
  const p = s.players[side];
  if (!f || f.hitter === side || f.fault || f.serve || after >= 0.8) return;
  if (p.netEffort) return p.netEffort.rally === s.rally ? p.netEffort : undefined;
  if (!inServiceBox(p.pos, side)) return;
  const vx = f.landing.x - f.from.x, vy = f.landing.y - f.from.y;
  const length = Math.hypot(vx,vy);
  if (length < 0.01) return;
  const along = ((p.pos.x-f.from.x)*vx + (p.pos.y-f.from.y)*vy) / length;
  const start = Math.max(0, (along-1.95)/length), end = Math.min(1,(along+1.95)/length);
  if (end*0.8 < after || start > end) return;
  let best: AirContact | undefined;
  let bestCost = Infinity;
  const steps = Math.max(1, Math.ceil((end-start)*length/0.09)), sign = side === 0 ? 1 : -1;
  for (let i = 0; i <= steps; i++) {
    const u = Math.max(after/0.8, start+(end-start)*i/steps), t = u*0.8;
    const point = {x: f.from.x+vx*u, y: f.from.y+vy*u}, h = ballHeight(f,t);
    const dx = point.x-p.pos.x, ahead = (p.pos.y-point.y)*sign, gap = Math.hypot(dx,ahead);
    if (h < 0.14 || (point.y-COURT.net)*sign < 0.05 || ahead < -0.45) continue;
    let stroke: NetStroke;
    let cost: number;
    let reachable = true;
    if (h >= 2.13) {
      const reach = Math.hypot(gap, Math.max(0,h-2.16));
      if (reach > 1.16) continue;
      stroke = h <= 2.66 && gap <= 0.74 ? "overhead" : "jump";
      cost = (stroke === "overhead" ? 0 : 2) + reach;
      reachable = reach <= 1;
    } else if (gap <= 0.9) {
      stroke = "volley"; cost = 0.8 + t;
    } else {
      const reach = Math.hypot(dx/1.7, ahead/1.22);
      if (h > 1.72 || Math.abs(dx)<0.48 || reach>1.14) continue;
      stroke = "dive"; cost = 3+reach; reachable = reach<=1;
    }
    if (!reachable) cost += 6;
    if (cost < bestCost) {
      best = { stroke, t, point, height: h, reachable };
      bestCost = cost;
    }
  }
  return best;
}
function botAim(s: Practice, random: () => number): Vec {
  const profile = PROFILES[s.settings.profile];
  const opponent = s.players[0].pos;
  const openX = opponent.x < 4.115 ? COURT.width - 0.5 : 0.5;
  const attacking = random() < profile.risk;
  let x = attacking ? openX : s.players[1].pos.x < 4.115 ? 6.6 : 1.6;
  let depth = profile.depth;
  if (s.settings.profile === "retriever")
    x = clamp(8.23 - opponent.x, 1.5, 6.73);
  if (s.approach && s.players[1].pos.y > 5) {
    x = openX;
    depth = 5;
  }
  return {
    x: clamp(x + (random() - 0.5) * 0.5, 0.2, 8.03),
    y: COURT.length - depth,
  };
}
export function quickNetFeet(s: Practice, side: Side) {
  return s.phase === "live" && !s.flight?.fault && (side === 0 || s.settings.mode === "local")
    && s.players[side].madeNetVolley && Math.abs(s.players[side].pos.y - COURT.net) <= 6.4;
}

export function splitStep(s: Practice, side: Side, serveLead = 0) {
  const f = s.flight;
  if (s.phase !== "live" || !f || f.fault) return;
  const player = s.players[side];
  if (serveLead > 0) {
    if (f.serve && f.hitter !== side && serveLead <= 0.3) player.splitForReturn = s.rally;
    return;
  }
  const ball = flightPosition(f);
  const farSide = side === 0 ? ball.y < COURT.net : ball.y > COURT.net;
  if (f.hitter !== side || !farSide || distance(ball, f.landing) > 3) return;
  player.splitForReturn = s.rally + 1;
  if ((player.pos.y - player.destination.y) * (side === 0 ? 1 : -1) > 0) {
    player.destination = { ...player.pos };
    player.velocity = { x: 0, y: 0 };
  }
}

export function pointSplitSummary(s: Practice) {
  if (s.flight?.hitter === 1 && !s.flight.fault) {
    return s.players[0].splitForReturn === s.rally
      ? "Timed split · ball stayed out of reach" : "No timed split before the missed return";
  }
  const shot = s.players[0].lastReturn;
  if (!shot) return "No rally shot to apply a split bonus";
  const base = Math.round(100 * shot.base), final = Math.round(100 * shot.accuracy);
  if (!shot.split) return `No timed split on your last shot · ${base}% placement`;
  return base === final ? `Timed split on your last shot · already at ${final}%`
    : `Timed split on your last shot · ${base}% → ${final}%`;
}

function courtLength(contact: Vec, target: Vec, side: Side) {
  const dx = target.x - contact.x, dy = target.y - contact.y;
  if (Math.abs(dy) < 0.001) return 0;
  const baseline = ((side === 0 ? 0 : COURT.length) - contact.y) / dy;
  const sideline = Math.abs(dx) < 0.001 ? Infinity : ((dx > 0 ? COURT.width : 0) - contact.x) / dx;
  return Math.hypot(dx, dy) * Math.max(0, Math.min(baseline, sideline));
}

function returnDecision(s: Practice, side: Side, aim: Vec, contactChance: number) {
  const incoming = s.flight!, player = s.players[side], pos = player.pos;
  const origin = incoming.from, kind = player.kind;
  const dot = (origin.x-pos.x)*(aim.x-pos.x) + (origin.y-pos.y)*(aim.y-pos.y);
  const cos = dot / Math.max(0.001, distance(origin,pos) * distance(aim,pos));
  const change = !incoming.serve && Math.abs(origin.x - aim.x) >= 1.5 && cos < Math.cos(8*Math.PI/180);
  const shorter = change && courtLength(pos,aim,side) + 0.35 < courtLength(pos,origin,side);
  let base = contactChance;
  if (!incoming.serve) {
    const placement = kind === "angle" ? 2/3 : kind === "line" || change ? 4/5 : kind === "cross" ? 7/8 : 1;
    base = Math.min(base, placement);
  }
  const split = player.splitForReturn === s.rally;
  let lesson = "Give your crosscourt target more room inside the lines.";
  if (change) {
    lesson = (shorter ? "Changing direction to the shorter side" : "Changing direction")
      + " was the lower-percentage play. Rally crosscourt and wait for a short ball.";
  } else if (kind === "angle") lesson = "The short angle left little room. Aim deeper crosscourt.";
  else if (kind === "line") lesson = "Down the line leaves less margin. Wait for a short ball to attack.";
  else if (kind === "lob") lesson = "Aim your lob higher and toward the middle.";
  return {base, split, accuracy: Math.min(1, base * (split ? 1.2 : 1)), lesson};
}

export function canApproach(s: Practice, side: Side) {
  const f = s.flight;
  return s.phase === "live" && f !== null && f.hitter === side && !f.fault && !f.serve && f.elapsed < 0.8 * f.duration;
}

export function steerPlayer(s: Practice, side: Side, target: Vec) {
  const f = s.flight;
  if (s.phase !== "live" || !f || f.fault) return;
  const p = s.players[side];
  const ahead = (p.pos.y - target.y) * (side === 0 ? 1 : -1);
  if (ahead > 0 && f.hitter !== side) {
    const limit = interceptPoint(s, side).y;
    target = { x: target.x, y: side === 0 ? Math.max(target.y, Math.min(limit, p.pos.y)) : Math.min(target.y, Math.max(limit, p.pos.y)) };
  }
  p.destination = ownPosition(side, target);
  if (f.hitter === side) p.resetRally = s.rally;
}

/** A short directional swipe commits the full run; stroke selection stays intact. */
export function swipeTowardGuide(s: Practice, side: Side, delta: Vec): boolean {
  const f = s.flight;
  if (s.phase !== "live" || !f || f.fault) return false;
  const p = s.players[side];
  const target = f.hitter === side ? resetGuide(s, side) : interceptPoint(s, side);
  const path = {x: target.x - p.pos.x, y: target.y - p.pos.y};
  const length = Math.hypot(delta.x, delta.y), gap = Math.hypot(path.x, path.y);
  if (length < 0.001 || gap < 0.15 || (delta.x * path.x + delta.y * path.y) / (length * gap) < 0.65) return false;
  p.destination = ownPosition(side, target);
  if (f.hitter === side) p.resetRally = s.rally;
  return true;
}

export function tapInPlace(s: Practice, side: Side, serveLead = 0) {
  const f = s.flight, p = s.players[side];
  if (s.phase !== "live" || !f) return;
  const air = airContact(s, side, f.elapsed / f.duration);
  if (air?.reachable && distance(p.pos, p.destination) <= 0.65) {
    p.kind = "line";
    p.aim = {x: s.players[other(side)].pos.x < COURT.width / 2 ? COURT.width - 1.4 : 1.4,
      y: side === 0 ? 1.8 : COURT.length - 1.8};
  } else splitStep(s, side, serveLead);
}

function endPoint(s: Practice, winner: Side, feedback: Feedback, random: () => number) {
  s.score[winner]++;
  s.feedback = feedback;
  s.history = [feedback, ...s.history].slice(0, 8);
  s.phase =
    s.score[winner] >= 7 && s.score[winner] - s.score[other(winner)] >= 2
      ? "finished"
      : "point";
  s.winsInRow = winner === 0 ? s.winsInRow + 1 : 0;
  s.racketReaction = s.settings.mode === "bot" && s.winsInRow >= 2 && s.reactionCooldown === 0 && random() < 0.5;
  if (s.racketReaction) s.reactionCooldown = random() < 0.5 ? 2 : 3;
  if (s.phase === "finished" && s.settings.mode === "bot") s.reactionCooldown = Math.max(0, s.reactionCooldown - 1);
  s.resultElapsed = 0;
  for (const p of s.players) { p.destination = { ...p.pos }; p.velocity = { x: 0, y: 0 }; }
}
export function playerName(s: Practice, side: Side) {
  return side === 0
    ? s.settings.mode === "local"
      ? "Player 1"
      : "You"
    : s.settings.mode === "local"
      ? "Player 2"
      : PROFILES[s.settings.profile].name;
}
function launch(
  s: Practice,
  hitter: Side,
  aim: Vec,
  kind: ShotKind,
  fault: string | null,
  explanation: string,
  serve = false,
) {
  const bot = hitter === 1 && s.settings.mode === "bot";
  const from = { ...s.players[hitter].pos };
  const red = redZone(aim);
  const landing = { ...aim };
  if (fault === "wide") landing.x = aim.x < 4.115 ? -0.5 : 8.73;
  if (fault === "long") landing.y = hitter === 0 ? -0.6 : COURT.length + 0.6;
  if (fault === "net") landing.y = COURT.net + (hitter === 0 ? 0.25 : -0.25);
  const contact = {
    x: landing.x,
    y: landing.y + (hitter === 0 ? -1 : 1) * (kind === "angle" ? 0.45 : 1.1),
  };
  if (serve) {
    contact.y = hitter === 0 ? 0.3 : COURT.length - 0.3;
    contact.x =
      from.x +
      ((landing.x - from.x) * (contact.y - from.y)) / (landing.y - from.y);
  }
  const profile = PROFILES[s.settings.profile];
  const pace = bot ? profile.pace * LEVELS[s.settings.difficulty].pace : 1;
  const loft = kind === "lob" ? 2.5 : bot ? profile.loft : 1;
  const duration = clamp(
    distance(from, landing) / (15 * pace) + 0.35 + (loft - 1) * 0.45,
    0.85,
    2.65,
  );
  s.flight = {
    from,
    landing,
    contact,
    elapsed: 0,
    duration,
    hitter,
    red,
    fault,
    explanation,
    loft,
    serve,
  };
  s.ball = from;
  s.players[other(hitter)].settled = 0;
  s.reactAt = s.time + LEVELS[s.settings.difficulty].reaction;
  s.rally++;
  if (bot) {
    s.approach =
      s.settings.profile === "volley" ||
      (s.settings.profile === "allcourt" && from.y > 3);
    s.players[1].destination = s.approach
      ? { x: clamp(aim.x, 2, 6.23), y: 8 }
      : resetGuide(s, 1);
    if (s.settings.profile === "retriever") s.players[1].destination.y = -1.7;
  } else {
    const player = s.players[hitter];
    player.destination = { ...(player.netEffort?.landing ?? player.pos) };
  }
}
export function startPoint(s: Practice) {
  if (s.phase === "finished" || s.phase === "live") return;
  s.server = (s.score[0] + s.score[1]) % 2 === 0 ? 1 : 0;
  s.players.forEach((p, side) => {
    p.pos = { x: 4.115, y: side === 0 ? 24.6 : -0.8 };
    p.destination = { ...p.pos };
    p.velocity = { x: 0, y: 0 };
    p.settled = 0;
    p.aim = null;
    p.madeNetVolley = false;
    p.netEffort = undefined;
    p.splitForReturn = undefined;
    p.lastReturn = undefined;
  });
  s.rally = 0;
  s.approach = false;
  s.phase = "live";
  s.racketReaction = false;
  s.lastContact = "Opening serve";
  // A repeatable legal serve starts each point so the exercise stays about footwork.
  launch(
    s,
    s.server,
    { x: s.server === 1 ? 2.5 : 5.73, y: s.server === 1 ? 17.2 : 6.57 },
    "cross",
    null,
    "",
    true,
  );
  s.feedback = {
    title: "Find the bounce early.",
    reason:
      "The small ring marks where you can meet the ball after its bounce. Move there, slow down, and prepare your shot.",
    tip: "You can change your aim before contact. A quick swipe changes your target, never your running speed.",
    tone: "neutral",
  };
}
export function interceptPoint(s: Practice, side: Side): Vec {
  const f = s.flight!;
  const p = s.players[side].pos;
  const effort = s.players[side].netEffort;
  if (effort?.rally === s.rally) return effort.landing;
  const air = inServiceBox(p,side) && f.loft >= 2 ? airContact(s,side,f.elapsed/f.duration) : undefined;
  if (air?.reachable) return air.point;
  const nearNet = side === 0 ? p.y < 19 : p.y > 4.77;
  if (nearNet && !f.serve && f.loft < 2) {
    const denominator = f.landing.y - f.from.y;
    const t = (p.y - f.from.y) / denominator;
    if (t > 0 && t < 1)
      return { x: f.from.x + (f.landing.x - f.from.x) * t, y: p.y };
  }
  return f.contact;
}
function returnBall(
  s: Practice,
  side: Side,
  volley: boolean,
  random: () => number,
  air?: AirContact,
) {
  const p = s.players[side];
  const incoming = s.flight!;
  const contact = volley ? s.ball : incoming.contact;
  const gap = distance(p.pos, contact);
  const speed = Math.hypot(p.velocity.x, p.velocity.y);
  const bot = side === 1 && s.settings.mode === "bot";
  const aim = bot ? botAim(s, random) : p.aim || presetAim(side, p.kind, p.pos);
  const risk = redZone(aim);
  const balanced = gap <= 0.85 && p.settled >= 0.18 && speed < 2.2;
  s.attempts[side]++;
  if (balanced) s.balanced[side]++;
  let chance = contactChance(
    s.settings.difficulty,
    p.settled,
    gap,
    speed,
    risk,
  );
  if (bot) {
    const level = LEVELS[s.settings.difficulty];
    chance = balanced
      ? level.botAccuracy - (risk ? level.riskPenalty : 0)
      : Math.min(0.78, chance);
  } else {
    const placement = air ? (air.stroke === "dive" ? 0.73 : 0.92) : chance;
    p.lastReturn = returnDecision(s, side, aim, placement);
    chance = p.lastReturn.accuracy;
  }
  const miss = random() >= chance;
  const actor = playerName(s, side);
  const reason = balanced
    ? `${actor} arrived early and balanced.`
    : gap > 0.85
      ? `Contact was stretched, ${gap.toFixed(1)} m from the ball.`
      : speed >= 2.2
        ? `${actor} ${side === 0 && s.settings.mode === "bot" ? "were" : "was"} still moving through contact.`
        : `${actor} arrived too late to set the feet.`;
  const strokeName = air?.stroke === "jump" || air?.stroke === "overhead" ? "overhead" : air?.stroke === "dive" ? "diving volley" : "volley";
  s.lastContact = `${playerName(s, side)} · ${balanced ? "Balanced" : "Rushed"}${volley ? " " + strokeName : ""}`;
  p.aim = null;
  let fault: string | null = null;
  if (miss)
    fault = risk
      ? Math.min(aim.x, 8.23 - aim.x) < 1
        ? "wide"
        : "long"
      : speed > 3
        ? "net"
        : "long";
  const explanation = balanced
    ? `Balanced contact, with a ${Math.round((1 - chance) * 100)}% chance of missing the target.`
    : `${reason} The available shot margin fell to ${Math.round(chance * 100)}%.`;
  s.feedback = {
    title: balanced
      ? "Early feet. Quiet contact."
      : "Give yourself a little more time.",
    reason,
    tip: risk
      ? "You chose a red-zone target. A rushed contact leaves very little margin."
      : "Recover toward the coverage circle as your opponent prepares.",
    tone: balanced ? "positive" : "neutral",
  };
  const kind = bot && s.settings.profile === "retriever" ? "lob" : p.kind;
  launch(s, side, aim, kind, fault, explanation);
  const outgoing = s.flight!;
  if (air) {
    outgoing.from = { ...air.point };
    outgoing.originHeight = air.height;
    s.ball = { ...air.point };
    outgoing.netStroke = air.stroke;
    if (air.stroke === "dive") {
      outgoing.duration *= 1.18;
      outgoing.loft = 1.02;
    }
    if (air.stroke === "jump" || air.stroke === "overhead") {
      outgoing.duration *= 0.78;
      outgoing.loft = 0.42;
    }
  }
  outgoing.backhand = (contact.x - p.pos.x) * (side === 0 ? 1 : -1) < 0;
  outgoing.volley = volley;
  const depth = side === 0 ? COURT.length - incoming.landing.y : incoming.landing.y;
  outgoing.returnedShort = !fault && !incoming.serve && !volley && depth >= 5 && depth < COURT.net;
  if (!bot && !fault && volley && Math.abs(p.pos.y - COURT.net) <= 6.4) p.madeNetVolley = true;
  for (const [i, player] of s.players.entries()) {
    if (fault || ((i === 0 || s.settings.mode === "local") && (player.pos.y - player.destination.y) * (i === 0 ? 1 : -1) > 0)) {
      player.destination = { ...player.pos };
      player.velocity = { x: 0, y: 0 };
    }
  }
}
export function stepPractice(
  s: Practice,
  dt: number,
  random: () => number = Math.random,
) {
  if (s.phase !== "live" || !s.flight) {
    if (s.phase === "point" || s.phase === "finished") s.resultElapsed = Math.min(2, s.resultElapsed + Math.max(0, dt));
    return;
  }
  dt = Math.min(0.04, Math.max(0, dt));
  s.time += dt;
  const f = s.flight;
  const receiver = other(f.hitter);
  const previous = f.elapsed / f.duration;
  const receiving = s.players[receiver];
  const air = airContact(s, receiver, previous);
  if (!receiving.netEffort && air && (air.stroke === "jump" || air.stroke === "dive")) {
    const remaining = (air.t-previous)*f.duration;
    if (remaining <= (air.stroke === "jump" ? 0.23 : 0.21)) {
      const from = {...receiving.pos}, gap = distance(from,air.point);
      const scale = Math.min(air.stroke === "dive" ? 0.94 : 0.34, gap*0.55, (remaining+0.1)*4)/Math.max(0.01,gap);
      const landing = ownPosition(receiver,{x: from.x+(air.point.x-from.x)*scale,y: from.y+(air.point.y-from.y)*scale});
      const needed = air.stroke === "jump" ? Math.max(0,air.height-2.66)/3.2 : Math.max(0,gap-.94)/5.5;
      receiving.netEffort = {...air, reachable: air.reachable && remaining+dt>=needed,
        rally: s.rally,start: s.time-dt,impact: s.time-dt+remaining,from,landing};
      receiving.destination = landing;
    }
  }
  if (!f.fault && s.settings.mode === "bot" && receiver === 1 && s.time >= s.reactAt) {
    s.players[1].destination = ownPosition(1, interceptPoint(s, 1));
  }
  s.players.forEach((p, i) => {
    if (p.netEffort) {
      const e = p.netEffort;
      if (s.time < e.impact + (e.stroke === "dive" ? .55 : .32)) {
        const t = clamp((s.time-e.start)/(e.impact-e.start+.10),0,1), u = t*t*(3-2*t);
        p.pos = {x: e.from.x+(e.landing.x-e.from.x)*u, y: e.from.y+(e.landing.y-e.from.y)*u};
        p.velocity = { x: 0, y: 0 };
        p.settled = 0;
        return;
      }
      p.netEffort = undefined;
    }
    const maxSpeed =
      i === 1 && s.settings.mode === "bot"
        ? PROFILES[s.settings.profile].speed *
          LEVELS[s.settings.difficulty].speed
        : 6;
    const boost = quickNetFeet(s, i as Side) ? 2 : 1;
    movePlayer(p, dt, maxSpeed * boost, 11 * boost);
    if (Math.abs(p.pos.y - COURT.net) > 6.4) p.madeNetVolley = false;
    p.pos = ownPosition(i as Side, p.pos);
    const target = interceptPoint(s, i as Side);
    p.settled =
      distance(p.pos, target) <= 0.85 &&
      Math.hypot(p.velocity.x, p.velocity.y) < 2.2
        ? p.settled + dt
        : 0;
  });
  f.elapsed += dt;
  s.ball = flightPosition(f);
  const progress = f.elapsed / f.duration;
  const net = airContact(s, receiver, previous);
  if (net?.reachable && net.t >= previous - 0.000001 && net.t <= progress + 0.000001) {
    s.ball = {...net.point};
    returnBall(s,receiver,true,random,net);
    return;
  }
  if (!f.serve && !f.fault && f.elapsed >= f.duration * 0.8 && f.elapsed - dt < f.duration * 0.8
      && (f.hitter === 0 || s.settings.mode === "local")) {
    const hitter = s.players[f.hitter];
    if (hitter.resetRally !== s.rally && (hitter.pos.y - hitter.destination.y) * (f.hitter === 0 ? 1 : -1) > 0) {
      splitStep(s, f.hitter);
    }
  }
  if (f.fault && progress >= 0.8) {
    const opponentMiss = f.hitter === 1;
    const goodRisk = f.red && f.explanation.startsWith("Balanced");
    endPoint(s, receiver, {
      title: `${playerName(s, f.hitter)} missed ${f.fault}.`,
      reason: opponentMiss ? f.explanation : [
        f.fault === "net" ? "Your shot hit the net." : `Your shot landed ${f.fault}.`,
        f.explanation, s.players[0].lastReturn?.lesson,
      ].filter(Boolean).join(" "),
      tip:
        opponentMiss && f.red
          ? "A good miss to draw out. You made the opponent play a high-risk red-zone shot. Accept the occasional winner there; that risk can pay you back later."
          : goodRisk
            ? "A good miss in execution. You were balanced and committed to your target. Give the line more space next time."
            : f.red
              ? "The target was in the red zone. When stretched, choose a higher-margin ball through the middle and recover."
              : "Read the direction sooner, move before the bounce, then brake before contact.",
      tone: (opponentMiss && f.red) || goodRisk ? "positive" : "neutral",
    }, random);
    return;
  }
  const ballOnReceiverSide =
    receiver === 0 ? s.ball.y > COURT.net + 0.8 : s.ball.y < COURT.net - 0.8;
  // Volleys happen before the bounce; lobs pass above volley reach.
  if (
    !f.fault &&
    !f.serve &&
    !inServiceBox(receiving.pos,receiver) && !receiving.netEffort &&
    f.loft < 2 &&
    progress < 0.76 &&
    ballOnReceiverSide &&
    distance(s.players[receiver].pos, s.ball) < 0.9
  ) {
    returnBall(s, receiver, true, random);
    return;
  }
  if (progress < 1) return;
  const gap = distance(s.players[receiver].pos, f.contact);
  if (gap > 1.35 || receiving.netEffort) {
    const riskyWinner =
      f.red && (f.hitter === 1 || s.settings.mode === "local");
    endPoint(s, f.hitter, {
      title: `${playerName(s, f.hitter)} wins the point.`,
      reason: `${playerName(s, receiver)} finished ${gap.toFixed(1)} m from the contact point, beyond the 1.35 m reach. ${s.players[receiver].pos.y < 19 && receiver === 0 && f.loft >= 2 ? "The lob went over your net position." : "The ball arrived before the player could get there."}`,
      tip: riskyWinner
        ? `Good tactical concession for ${playerName(s, receiver).toLowerCase()}. ${playerName(s, f.hitter)} made a red-zone winner. The coverage asked for a high-risk shot; accept this one and keep asking for that precision.`
        : "Recover to the white circle, tap around the far bounce to split, then move early toward yellow.",
      tone: riskyWinner ? "positive" : "neutral",
    }, random);
    return;
  }
  returnBall(s, receiver, false, random);
}
