import simd

/// One continuous string-bed path, expressed in the player's right/up/forward
/// coordinates. Shared tangents carry the racket through impact and extension.
struct GroundstrokePath {
  let strings, shaft: CourtPoint3D

  init(time t: Float, backhand: Bool, strike: CourtPoint3D, rush: Float, power: Bool, shoulderHeight: Float = 1.45, compactLoop: Bool = false) {
    let s: Float = backhand ? -1 : 1
    let low = max(0,min(1,(1.10-strike.y)/0.85))
    func ease(_ t: Float, _ a: Float, _ b: Float) -> Float {
      let u = max(0,min(1,(t-a)/(b-a)))
      return u*u*(3-2*u)
    }
    func blade(_ a: CourtPoint3D, _ b: CourtPoint3D, _ start: Float, _ end: Float) -> CourtPoint3D {
      let from = simd_normalize(a), turn = simd_quatf(from:from,to:simd_normalize(b))
      return simd_slerp(simd_quatf(real:1,imag:.zero),turn,ease(t,start,end)).act(from)
    }
    // Animate the handle through the hitting corridor. Rotating a racket
    // around the string bed makes the wrists reverse direction on low balls.
    let room = max(0,min(1,s*strike.x/0.72))
    let neutral: CourtPoint3D = [-0.12,0.88,0.42]
    let upright: CourtPoint3D = backhand ? [-0.34,0.86,-0.38] : [0.17,0.78,-0.61]
    let lag: CourtPoint3D = backhand ? [-0.52,-0.33,-0.78] : [0.48,-0.55,-0.78]
    let face = simd_normalize(CourtPoint3D(s*(0.40+0.57*room),0.20-1.14*low,0.48-0.16*room))
    let lift: CourtPoint3D = [s*0.75,0.12+0.18*(1-low),0.67]
    let wrap: CourtPoint3D = backhand ? [0.59,0.55,-0.64] : [-0.54,0.20,-0.81]
    let settle: CourtPoint3D = backhand ? [0.39,0.72,-0.54] : [-0.50,-0.16,-0.85]
    let setTime: Float = backhand ? -0.32 : compactLoop ? -0.295 : -0.265
    let lagTime: Float = backhand ? -0.12 : compactLoop ? -0.115 : -0.103
    // Carry the turning racket head through the ball with a shared angular
    // tangent. Easing to a stop on the contact key makes the impact look soft.
    let flat = simd_normalize(lift)-simd_normalize(lag)
    let release = simd_normalize(flat-face*simd_dot(flat,face)) * (power ? 18 : 15)
    if t < setTime { shaft = blade(neutral,upright,-0.79,setTime) }
    else if t < lagTime { shaft = blade(upright,lag,setTime,lagTime) }
    else if !backhand && t < 0 {
      shaft = simd_normalize(strokeArc(at:t,simd_normalize(lag),face,lagTime,0,.zero,release))
    } else if !backhand && t < 0.085 {
      shaft = simd_normalize(strokeArc(at:t,face,simd_normalize(lift),0,0.085,release,.zero))
    } else if t < 0 { shaft = blade(lag,face,lagTime,0) }
    else if t < 0.085 { shaft = blade(face,lift,0,0.085) }
    else if t < 0.29 { shaft = blade(lift,wrap,0.085,0.29) }
    else if t < 0.36 { shaft = blade(wrap,settle,0.29,0.36) }
    else { shaft = blade(settle,neutral,0.36,0.58) }

    // Hold the throat ahead of the sternum so the non-hitting upper arm
    // clears the ribs on the set. The takeback still leaves from these hands.
    let ready = CourtPoint3D(0.015,1.44,0.54)-simd_normalize(neutral)*0.49
    // A shorter loop keeps the hand outside the ribs during the turn
    // and leaves space to drop the racket behind a low incoming ball.
    let set = compactLoop ? CourtPoint3D(0.46-0.04*rush,shoulderHeight-0.055,-0.49+0.21*rush)
      : backhand ? CourtPoint3D(-0.37+0.07*rush,1.16,-0.15+0.09*rush)
      : CourtPoint3D(0.38-0.06*rush,shoulderHeight+0.015-0.04*rush,-0.69+0.23*rush)
    let drop = compactLoop ? CourtPoint3D(0.54,max(0.69,min(1.27,strike.y+0.045)),-0.31+0.15*rush)
      : CourtPoint3D(s*(backhand ? 0.41 : 0.54),max(0.77,min(1.36,strike.y+0.14)),
      (backhand ? -0.19 : -0.42)+0.10*rush)
    let contact = strike-face*0.49
    let extensionPoint = contact + (compactLoop ? CourtPoint3D(-0.115,0.12,0.24)
      : CourtPoint3D(-s*(backhand ? 0.115 : 0.14),0.135,power ? 0.23 : backhand ? 0.16 : 0.21))
    let finish = CourtPoint3D(-s*(backhand ? 0.32 : 0.29),backhand ? 1.66 : 1.70,0.19)
    let carry = finish+CourtPoint3D(-s*0.025,-0.035,-0.10)
    let setVelocity = backhand ? CourtPoint3D(-0.26,-0.38,-0.56) : CourtPoint3D(0.64,-0.64,-0.60)
    let dropVelocity = CourtPoint3D(-s*0.14,-0.10,1.45)
    let contactVelocity = compactLoop ? CourtPoint3D(-1.7,2.0,8.5-1.5*rush) : backhand ? CourtPoint3D(1.65,1.65,4.55) : CourtPoint3D(-2.1,2.35,power ? 12.0 : 11.0)
    let extensionVelocity = CourtPoint3D(-s*1.45,2.28,0.63)
    let finishVelocity = CourtPoint3D(-s*0.48,0.36,-1.05)
    let carryVelocity = CourtPoint3D(s*0.32,-0.76,0.22)
    let hand: CourtPoint3D
    let dropTime: Float = backhand ? -0.145 : compactLoop ? -0.129 : -0.118
    let turn = CourtPoint3D(0.38,1.51,0.02)
    let turning = CourtPoint3D(0.50,0.38,-2.4)
    if !backhand && t < -0.49 { hand = strokeArc(at:t,ready,turn,-0.79,-0.49,.zero,turning) }
    else if t < setTime {
      hand = backhand ? strokeArc(at:t,ready,set,-0.79,setTime,.zero,setVelocity)
        : strokeArc(at:t,turn,set,-0.49,setTime,turning,setVelocity)
    }
    else if t < dropTime { hand = strokeArc(at:t,set,drop,setTime,dropTime,setVelocity,dropVelocity) }
    else if t < 0 { hand = strokeArc(at:t,drop,contact,dropTime,0,dropVelocity,contactVelocity) }
    else if t < 0.062 { hand = strokeArc(at:t,contact,extensionPoint,0,0.062,contactVelocity,extensionVelocity) }
    else if t < 0.255 { hand = strokeArc(at:t,extensionPoint,finish,0.062,0.255,extensionVelocity,finishVelocity) }
    else if t < 0.36 { hand = strokeArc(at:t,finish,carry,0.255,0.36,finishVelocity,carryVelocity) }
    else { hand = strokeArc(at:t,carry,ready,0.36,0.58,carryVelocity,.zero) }
    strings = hand+shaft*0.49
  }
}

