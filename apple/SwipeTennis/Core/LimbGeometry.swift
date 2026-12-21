import simd

/// A two-link chain in metres. A missed target changes the endpoint, never the bone lengths.
struct LimbGeometry {
  let upper: Float
  let lower: Float

  /// In a horizontal dive the racket can sweep back under the chin. Lift
  /// the chest about the pelvis before solving the arms, leaving the
  /// contact target and the length of the spine unchanged.
  static func divePosture(_ direction: SIMD3<Float>, hip: SIMD3<Float>, headReach: Float,
                          grip: SIMD3<Float>, weight: Float, brace: Float) -> SIMD3<Float> {
    let head = hip+direction*headReach
    let delta = grip-head
    // Blend out as the free hand takes the load. Use one easing curve
    // so the retreating racket and the brace cannot double the drop.
    let range = (simd_length(delta)-0.19)/0.64
    let release = min(1,max(0,max(range,(brace-0.12)/0.88)))
    let prone = min(1,max(0,(0.68-abs(direction.y))/0.38))
    let lift = weight*prone*prone*(3-2*prone)*(1-release*release*(3-2*release))
    guard lift > 0 else { return direction }
    let axis = simd_normalize(simd_cross(direction,SIMD3<Float>(0,1,0)))
    return simd_quatf(angle:0.345*lift,axis:axis).act(direction)
  }

  /// Socket-to-ankle span on this rig for the bend in a reference pose.
  func span(matching upperRay: SIMD3<Float>, lowerRay: SIMD3<Float>) -> Float {
    let product = simd_length(upperRay)*simd_length(lowerRay)
    guard product > 0.00001 else { return upper+lower }
    let cosine = max(-1,min(1,simd_dot(upperRay,lowerRay)/product))
    return sqrt(max(0,upper*upper+lower*lower+2*upper*lower*cosine))
  }

  func reachable(from root: SIMD3<Float>, toward target: SIMD3<Float>, extensionLimit: Float = 0.997) -> SIMD3<Float> {
    let ray = target-root, length = simd_length(ray)
    let axis = length > 0.00001 ? ray/length : SIMD3<Float>(0,-1,0)
    return root + axis*min((upper+lower)*extensionLimit,max(abs(upper-lower)+0.0001,length))
  }

  /// Rotate a solved joint around the socket–endpoint axis until the skin clears
  /// the court. Moving on this circle preserves both bone lengths and the grip.
  static func clearingCourt(_ joint: SIMD3<Float>, from root: SIMD3<Float>, to end: SIMD3<Float>,
                            clearance: Float, outward: SIMD3<Float>) -> SIMD3<Float> {
    guard joint.y < clearance, simd_distance_squared(root,end) > 0.000001 else { return joint }
    let axis = simd_normalize(end-root)
    let center = root+axis*simd_dot(joint-root,axis)
    let radial = joint-center, radius = simd_length(radial)
    let projected = SIMD3<Float>(0,1,0)-axis*axis.y
    let lift = simd_length(projected)
    guard radius*lift > 0.00001 else { return joint }
    let up = projected/lift, side = simd_cross(axis,up)
    let vertical = min(1,max(-1,(clearance-center.y)/(radius*lift)))
    let original = simd_dot(radial,side)
    let sign: Float = (abs(original) < 0.005 ? simd_dot(outward,side) : original) < 0 ? -1 : 1
    return center+radius*(up*vertical+side*(sign*sqrt(max(0,1-vertical*vertical))))
  }

  func hinge(from root: SIMD3<Float>, to end: SIMD3<Float>, guide: SIMD3<Float>,
             fallback: SIMD3<Float>, extensionLimit: Float = 0.997) -> SIMD3<Float> {
    let ray = reachable(from:root,toward:end,extensionLimit:extensionLimit)-root
    let distance = simd_length(ray), axis = ray/distance
    func projected(_ v: SIMD3<Float>) -> SIMD3<Float> { v-axis*simd_dot(v,axis) }
    var pole = projected(fallback)
    if simd_length_squared(pole) < 0.00001 {
      pole = simd_cross(axis,abs(axis.x) < 0.8 ? [1,0,0] : [0,0,1])
    }
    // Ease toward the anatomical pole through the near-straight singularity.
    // At other angles the measured elbow or knee sets the bend plane.
    var bend = projected(guide-root)
    let influence = max(0,1-simd_length(bend)/0.035)
    bend += simd_normalize(pole)*0.035*influence*influence
    if simd_length_squared(bend)<0.00000001 { bend = pole }
    let along = max(-upper,min(upper,(distance*distance+upper*upper-lower*lower)/(2*distance)))
    return root+axis*along+simd_normalize(bend)*sqrt(max(0,upper*upper-along*along))
  }
}