/// Cubic segments in metres, with endpoint velocities in metres per second.
private func strokeArc(at t: Float, _ from: CourtPoint3D, _ to: CourtPoint3D, _ start: Float, _ end: Float,
                       _ v0: CourtPoint3D, _ v1: CourtPoint3D) -> CourtPoint3D {
  let dt = end-start, u = max(0,min(1,(t-start)/dt))
  return from+(to-from)*(u*u*(3-2*u)) + dt*u*(1-u)*((1-u)*v0-u*v1)
}

/// A lob lifts from below the ball. Contact velocity joins the low set to the extension,
/// then the hand gathers in front of the shoulders for the next step.
struct LobPath {
  let strings, shaft: CourtPoint3D

  init(time: Float, wing: Float, strike: CourtPoint3D, ready: CourtPoint3D, rushed: Bool) {
    let scale: Float = rushed ? 0.55 : 1
    let level = max(-0.53,min(0.12,(strike.y-1.10)*0.75))
    let face = simd_normalize(CourtPoint3D(wing*0.79,level,0.49))
    let neutral = simd_normalize(CourtPoint3D(-0.12,0.86,0.46))
    let contact = strike-face*0.49
    let under = contact+CourtPoint3D(-wing*0.06,-0.19,-0.25)*scale
    let through = contact+CourtPoint3D(wing*0.025,0.27,0.23)*scale
    let readyHand = ready-neutral*0.49
    let velocity = CourtPoint3D(wing*0.16,2.75,2.25)*scale
    let set: Float = rushed ? -0.105 : -0.18
    let hand: CourtPoint3D
    if time < set {
      hand = strokeArc(at:time,readyHand,under,rushed ? -0.34 : -0.58,set,.zero,.zero)
      shaft = simd_normalize(strokeArc(at:time,neutral,face,rushed ? -0.34 : -0.58,set,.zero,.zero))
    } else if time <= 0 {
      hand = strokeArc(at:time,under,contact,set,0,.zero,velocity)
      shaft = face
    } else {
      let finish = simd_normalize(face+CourtPoint3D(0,0.37,0.06))
      let extended: Float = rushed ? 0.13 : 0.19
      if time <= extended {
        hand = strokeArc(at:time,contact,through,0,extended,velocity,.zero)
        shaft = simd_normalize(strokeArc(at:time,face,finish,0,extended,.zero,.zero))
      } else {
        hand = strokeArc(at:time,through,readyHand,extended,0.54,.zero,.zero)
        shaft = simd_normalize(strokeArc(at:time,finish,neutral,extended,0.54,.zero,.zero))
      }
    }
    strings = hand+shaft*0.49
  }
}

/// Both shots carry a quiet wrist through impact. The slice starts higher,
/// descends into the ball and extends farther before the player recovers.
struct TouchStrokePath {
  let strings, shaft: CourtPoint3D

  init(time: Float, slice: Bool, wing: Float, strike: CourtPoint3D, ready: CourtPoint3D, compact: Bool, highVolley: Float = 0, punch: Bool = false) {
    let scale: Float = compact ? 0.62 : 1
    let low = max(0,min(1,(1.15-strike.y)/0.84))
    let neutral = simd_normalize(CourtPoint3D(-0.10,0.86,0.47))
    // On a high volley keep the head of the racket above the wrist
    // and the handle in front of the shoulder, clear of the face.
    let face = simd_normalize(CourtPoint3D(wing*(0.90-0.43*highVolley),
      0.30-1.22*low+0.57*highVolley,0.22-0.40*highVolley))
    let setFace = simd_normalize(face+CourtPoint3D(0,slice ? 0.62 : 0.17,slice ? -0.54 : -0.11)*scale)
    let finishFace = simd_normalize(face+CourtPoint3D(0,slice ? -0.17 : -0.03,slice ? 0.30 : 0.09)*scale)
    let start: Float = slice ? -0.64 : punch ? -0.34 : -0.30
    let setTime: Float = slice ? -0.245 : punch ? -0.133 : -0.115
    let extended: Float = slice ? 0.155 : punch ? 0.105 : 0.085
    let recover: Float = slice ? 0.58 : punch ? 0.345 : 0.30
    let hand = strike-face*0.49, readyHand = ready-neutral*0.49
    let set = hand + CourtPoint3D(-wing*0.035,slice ? 0.21 : punch ? 0.10 : 0.065,slice ? -0.34 : -0.14+0.06*highVolley)*scale
    // Catch a low ball with an open face. Punch the high volley down
    // and forward, keeping the wrist firm until the extension is complete.
    let height = punch ? 0.025*low-0.085*highVolley : 0
    let finish = hand + CourtPoint3D(wing*0.025,slice ? -0.068 : -0.008+height,slice ? 0.34 : punch ? 0.153 : 0.115)*scale
    let through = CourtPoint3D(wing*0.10,slice ? -0.95 : -0.20+height*10,slice ? 3.55 : punch ? 2.48 : 2.18)*scale
    let wrist: CourtPoint3D
    let from, to: CourtPoint3D
    let a, b: Float
    if time < setTime {
      wrist = strokeArc(at:time,readyHand,set,start,setTime,.zero,.zero)
      (from,to,a,b) = (neutral,setFace,start,setTime)
    } else if time < 0 {
      wrist = strokeArc(at:time,set,hand,setTime,0,.zero,through)
      (from,to,a,b) = (setFace,face,setTime,0)
    } else if time < extended {
      wrist = strokeArc(at:time,hand,finish,0,extended,through,.zero)
      (from,to,a,b) = (face,finishFace,0,extended)
    } else {
      wrist = strokeArc(at:time,finish,readyHand,extended,recover,.zero,.zero)
      (from,to,a,b) = (finishFace,neutral,extended,recover)
    }
    shaft = simd_normalize(strokeArc(at:time,from,to,a,b,.zero,.zero))
    strings = wrist+shaft*0.49
  }
}