/// Transport the bend plane as the endpoints move. Near the floor, the
/// allowable directions are one arc. Walk along it instead of jumping
/// between the two sides when a downward-facing hinge crosses its middle.
struct LimbBend {
  private var last: (axis: SIMD3<Float>, radial: SIMD3<Float>, socket: SIMD3<Float>, time: Double)?

  mutating func follow(_ target: SIMD3<Float>, shoulder: SIMD3<Float>, wrist: SIMD3<Float>,
                       time: Double?, floor: Float? = nil, outward: SIMD3<Float> = [1,0,0],
                       speed: Float = 15, floorEase: Float = 0) -> SIMD3<Float> {
    let along = wrist-shoulder
    guard simd_length_squared(along) > 0.000001 else { last = nil; return target }
    let axis = simd_normalize(along)
    let centre = shoulder+axis*simd_dot(target-shoulder,axis)
    let radius = simd_distance(target,centre)
    guard radius > 0.002 else { last = nil; return target }
    let radial = (target-centre)/radius
    let vertical = SIMD3<Float>(0,1,0)-axis*axis.y
    let lift = simd_length(vertical)
    var carried: SIMD3<Float>?, limit: Float = 0
    if let time, let previous = last, abs(time-previous.time)<=0.085,
       simd_distance(shoulder,previous.socket)<0.62 {
      carried = simd_quatf(from:previous.axis,to:axis).act(previous.radial)
      limit = Float(abs(time-previous.time))*(speed+0.35/radius)
    }
    var direction = radial
    // At first contact the legal arc shrinks as a square root. Start
    // turning the knee before that point, easing into the same hard floor.
    let low = centre.y-radius*lift
    if let floor, lift>0.0001, low<floor+floorEase {
      let lead = max(0,low+floorEase-floor)
      let clearance = floorEase > 0 ? floor+lead*lead/(4*floorEase) : floor
      let up = vertical/lift, side = simd_cross(axis,up)
      let halfArc = acos(max(-1,min(1,(clearance-centre.y)/(radius*lift))))
      func angle(_ vector: SIMD3<Float>) -> Float {
        let x = simd_dot(vector,up), y = simd_dot(vector,side)
        let signed = abs(y)<0.001 && x<0 ? (simd_dot(outward,side)<0 ? -Float.pi : .pi) : atan2(y,x)
        return min(halfArc,max(-halfArc,signed))
      }
      var goal = angle(radial)
      if let carried {
        let previous = angle(carried)
        goal = previous+max(-limit,min(limit,goal-previous))
      }
      direction = up*cos(goal)+side*sin(goal)
    } else if let carried {
      let turn = atan2(simd_dot(axis,simd_cross(carried,radial)),simd_dot(carried,radial))
      direction = simd_quatf(angle:max(-limit,min(limit,turn)),axis:axis).act(carried)
    }
    last = time.map { (axis,direction,shoulder,$0) }
    return centre+direction*radius
  }
}

/// A straight limb gives an unreliable twist direction. Transport the last
/// frame along the new bone, then limit only the roll around that bone.
/// The elbow, wrist, knee and shoe targets are independent of this filter.
struct LimbRoll {
  private var last: (rotation: simd_quatf, axis: SIMD3<Float>, root: SIMD3<Float>, time: Double)?

  mutating func follow(_ target: simd_quatf, from root: SIMD3<Float>, to end: SIMD3<Float>,
                       time: Double?, speed: Float) -> simd_quatf {
    guard let time, simd_distance_squared(root,end) > 0.000001 else { last = nil; return target }
    let axis = simd_normalize(end-root)
    var result = target
    if let prior = last, abs(time-prior.time) <= 0.085, simd_distance(root,prior.root) < 0.62,
       simd_dot(prior.axis,axis) > 0 {
      let carried = simd_quatf(from:prior.axis,to:axis)*prior.rotation
      let turn = target*carried.inverse
      let angle = 2*atan2(simd_dot(turn.imag,axis)*(turn.real < 0 ? -1 : 1),abs(turn.real))
      let limit = Float(abs(time-prior.time))*speed
      if abs(angle) > limit {
        // Apply the correction to the current frame to avoid accumulating
        // any drift in the bone direction, even during a long rally.
        result = simd_quatf(angle:(angle < 0 ? -limit : limit)-angle,axis:axis)*target
      }
    }
    last = (result,axis,root,time)
    return result
  }
}

/// Service arms bend in one plane. Retarget to the palm so the wrist stays
/// attached even when the racket drops behind the head or points straight up.
struct ServiceArm {
  struct Rotations {
    let upper, forearm, elbowHalf: simd_quatf
  }
  private var elbow = LimbBend()

  mutating func solve(upper: SIMD3<Float>, forearmToPalm: SIMD3<Float>, knuckles: SIMD3<Float>,
                      shoulder: SIMD3<Float>, clavicle: simd_quatf, palm: SIMD3<Float>, guide: SIMD3<Float>,
                      fallback: SIMD3<Float>, handle: SIMD3<Float>?, time: Double?) -> Rotations {
    let a = simd_length(upper), b = simd_length(forearmToPalm)
    let chain = LimbGeometry(upper:a,lower:b)
    let ray = chain.reachable(from:shoulder,toward:palm)-shoulder
    // Leave space for the biceps and forearm at the bottom of the racket drop.
    let foldedReach = sqrt(a*a+b*b+2*a*b*cos(148 * Float.pi/180))
    let target = shoulder+simd_normalize(ray)*max(foldedReach,simd_length(ray))
    // Keep the bent elbow outside the rib cage as the hand crosses from
    // the front of the body into the racket drop.
    let axis = simd_normalize(ray)
    let outside = clavicle.act(SIMD3<Float>(upper.x > 0 ? 0.85 : -0.85,-0.42,0.38))
    let projected = outside-axis*simd_dot(outside,axis)
    let observed = guide-shoulder
    let pole = projected+(observed-axis*simd_dot(observed,axis))*1.8
    let hinge = chain.hinge(from:shoulder,to:target,guide:shoulder+pole,fallback:fallback)
    let e = elbow.follow(hinge,shoulder:shoulder,wrist:target,time:time)
    let posedUpper = e-shoulder, posedLower = target-e
    let restNormal = simd_normalize(simd_cross(upper,forearmToPalm))
    let normal = simd_normalize(simd_cross(posedUpper,posedLower))
    // Raise the upper arm through the side of the shoulder so its resting
    // and overhead directions never have to define a half-turn on their own.
    let armAxis = simd_normalize(posedUpper)
    let lateral = SIMD3<Float>(upper.x > 0 ? 1 : -1,0,0)
    let abduction = simd_quatf(from:simd_normalize(upper),to:lateral)
    let swing = simd_quatf(from:clavicle.act(lateral),to:armAxis)*clavicle*abduction
    let from = swing.act(restNormal)
    let swivel = atan2(simd_dot(armAxis,simd_cross(from,normal)),max(0.45,simd_dot(from,normal)))
    let humerus = simd_quatf(angle:swivel,axis:armAxis)*swing
    let unbend = simd_quatf(from:simd_normalize(forearmToPalm),to:simd_normalize(upper))
    let flex = simd_quatf(from:armAxis,to:simd_normalize(posedLower))
    let identity = simd_quatf(real:1,imag:.zero)
    // Skin the elbow along the flexion arc. Halfway along the actual bend
    // stays continuous on a power serve even when total rotation passes 180°.
    let halfFlex = simd_slerp(identity,flex,0.5)
    var elbowHalf = halfFlex*humerus*simd_slerp(identity,unbend,0.5)
    var forearm = flex*humerus*unbend
    if let handle {
      // Pronation turns around the elbow-to-grip line. The shaft carries
      // progressively less roll information as it lines up with the forearm.
      let axis = simd_normalize(posedLower)
      let across = forearm.act(simd_normalize(knuckles))
      let x = simd_dot(across,handle)-simd_dot(across,axis)*simd_dot(handle,axis)
      let y = simd_dot(axis,simd_cross(across,handle))
      let roll = atan2(y,1+max(0,x))
      forearm = simd_quatf(angle:roll,axis:axis)*forearm
      elbowHalf = simd_quatf(angle:roll*0.5,axis:halfFlex.act(armAxis))*elbowHalf
    }
    return Rotations(upper:humerus,forearm:forearm,elbowHalf:elbowHalf)
  }
}

/// Raúl's shirt is weighted to the spine, chest and clavicles. A lifted
/// shoulder can tilt much farther than the ribs underneath it. Separate
/// those motions without feeding any changes back into the arm or leg IK.
enum RaulTorso {
  static func ribs(chest: simd_quatf, spine: CourtPoint3D) -> simd_quatf {
    let chestUp = chest.act([0,1,0])
    let sideways = simd_cross(chestUp,spine)
    let bend = simd_length_squared(sideways)
    guard bend > 0.000001, simd_dot(chestUp,spine) > 0 else { return chest }
    // Retain small bends. Progressively transfer excess shoulder roll to
    // the clavicles while retaining the player's lean and axial rotation.
    let support = 0.62*bend/(bend+0.095)
    let target = simd_normalize(chestUp+(spine-chestUp)*support)
    return simd_quatf(from:chestUp,to:target)*chest
  }