/// Short loop for a lateral groundstroke. Move the palm outside the hip
/// first, then roll the racket up through contact and across the chest.
struct RunningDrivePath {
  let strings, shaft: CourtPoint3D

  init(time t: Float, backhand: Bool, strike: CourtPoint3D) {
    let wing: Float = backhand ? -1 : 1
    let level = max(-0.65,min(0.26,(strike.y-1.16)*0.94))
    let face = simd_normalize(CourtPoint3D(wing,level,backhand ? 0.21 : 0.10))
    let impact = strike-face*0.49
    let set = CourtPoint3D(wing*(backhand ? 0.32 : 0.45),max(0.81,min(1.22,impact.y-0.08)),backhand ? 0.23 : 0.14)
    let lag = CourtPoint3D(wing*0.85,-0.24,-0.43)
    let speed = CourtPoint3D(-wing*0.72,1.75,backhand ? 2.85 : 3.55)
    let hand, blade: CourtPoint3D
    let extensionPoint = CourtPoint3D(wing*(backhand ? 0.095 : 0.21),max(1.14,min(1.47,impact.y+0.20)),0.54)
    let high = CourtPoint3D(wing*0.65,0.57,0.44)
    let finish = CourtPoint3D(-wing*0.24,1.52,0.38)
    let wrap = CourtPoint3D(-wing*0.46,0.78,-0.40)
    if t < 0 {
      hand = strokeArc(at:t,set,impact,-0.13,0,.zero,speed)
      blade = strokeArc(at:t,lag,face,-0.13,0,.zero,[0,3.6,5.0])
    } else if t < 0.105 {
      hand = strokeArc(at:t,impact,extensionPoint,0,0.105,speed,[-wing*1.7,1.75,0])
      blade = strokeArc(at:t,face,high,0,0.105,[0,3.6,5.0],[-wing*4,2,0])
    } else {
      hand = strokeArc(at:t,extensionPoint,finish,0.105,0.29,[-wing*1.7,1.75,0],.zero)
      blade = strokeArc(at:t,high,wrap,0.105,0.29,[-wing*4,2,0],.zero)
    }
    shaft = simd_normalize(blade)
    strings = hand+shaft*0.49
  }
}