  /// Remove only excess roll about the upper arm. Fade out near full
  /// overhead extension where the shortest swing has no unique axis.
  static func serveSleeve(rotation: simd_quatf, ribs: simd_quatf, rest: CourtPoint3D,
                          direction: CourtPoint3D, weight: Float) -> simd_quatf {
    let source = ribs.act(rest)
    let blend = min(1,max(0,(simd_dot(source,direction)+0.45)*2))
    guard blend > 0 else { return rotation }
    let neutral = simd_quatf(from:source,to:direction)*ribs
    let roll = rotation*neutral.inverse
    // sin(angle) is continuous for either quaternion sign and on seeks.
    let turn = 2*roll.real*simd_dot(roll.imag,direction)
    let correction = -1.7*turn*simd_length_squared(roll.imag)*weight*blend*blend*(3-2*blend)
    return simd_quatf(angle:correction,axis:direction)*rotation
  }

  /// Bound the loss of width where adjacent rotations blend on the shirt.
  /// Squared quaternion dot is sign independent, including replay seeks.
  static func waistWidth(hips: simd_quatf, ribs: simd_quatf) -> Float {
    let dot = simd_dot(hips.vector,ribs.vector)
    return 1+0.055*max(0,1-dot*dot)
  }
}

/// Fit the recorded motion to Raúl's shorter leg chains. All displacements
/// are in court metres. The foot and racket targets stay in court space.
enum RaulLeg {
  /// Both segments face the same hinge plane. The native ankles are
  /// offset laterally, so a rest-pose shin is an unreliable roll guide.
  static func frames(upper: CourtPoint3D, lower: CourtPoint3D, restUpper: CourtPoint3D,
                     restLower: CourtPoint3D) -> (thigh: simd_quatf, shin: simd_quatf)? {
    let normal = simd_cross(upper,lower)
    guard simd_length_squared(normal) > 0.000001 else { return nil }
    let axis = simd_normalize(normal)
    func rotation(_ bone: CourtPoint3D,_ rest: CourtPoint3D) -> simd_quatf {
      let up = -simd_normalize(bone)
      let bindUp = -simd_normalize(rest)
      let bindX = simd_normalize(simd_cross(bindUp,[0,0,-1]))
      let bind = simd_float3x3(columns:(bindX,bindUp,simd_cross(bindX,bindUp)))
      let posed = simd_float3x3(columns:(axis,up,simd_cross(axis,up)))
      return simd_quatf(posed*bind.transpose)
    }
    return (rotation(upper,restUpper),rotation(lower,restLower))
  }

  /// A reference knee can open away from the toes during a deep load.
  /// Only the projection normal to the hip-ankle line affects the hinge.
  static func guide(hip: CourtPoint3D, ankle: CourtPoint3D, recorded: CourtPoint3D,
                    forward: CourtPoint3D, service: Float) -> CourtPoint3D {
    let ray = ankle-hip
    let axis = ray/max(0.0001,simd_length(ray))
    let toe = forward-axis*simd_dot(forward,axis)
    let offset = recorded-hip
    let bend = offset-axis*simd_dot(offset,axis)
    // Trust the recorded plane when the ankle points down along the shin.
    // With a planted shoe the serve needs more support than a lateral cut.
    let weight = (0.28+0.60*service)*min(1,4*simd_length_squared(toe))
    return hip+bend*(1-weight)+toe*(0.32*weight)
  }

  /// Ease out of excessive compression on the supporting leg. Leave the
  /// swing foot, contact reach and the opposite leg's reach limit alone.
  static func supportLift(span: Float, length: Float, clearance: Float) -> Float {
    let compression = max(0,0.835*length-span)
    let grounded = max(0,1-max(0,clearance)/0.095)
    return compression*compression/(compression+0.09)*grounded*grounded
  }

  /// Finish the leg drive while both feet are airborne. Release the rear
  /// ankle as it folds up for the landing. Never pull a planted toe down.
  static func extensionDrop(hip: CourtPoint3D, ankle: CourtPoint3D, length: Float,
                            clearance: Float, drive: Float) -> Float {
    let ray = hip-ankle
    let reach = length*0.985
    let height = sqrt(max(0,reach*reach-ray.x*ray.x-ray.z*ray.z))
    return min(max(0,clearance-0.015),max(0,height-ray.y))*drive
  }
}
