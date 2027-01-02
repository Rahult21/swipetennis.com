import simd

/// Independent spring guides in head-local metres. Only their deflections
/// are recorded in the pose. A replay never needs the previous render frame.
struct CurlDynamics {
  typealias V = SIMD3<Float>

  struct Layout {
    let crown, tail: Int
    var count: Int { crown + tail }
    init(_ model: AthleteModel) {
      crown = model == .mara ? 24 : model == .nico ? 36 : 0
      tail = model == .mara ? 24 : 0
    }
    static func name(_ i: Int) -> String { "tourCurl\(i)" }
  }

  private struct Spring {
    let frequency, damping, response, limit: Float
    let lateral, bob, follow: Float
    var offset = V.zero
    var velocity = V.zero
    init(index: Int, layout: Layout) {
      let phase = Float(index)*2.399963
      let tail = index >= layout.crown
      let high = layout.tail == 0
      follow = tail ? 0.27 : 0.17
      frequency = (tail ? 17 : high ? 25 : 31) + 4.5*sin(phase)
      damping = (tail ? 0.43 : 0.55) + 0.10*cos(phase*1.71)
      response = (tail ? 0.049 : high ? 0.067 : 0.047)*(1+0.32*cos(phase))
      limit = tail ? 0.018 : high ? 0.022 : 0.013
      lateral = 0.34*sin(phase)
      bob = (tail ? 0.43 : 0.68)*cos(phase*1.38)
    }

    mutating func advance(_ drive: SIMD2<Float>, load: Float, neighbour: V, step: Float, steps: Int) {
      let force = V(drive.x + lateral*drive.y, load + bob*drive.x, drive.y - lateral*drive.x)
      let target = force*response*(1-follow) + neighbour*follow
      for _ in 0..<steps {
        let acceleration = (target-offset)*(frequency*frequency) - velocity*(2*damping*frequency)
        velocity += acceleration*step
        offset += velocity*step
        // Stop outward travel at the end of the lock's available slack.
        let length = simd_length(offset)
        if length > limit {
          let n = offset/length
          offset = n*limit
          velocity -= n*max(0,simd_dot(n,velocity))
        }
      }
    }
  }
  private var springs = [Spring]()
  private var previous: SIMD2<Float>?
  private var lastTime: Double?

  mutating func sample(model: AthleteModel, pose: AthletePose, reduced: Bool) -> [V] {
    let layout = Layout(model)
    guard layout.count > 0, !reduced, let time = pose.sampleTime, time.isFinite else {
      if !springs.isEmpty { self = Self() }
      return []
    }
    let elapsed = time-(lastTime ?? time)
    if springs.count != layout.count || elapsed < 0 || elapsed > 0.20 {
      springs = (0..<layout.count).map { Spring(index:$0,layout:layout) }
      previous = nil
    }
    let dt = previous == nil ? 0 : Float(elapsed)
    let sway = pose.hairSway
    if dt > 0 {
      let steps = max(1,Int(ceil(dt*120)))
      let step = dt/Float(steps)
      let impulse = ((previous ?? sway)-sway)*(0.046/max(dt,0.001))
      let gust = pose.hairWind*0.10 + pose.hairTipWind*0.065
      let drive = impulse + pose.hairTipLag*1.35 + sway*0.52 + gust
      let load = -0.32*drive.y + 0.20*impulse.x
      // Share a little momentum with the adjacent curl from the previous
      // sample. Keep the crown and ponytail independent across the tie.
      let previousOffsets = springs.map(\.offset)
      for i in springs.indices {
        let first = i < layout.crown ? 0 : layout.crown
        let end = i < layout.crown ? layout.crown : layout.count
        let neighbour = previousOffsets[i == first ? end-1 : i-1]
        springs[i].advance(drive,load:load,neighbour:neighbour,step:step,steps:steps)
      }
    }
    lastTime = time
    previous = sway
    return springs.map(\.offset)
  }
}

/// Rebuild the shared tour groom once, in bind metres, from the athlete's own
/// cap and tie. Keep the imported skeleton, facial fit and wardrobe slots.
struct TourHair {
  typealias Point = SIMD3<Float>
  typealias UV = SIMD2<Float>
  struct Vertex {
    let point, normal: Point
    let uv: UV
    let bone: String
    let weight: Float
    init(_ p: Point, _ n: Point, _ u: Float, _ v: Float, _ bone: String = "head", _ weight: Float = 0) {
      point = p
      normal = n
      uv = [u,v]
      self.bone = bone
      self.weight = weight
    }
  }

  struct Surface {
    var vertices = [Vertex]()
    var indices = [UInt32]()
    // Contiguous sections include the main lock and every attached fiber.
    var sections = [(range:Range<Int>, guide:Int)]()
    mutating func sheet(columns: Int, rows: Int, vertex: (Int,Int) -> Vertex) {
      let start = UInt32(vertices.count), stride = UInt32(columns+1)
      for r in 0...rows {
        for c in 0...columns {
          vertices.append(vertex(c,r))
          guard r > 0, c > 0 else { continue }
          let i = start + UInt32(r-1)*stride + UInt32(c-1)
          indices += [i,i+1,i+1+stride,i,i+1+stride,i+stride]
        }
      }
    }
  }

  private static let tau = 2*Float.pi
  private let athlete: AthleteModel
  private let flowing: Bool
  private let part, hand, lift, curl: Float
  private var cap: [Point]
  private let cols = 96, rows = 22

  // Read by UV rather than vertex order. RealityKit may reorder or split
  // vertices at import. Reject incomplete charts and keep the authored mesh.
  private static func grid(_ points: [Point], _ uv: [UV], columns: Int, rows: Int) -> [Point]? {
    guard points.count == uv.count, points.count >= columns*(rows+1) else { return nil }
    var grid = [Point](repeating:.init(repeating:.nan),count:columns*(rows+1))
    for (p,t) in zip(points,uv) {
      guard (0...1).contains(t.x), (0...1).contains(t.y) else { return nil }
      let c = Int((t.x*Float(columns)).rounded()) % columns
      let r = Int((t.y*Float(rows)).rounded())
      grid[r*columns+c] = p
    }
    guard grid.allSatisfy({ simd_length_squared($0).isFinite }) else { return nil }
    if grid[0].y < grid[columns*rows].y {
      return (0...rows).reversed().flatMap { grid[($0*columns)..<(($0+1)*columns)] }
    }
    return grid
  }

  init?(_ athlete: AthleteModel, points: [Point], uv: [UV], stock: Bool = true) {
    guard let grid = Self.grid(points,uv,columns:cols,rows:rows) else { return nil }
    self.athlete = athlete
    flowing = stock && (athlete == .mara || athlete == .nico)
    // Part angle, comb direction, lift in mm and degree of curl.
    switch athlete {
    case .woman:        (part,hand,lift,curl) = (0.22,1,3,0.16)
    case .iconPlayer:   (part,hand,lift,curl) = (-0.13,1,4,0.28)
    case .mara:         (part,hand,lift,curl) = (-0.60,-1,5.5,0.79)
    case .zuri:         (part,hand,lift,curl) = (0,1,0,0)
    case .lina:         (part,hand,lift,curl) = (-0.36,-1,3,0.18)
    case .bea:          (part,hand,lift,curl) = (-0.18,-1,3,0.37)
    case .sylvie:       (part,hand,lift,curl) = (0.07,1,3,0.12)
    case .tessa:        (part,hand,lift,curl) = (0.58,1,4,0.52)
    case .etta:         (part,hand,lift,curl) = (-0.22,-1,5,0.94)
    case .faye:         (part,hand,lift,curl) = (-0.58,-1,5,0.76)
    case .man:          (part,hand,lift,curl) = (-0.56,-1,5,0.20)
    case .ilan:         (part,hand,lift,curl) = (0.60,1,7,0.38)
    case .nico:         (part,hand,lift,curl) = (-0.24,-1,7,0.96)
    case .emil:         (part,hand,lift,curl) = (0.54,1,6,0.48)
    case .anton:        (part,hand,lift,curl) = (-0.41,-1,4,0.12)
    case .luca:         (part,hand,lift,curl) = (0.06,1,0,0)
    case .finn:         (part,hand,lift,curl) = (0.47,1,7,0.88)
    case .remy:         (part,hand,lift,curl) = (-0.30,-1,4,0.12)
    case .tomas:        (part,hand,lift,curl) = (0.19,1,6,0.83)
    case .ellis:        (part,hand,lift,curl) = (-0.41,-1,3,0.35)
    case .midnightBlue: (part,hand,lift,curl) = (0.47,1,6,0.44)
    case .sara,.raul: return nil
    }
    cap = grid
    // Several baked cuts converge at different heights at the crown.
    // Close the pole and relax the abrupt ridges without moving the temples.
    var pole = grid.prefix(cols).reduce(.zero,+)/Float(cols)
    pole.y = max(pole.y,1.804)
    for _ in 0..<3 {
      let before = cap
      for i in cap.indices {
        let c = i%cols, row = i/cols
        if row == 0 { cap[i] = pole; continue }
        let left = i-c+(c+cols-1)%cols, right = i-c+(c+1)%cols
        let across = (before[left]+before[right])*0.5
        let along = row == rows ? before[i] : (before[i-cols]+before[i+cols])*0.5
        cap[i] += (across-before[i])*(row == rows ? 0.26 : 0.45) + (along-before[i])*0.32
      }
    }
    for i in cap.indices {
      let t = Float(i/cols)/Float(rows), a = Float(i%cols)*Self.tau/Float(cols)
      let crest = sin(10*a + hand*4*t + curl*sin(16*t)) + 0.6*sin(6*a-7*t)
      let depth = (0.45+0.26*crest)*lift*0.001
      var p = cap[i]
      let n = outward(p)
      // Roll the high outer corners back toward the dome. Only remove
      // excess volume, keeping the underlying skull covered on close cuts.
      if lift > 0 {
        let dz = p.z+0.045
        let crestHeight: Float = athlete.isWoman ? 1.816 : 1.819+0.001*lift
        let roof = crestHeight-4.9*p.x*p.x-3.15*dz*dz
        let high = min(1,max(0,(p.y-1.726)/0.065))
        let excess = min(0.040,max(0,p.y-roof))*high
        p.y -= 0.73*excess
        p.x *= 1-2.7*excess
      }
      // Keep the low side of Remy's tilted part above the skull.
      var clearance: Float = athlete == .luca ? 0.0015 : 0.0007
      if athlete == .remy {
        let side = min(1,max(0,(0.025-p.x)/0.052))
        clearance += 0.009*side*min(1,max(0,(p.y-1.725)/0.065))
      }
      if athlete == .etta || athlete == .faye || athlete == .iconPlayer {
        let high = min(1,max(0,(p.y-1.724)/0.082))
        let corner = min(1,max(0,(abs(p.x)-0.052)/0.039))
        p.x *= 1-0.15*high*corner
      }
      if athlete == .mara {
        // Pull the squared-off corners of the cap into a rounder crown.
        // Preserve the band seat and keep every copy of the pole together.
        let high = min(1,max(0,(p.y-1.724)/0.075))
        let corner = min(1,max(0,(abs(p.x)-0.039)/0.053))
        p.x *= 1-0.065*high*corner
        p.y += high*(0.007-0.010*corner*corner-3.4*p.x*p.x)
      }
      if flowing && athlete == .nico {
        // Build volume into the stationary, opaque scalp itself. The lift
        // vanishes before the band and is independent of simulated sway.
        let level = min(1,max(0,(p.y-1.735)/0.047))
        let front = min(1,max(0,(-p.z+0.026)/0.17))
        let rise = (0.013+0.009*front)*level*level*(3-2*level)
        p += n*rise
      }
      cap[i] = p+n*(depth*sin(.pi*t)+clearance)
    }
  }

  private func outward(_ p: Point) -> Point {
    simd_normalize(Point(1.42*p.x,p.y-1.692,p.z+0.046))
  }

  private func sample(_ angle: Float, _ t: Float) -> Point {
    let x = (angle/Self.tau - floor(angle/Self.tau))*Float(cols)
    let y = min(Float(rows),max(0,t*Float(rows)))
    let c = Int(x)%cols, r = min(rows-1,Int(y)), d = (c+1)%cols
    let l = cap[r*cols+c], h = cap[(r+1)*cols+c]
    let a = l + (cap[r*cols+d]-l)*(x-floor(x))
    let b = h + (cap[(r+1)*cols+d]-h)*(x-floor(x))
    return a + (b-a)*(y-Float(r))
  }

  // Resize the finished cut in bind space so the opaque liner, cards,
  // flyaways and unbanded fringe all follow the same silhouette. Nico's
  // upper band edge averages 1.720 m. Keep the temples and nape fixed.
  func fittedCrest(_ vertex: Vertex) -> Vertex {
    guard flowing, athlete == .nico, vertex.point.y > 1.720 else { return vertex }
    let scale: Float = 0.70
    var p = vertex.point, n = vertex.normal
    p.y = 1.720 + (p.y-1.720)*scale
    n.y /= scale

    // Reduce only the overhang beyond the head's width and depth.
    // Transform normals by the inverse scale on each compressed axis.
    for axis in [0,2] {
      let center: Float = axis == 0 ? 0 : -0.049
      let radius: Float = axis == 0 ? 0.096 : 0.123
      let delta = p[axis]-center
      let excess = abs(delta)-radius
      if excess > 0 {
        p[axis] -= (delta < 0 ? -excess : excess)*(1-scale)
        n[axis] /= scale
      }
    }
    return Vertex(p,simd_normalize(n),vertex.uv.x,vertex.uv.y,vertex.bone,vertex.weight)
  }

  func foundation() -> Surface {
    var body = Surface()
    body.sheet(columns:cols,rows:rows) { c,r in
      var p = cap[r*cols+c%cols]
      if flowing && athlete == .nico {
        // Fill between neighbouring arcs under the high sweep. Unlike
        // the moving outer fibres, this liner also covers the resting pose.
        let level = min(1,max(0,(p.y-1.736)/0.043))
        p += outward(p)*(0.0074*level*level*(3-2*level))
      }
      let u = Float(c)/Float(cols), v = Float(r)/Float(rows)
      let angle = u*Self.tau
      let fold = 0.064*sin(10*angle+hand*4*v+curl*sin(16*v))*sin(.pi*v)
      let normal = simd_normalize(outward(p)+Point(cos(angle),0,sin(angle))*fold)
      return fittedCrest(Vertex(p,normal,u,v))
    }
    return body
  }

  private struct Section {
    var center, normal: Point
    var width, weight: Float
  }

  /// Sweep a curved ribbon and its finer edge hairs on the same frame.
  /// The guide weights are shared at every row, including at the free ends.
  private func wave(_ surface: inout Surface, bone: String, seed: Int, rows: Int,
                    round: Bool = false, fibers: Int, sample: (Float) -> Section) {
    let phase = Float(seed)*2.399963
    var path = (0...rows).map { sample(Float($0)/Float(rows)) }
    // Smooth out grid crossings without relaxing the root or tip.
    for _ in 0..<(round ? 3 : 5) {
      let raw = path
      for i in 1..<rows {
        path[i].center = raw[i].center*0.5 + (raw[i-1].center+raw[i+1].center)*0.25
      }
    }
    var axes = [Point]()
    for i in path.indices {
      let v = path[i]
      let delta = path[min(rows,i+1)].center-path[max(0,i-1)].center
      let tangent = delta/max(0.000001,simd_length(delta))
      let base = round ? (axes.last ?? Point(1,0,0)) : simd_cross(tangent,v.normal)
      var axis = base-tangent*simd_dot(base,tangent)
      if simd_length_squared(axis) < 0.000001 {
        axis = simd_cross(tangent,abs(tangent.x) < 0.8 ? Point(1,0,0) : Point(0,1,0))
      }
      axes.append(axis/max(0.000001,simd_length(axis)))
      if round { path[i].normal = simd_cross(axes[i],tangent) }
    }
    if !round {
      for _ in 0..<2 {
        let raw = axes
        for i in 1..<rows {
          let axis = raw[i-1]+raw[i]*2+raw[i+1]
          axes[i] = axis/max(0.00001,simd_length(axis))
        }
      }
    }
    // Three isolated U ranges in tourHair. The backing, fibre cards and
    // flyaways share a frame so their roots cannot slide during a replay.
    let columns = round ? 5 : 3
    surface.sheet(columns:columns,rows:rows) { c,r in
      let u = Float(c)/Float(columns), t = Float(r)/Float(rows)
      let v = path[r], axis = axes[r]
      let angle = (u-0.5)*(round ? Self.tau : 3.52)
      let side = axis*sin(angle), face = v.normal*cos(angle)
      let relief: Float = round ? 0.64 : 0.29
      let p = v.center+(side+face*relief)*v.width
      let normal = simd_normalize(side*(round ? 0.74 : 0.39)+face+v.normal*(round ? 0 : 0.7))
      return fittedCrest(Vertex(p,normal,0.30*u,1-t,bone,v.weight))
    }
    let cards = athlete == .nico ? 5 : 4
    for i in 0..<(cards+fibers) {
      let fine = i >= cards
      let key = phase+Float(i)*2.399963+0.53*cos(phase*2.1)
      let lane = (Float(i)+0.5)/Float(cards)*2-1
      let side: Float = i.isMultiple(of:2) ? 1 : -1
      let span: Float = fine ? 0.00034+0.00014*cos(key) : 0.30+0.09*sin(key)
      let range: Float = fine ? 0.70 : 0.35
      // Trace every bend of the exposed fibres. The broad backing
      // supplies coverage between them with fewer transverse slices.
      surface.sheet(columns:1,rows:rows) { c,r in
        let t = Float(r)/Float(rows)
        let v = path[r], axis = axes[r]
        let arc = max(0,sin(.pi*t))
        let drift = sin(key+8*t+1.3*sin(phase+4*t))
        let fan = arc*(fine ? 0.0075 : 0.0032)*(0.7+0.55*drift)
        let split: Float = round ? t*t*(fine ? 0.005 : 0.0025) : 0
        let radius = v.width+fan+split
        let direction, across, normal: Point
        if round {
          let angle = key+1.85*t+0.61*drift
          direction = axis*sin(angle)+v.normal*(0.68*cos(angle))
          across = axis*cos(angle)-v.normal*sin(angle)
          normal = simd_normalize(direction)
        } else {
          let x = (fine ? side*0.79 : lane)+0.29*drift
          let z = 0.38*sqrt(max(0,1-x*x))+0.10
          direction = axis*x+v.normal*z
          across = axis+v.normal*(0.23*cos(key+7*t)-0.34*x)
          normal = simd_normalize(v.normal+axis*(0.45*x+0.16*drift))
        }
        let lift: Float = fine ? 0.0057 : 0.0017
        let rise = arc*lift*(1+0.72*sin(13*t+key))
        let width = span*(fine ? 0.05+sqrt(arc) : v.width*(1-0.7*t*t))
        let p = v.center+direction*radius+normal*rise+across*(c == 0 ? -width : width)
        return fittedCrest(Vertex(p,normal,range+0.30*Float(c),1-t,bone,v.weight))
      }
    }
  }

  /// Lay long waves across the UV cap. Each path follows the player's
  /// own dome, flowing towards Mara's tie or over Nico's off-centre part.
  private func waves() -> Surface {
    var locks = Surface()
    let high = athlete == .nico
    let layout = CurlDynamics.Layout(athlete)
    let count = layout.crown*2
    for j in 0..<count {
      let start = locks.vertices.count
      let phase = Float(j)*2.399963
      let lane = (Float(j)+0.5)/Float(count)*2-1
      let bone = lane < 0 ? "groomCrownL" : "groomCrownR"
      wave(&locks,bone:bone,seed:j,rows:high ? 40 : 36,fibers:high ? 3 : 2) { t in
        let arc = max(0,sin(.pi*t))
        let p: Point
        let height, width, weight: Float
        if high {
          // Cross the low waves at the headband with shorter S-shaped locks.
          // Grow the surface curls sideways over the temples and back
          // towards the part, varying the endpoints and roll by section.
          let root = lane*Float.pi
          let front = (1+cos(root))*0.5
          // Interleave four heights around the skull. Neighbouring
          // paths cover one another's ends even at the back of the band.
          let low = j.isMultiple(of:4)
          let band = Float(j%4)
          let direction: Float = sin(root+0.52+0.31*band) > 0 ? 1 : -1
          let wave = (13.6+1.75*cos(phase))*t+1.8*band+1.1*root
          let length = (low ? 0.98 : 1.36)+0.31*sin(phase)
          let roll = (0.050+0.018*cos(phase))*sin(wave+phase)
          let angle = root+direction*(length*(t-0.46)+roll)
          let layer: Float = 0.875-0.214*band
          let slope: Float = low ? 0.095 : 0.32+0.12*sin(phase)
          let y = layer-slope*(t-0.42)+0.074*sin(wave)+0.036*cos(phase)
          let level = (0.49+0.226*(1+cos(angle)))*y
          p = sample(angle+(level < 0 ? .pi : 0),abs(level))
          let crest = 0.013+0.002*front+0.002*sin(phase)+0.003*cos(wave)
          let arch = sqrt(arc)
          height = crest*arch-0.004
          width = (0.011+0.0024*sin(phase))*(0.18+arch)*(1-0.43*t*t)
          weight = (0.26+0.08*sin(phase))*arc*arc
        } else {
          let angle = 1.56*lane
          let bend = (18+1.8*sin(phase))*t+6*lane+0.53*cos(phase)
          let x = sin(angle)*(0.965-0.92*t*t*t)+arc*(0.067*sin(bend)+0.030*sin(5*t))
          let z = -0.96*cos(angle)*(1-t)+0.586*t+0.041*arc*cos(bend)
          p = sample(atan2(x,-z),min(0.984,sqrt(x*x+z*z)))
          height = (0.004+0.002*sin(phase)+0.003*cos(bend))*arc-0.003
          width = (0.0082+0.0028*sin(phase))*(0.35+0.72*arc)
          weight = (0.15+0.03*sin(phase))*arc*arc
        }
        let n = outward(p)
        return Section(center:p+n*height,normal:n,width:width,weight:weight)
      }
      locks.sections.append((start..<locks.vertices.count,j/2))
    }
    if !high {
      // One loose tendril on each side, tucked under the band at its root.
      for sign: Float in [-1,1] {
        let start = locks.vertices.count
        let root = sample(sign*1.19,0.89)
        let bone = sign < 0 ? "groomLockL" : "groomLockR"
        wave(&locks,bone:bone,seed:Int(sign),rows:28,round:true,fibers:2) { t in
          let bend = 12*t+sign*0.5
          let side = sign*(0.087+0.004*sin(bend))
          let p = Point(side,root.y-0.102*t,-0.086+0.009*cos(bend))
          let arc = min(1,t*3)
          return Section(center:root+(p-root)*arc,normal:[sign,0,0],
                         width:0.0032*(1-0.95*t*t),weight:0.26*t*t)
        }
        locks.sections.append((start..<locks.vertices.count,sign < 0 ? 0 : layout.crown-1))
      }
    }
    return locks
  }

  /// A short dense core supports two staggered lengths per moving guide.
  /// Spread the lengths only after the elastic, and thin each curl separately.
  private func loosePony(_ tie: Point) -> Surface {
    let layout = CurlDynamics.Layout(athlete)
    var tail = Surface()
    for j in 0..<layout.tail {
      let start = tail.vertices.count
      for layer in 0..<3 {
        let phase = Float(j)*2.399963+Float(layer)*1.73
        let a = Self.tau*(Float(j)+Float(layer)*0.42)/Float(layout.tail)
        let inner = layer == 0
        let reach: Float = (inner ? 0.86 : layer == 1 ? 0.96 : 0.90)+0.092*sin(phase)
        wave(&tail,bone:"tailTip",seed:j+layer*layout.tail,rows:32,round:true,fibers:inner ? 0 : 3) { v in
          let t = reach*v
          let open = min(1,max(0,(t-0.055)*4))
          let spread: Float = inner ? 0.018 : layer == 1 ? 0.046 : 0.059
          let radius = 0.006+open*(spread*(1-0.34*v*v*v)+0.005*cos(phase))
          let bend = (18+3.2*cos(phase))*v+phase+0.65*sin(7*v+phase)
          // Let the ends curl back under themselves instead of
          // converging into straight points at the bottom of the tail.
          let hook = max(0,(v-0.82)/0.18)
          let turn = 4.8*hook*hook
          let spiral = open*(0.006+0.008*v)
          let x = radius*cos(a)+spiral*sin(bend+turn)-0.023*t*t
          let arch = 0.018*sin(.pi*min(1,t*1.85))*(0.71+0.36*cos(a))
          let tip = hook*hook*(0.011+0.003*cos(phase))
          let y = 0.027*sin(.pi*t)-0.178*pow(t,1.27)+0.007*v*sin(bend+phase)+arch+tip
          let z = 0.061*sin(2.68*t)+0.041*t
          let radial = radius*sin(a)*0.61+spiral*cos(bend+turn)
          let offset = Point(x,y+radial*(1-open),z+radial*open)
          let body: Float = inner ? 0.011 : layer == 1 ? 0.008 : 0.005
          let width = (0.003+body*open)*(1-0.98*pow(v,4))
          let k = min(1,max(0,(v-0.22-0.038*sin(phase))/0.66))
          return Section(center:tie+offset,normal:[0,1,0],width:width,weight:k*k*(3-2*k))
        }
      }
      tail.sections.append((start..<tail.vertices.count,layout.crown+j))
    }
    return tail
  }

  /// Build broad, overlapping locks. Each starts inside the dense layer.
  /// The two edges tuck in and the centre catches a continuous highlight.
  func sweep() -> Surface {
    if flowing { return waves() }
    var locks = Surface()
    guard lift > 0 else { return locks }
    let coiled = curl > 0.80
    let count = athlete == .mara ? 58 : athlete == .nico ? 46 : coiled ? 36 : athlete.isWoman ? 31 : 27
    for j in 0..<count {
      let phase = Float(j)*2.399963
      let a = part+Self.tau*(Float(j)+0.5+0.13*sin(phase))/Float(count)
      let sign: Float = sin(a-part) < 0 ? -1 : 1
      let turn = coiled ? 0.26*sign : athlete.isWoman ? 0.38*sign : -0.79*hand
      let start = 0.95 - 0.035*sin(phase)
      let end = 0.10 + 0.075*cos(phase)
      let bone = cos(a) < -0.57 ? "groomNape" : sin(a) < 0 ? "groomCrownL" : "groomCrownR"
      let rows = athlete == .mara || athlete == .nico ? 28 : 18
      let flexibility: Float = 0.12
      let frequency: Float = athlete == .mara ? 21+2*cos(phase) : coiled ? 16 : 11
      let amplitude: Float = coiled ? 0.16 : 0.09
      locks.sheet(columns:6,rows:rows) { c,r in
        let u = Float(6-c)/6, t = Float(r)/Float(rows)
        let arc = sin(.pi*t), side = 2*u-1
        let loop = phase+t*frequency
        let wave = amplitude*curl*sin(loop)*arc + 0.062*sin(phase+t*5)*arc
        let width: Float = athlete == .mara ? 0.111 : athlete == .nico ? 0.162 : 0.21
        let angle = a+turn*t+wave + side*(width+0.05*sin(phase))*(1-0.68*t*t)
        let depth: Float = 0.039
        let v = min(0.986,start+(end-start)*t+(coiled ? depth*cos(loop)*arc : 0))
        let p = sample(angle,v), n = outward(p)
        let across = Point(cos(angle),0,sin(angle))
        let roll = (1-side*side)*(0.75+0.25*sin(phase+5*t))
        let coil = coiled ? 0.28+0.45*cos(loop) : 0.20*curl*sin(phase+15*t)
        // Vary the height of Mara’s short curls, pinning both ends and
        // the edges of each ribbon to the existing headband clearance.
        let layer: Float = athlete.usesTourPolish ? 0.0018*arc*roll*(1+cos(phase+loop)) : 0
        let relief: Float = athlete == .mara ? 0.0041*arc*roll*(1+sin(loop+phase)) : layer
        let height = lift*0.001*arc*(roll+coil*(1-side*side))-0.001+relief
        let ridge = side*arc*(athlete == .mara ? 0.53 : 0.075+0.14*curl)
        if athlete == .mara {
          let along = simd_cross(n,across)
          let crown = min(1,max(0,(p.y-1.79)/0.028))
          let rise = height*(1-0.48*crown)
          let flow = n+across*ridge+along*(0.35*arc*roll*cos(loop+phase))
          return Vertex(p+n*rise,simd_normalize(flow),u,1-t,bone,flexibility*arc*arc)
        }
        let normal = simd_normalize(n+across*(ridge+(coiled ? 0.13*sin(loop)*arc : 0)))
        return Vertex(p+n*height,normal,u,1-t,bone,flexibility*arc*arc)
      }
    }
    return locks
  }

  /// Round the front into the part, with a swept edge above the brow.
  /// This stays in a separate slot so a band or visor can tuck it away.
  func fringe() -> Surface {
    var fringe = Surface()
    let long = athlete == .ilan || athlete == .emil || athlete == .midnightBlue
    let depth: Float = long ? 0.012 : 0.0045
    let coiled = curl > 0.80
    // Flow away from the off-centre part. Bring adjacent arcs together
    // near the sides and stagger their tips instead of cutting a straight bang.
    for j in 0..<17 {
      let phase = Float(j)*2.399963
      let edge = -1.18 + Float(j)*0.148
      let direction: Float = edge < part ? -1 : 1
      let span = min(1,abs(edge-part))
      let fullness = sin(span*2.8)
      let drop = depth*(0.27+0.62*fullness+0.25*cos(phase))
      let bone = edge < 0 ? "groomLockL" : "groomLockR"
      fringe.sheet(columns:8,rows:21) { c,r in
        let u = Float(c)/8, t = Float(r)/21, side = 2*u-1
        let tip = max(0,(t-0.47)/0.53)
        let arc = sin(.pi*t)
        let wave = curl*0.066*sin(phase+10*t)*arc
        let turn = direction*span*(0.49*(t-1)+0.22*tip*tip)*(coiled ? 0.45 : 1)+wave
        let width = (0.135+0.022*sin(phase))*(1-0.985*tip*tip)
        let angle = edge+turn+width*side
        let v = 0.46+0.54*sin(t*1.55)+(0.016*sin(phase)+0.015*curl*cos(10*t+phase))*tip
        let p = sample(angle,v), n = outward(p)
        let across = Point(cos(angle),0,sin(angle))
        let roll = (1-side*side)*arc
        let height = (long ? Float(0.008) : 0.005)*roll + 0.002*t - 0.001
        let bounce = coiled ? 0.004*arc*cos(phase+12*t) : 0
        let point = p+n*(height+bounce)-Point(0,drop*tip*tip,0)
        let normal = simd_normalize(n+across*(0.10*side)-Point(0,0.08*tip,0))
        return fittedCrest(Vertex(point,normal,u,1-t,bone,0.12*t*t))
      }
    }
    return fringe
  }

  /// Soft lower layers with a common wave carried across neighbouring locks.
  func nape() -> Surface {
    var layers = Surface()
    if flowing && athlete == .nico { return layers }
    let length: Float
    switch athlete {
    case .sylvie: length = 0.103
    case .lina: length = 0.066
    case .emil: length = 0.074
    case .tomas,.finn: length = 0.041
    case .ilan,.midnightBlue: length = 0.033
    default: length = 0.020
    }
    let edge: Float = athlete.isWoman ? 1.58 : length > 0.05 ? 1.54 : 1.85
    let count = 24, columns = 6, rows = 16
    let spacing = (Self.tau-2*edge)/Float(count-1)
    for j in 0..<count {
      let a = edge+(Float(j)+0.14*sin(3.8*Float(j)))*spacing
      let phase = 3*a+0.28*sin(Float(j)*2.4)
      let reach = length*(0.84+0.12*sin(phase)+0.11*cos(Float(j)*2.4))
      let bone = cos(a) < -0.45 ? "groomNape" : sin(a) < 0 ? "groomLockL" : "groomLockR"
      layers.sheet(columns:columns,rows:rows) { c,r in
        let u = Float(c)/Float(columns), t = Float(r)/Float(rows), side = 2*u-1
        let angle = a+side*spacing*1.08*(1-0.94*pow(t,7))
        let p = sample(angle,0.76+0.19*t)
        let out = Point(sin(angle),0,-cos(angle))
        let across = Point(cos(angle),0,sin(angle))
        let wave = (0.002+curl*0.004)*t*sin((4+curl*6)*t+phase)
        let shape = min(1,reach/0.09)
        let fullness = (0.003+0.006*shape+0.003*(1-side*side))*sin(.pi*t)+0.003*t
        let point = p + out*(fullness+0.46*wave-0.0025) + across*wave
        let end = out+across*(0.16*side)+Point(0,0.08-0.29*t,0)
        let normal = simd_normalize(outward(p)*(1-t)+end*t)
        // Turn the ends back toward the nape below the occiput.
        let inward = min(0.024,0.24*reach)*t*t
        let bend = Point(0,-reach*t,-inward)
        return Vertex(point+bend,normal,u,1-t,bone,t*t*(3-2*t))
      }
    }
    // Bridge neighbouring lock centres behind the moving panels. Match
    // their weights all the way down, letting just the last few rows part.
    let guides = layers.vertices
    layers.sheet(columns:count-1,rows:rows-2) { c,r in
      let guide = guides[(c*(rows+1)+r)*(columns+1)+columns/2]
      let p = guide.point-guide.normal*0.0026
      return Vertex(p,guide.normal,Float(c)/Float(count-1),1-Float(r)/Float(rows),guide.bone,guide.weight)
    }
    return layers
  }

  /// Reuse each baked centreline, including the athlete's asymmetry and
  /// elastic placement. The solid tail and free locks share a moving frame
  /// and the same two bones so they cannot peel apart in a replay.
  func pony(points: [Point], uv: [UV]) -> Surface? {
    guard let rings = Self.grid(points,uv,columns:28,rows:19) else { return nil }
    var path = (0..<20).map { r in
      rings[(r*28)..<(r*28+28)].reduce(.zero,+)/28
    }
    for _ in 0..<3 {
      let source = path
      for i in 2..<19 {
        path[i] = source[i]*0.50 + (source[i-1]+source[i+1])*0.25
      }
    }
    var axes = [Point](), depths = [Point]()
    var side = Point(1,0,0)
    for i in path.indices {
      let tangent = simd_normalize(path[min(19,i+1)]-path[max(0,i-1)])
      side = simd_normalize(side-tangent*simd_dot(side,tangent))
      guard simd_length_squared(side).isFinite else { return nil }
      axes.append(side)
      depths.append(simd_cross(tangent,side))
    }
    if flowing { return loosePony(path[0]) }
    var tail = Surface()
    // One continuous underlayer, with overlapping fans that separate only
    // as they lose density near the tips. Keep the first rings under the tie.
    for j in -1..<15 {
      let core = j < 0, columns = core ? 36 : 6
      let phase = Float(j)*2.399963
      let reach: Float = core ? 0.963 : 0.985+0.056*sin(phase)
      tail.sheet(columns:columns,rows:30) { c,r in
        let u = Float(c)/Float(columns), v = Float(r)/30
        let t = v*reach, level = t*19, i = min(18,Int(level))
        let f = level-Float(i)
        let center = path[i]+(path[i+1]-path[i])*f
        let join = 1-min(1,t*14)
        let bridge = Point(0,-0.001,-0.010)*join
        let x = axes[i]+(axes[i+1]-axes[i])*f
        let z = depths[i]+(depths[i+1]-depths[i])*f
        let open = min(1,max(0,(t-0.06)*5))
        let roll = sin(.pi*u)
        let spread = (u-0.5)*0.62*(1-0.98*pow(v,9))
        let wave = 0.26*sin(t*5+hand)+curl*0.11*sin(t*12+phase)*open
        let angle = (core ? Self.tau*u : Self.tau*Float(j)/15+spread)+wave+0.09*sin(phase)*v
        let arch = sin(.pi*min(1,t))
        let volume = (0.011+arch*(0.015+0.008*curl))*(1-0.87*v*v*v*v)
        let relief = core ? 0 : open*(0.006*roll+0.004*curl*sin(phase+9*t))
        let radius = volume + relief*(1-v*v*v) - (core ? 0 : 0.001)
        let radial = x*cos(angle)+z*(0.80*sin(angle))
        let fan = core ? 0 : (0.004+0.003*curl)*v*v*v
        var offset = radial*(radius+fan)+bridge
        if athlete == .mara && !core {
          // Stagger the loose curls while keeping the tie and guides fixed.
          let bend = phase+17*t
          let swing: Float = 0.004
          offset += (x*sin(bend)+z*cos(bend))*(swing*open*v)
        }
        let tilt: Float = core ? 0 : 0.18*(2*u-1)
        let n = simd_normalize(x*(0.80*cos(angle+tilt))+z*sin(angle+tilt))
        // The shortest lock ends at 92.9% of the guide. Complete the
        // handoff before then so every free end follows the tip joint.
        let k = min(1,max(0,(t-0.28)/0.64))
        return Vertex(center+offset,n,u,1-v,"tailTip",k*k*(3-2*k))
      }
    }
    return tail
  }

  /// Both the visor and the sweatband wrap the same 48-section strip.
  /// Compress just the hair under the fabric, leaving room for guide motion.
  struct Band {
    private let radii: [Float]
    private let heights: [Float]
    private static func sector(_ p: Point) -> Float {
      let a = atan2(p.x,-p.z-0.045)/TourHair.tau
      return (a-floor(a))*48
    }

    init?(_ points: [Point]) {
      var radii = [Float](repeating:0,count:48)
      var heights = radii, counts = radii
      // The band is elliptical. Its evenly spaced UV columns aren't
      // evenly spaced in azimuth. Distribute each sample to both neighbours.
      for p in points {
        let f = Self.sector(p)
        let radius = simd_length(UV(p.x,p.z+0.045))
        for c in Int(f)...Int(f)+1 {
          let i = c%48, w = 1-abs(Float(c)-f)
          radii[i] += radius*w
          heights[i] += p.y*w
          counts[i] += w
        }
      }
      guard counts.allSatisfy({ $0 > 0.01 }) else { return nil }
      self.radii = zip(radii,counts).map { $0/$1 }
      self.heights = zip(heights,counts).map { $0/$1 }
    }

    func tuck(_ p: Point) -> Point {
      guard p.y > 1.64, p.y < 1.78 else { return p }
      let f = Self.sector(p), i = Int(f)%48, j = (i+1)%48
      let t = f-floor(f)
      let y = heights[i]+(heights[j]-heights[i])*t
      let blend = min(1,max(0,(0.040-abs(p.y-y))/0.021))
      guard blend > 0 else { return p }
      let rim = radii[i]+(radii[j]-radii[i])*t-0.004
      let radial = Point(p.x,0,p.z+0.045)
      let radius = simd_length(radial)
      guard radius > rim else { return p }
      return p-radial*((1-rim/radius)*blend)
    }
  }
}

/// Raúl uses the UV grid of Head_0 as a scalp. The grid is
/// reconstructed by chart coordinates because RealityKit can reorder vertices.
enum RaulHair {
  // The driver uses recorded pose inputs so slow motion and replay seeks
  // cannot give a different result. Values are displacements in metres.
  static func movement(_ pose: AthletePose) -> SIMD2<Float> {
    let v = pose.hairSway*0.004 + pose.hairWind*0.0008 + pose.hairTipWind*0.0005
    let limited = v*(0.0018/max(0.0018,simd_length(v)))
    return (limited*20000).rounded(.toNearestOrAwayFromZero)/20000
  }

  static let columns = 256, rows = 64
  static let foundationCount = (columns+1)*(rows+1)

  // The cap and the scalp pigment follow the same measured head rows.
  // Lower the centre very slightly, open the temples and stagger the
  // short hairs near the part. Both ends of the chart meet at the nape.
  static let hairline: [Float] = {
    let line: [(Float,Float)] = [(0,79.6),(0.32,80.6),(0.57,81.4),(0.78,79.4),
      (1.05,75),(1.21,69),(1.33,61),(1.38,60),(1.46,66),(1.58,69),
      (1.72,67),(1.91,53),(2.16,44),(2.64,40),(.pi,39)]
    return (0...columns).map { c in
      let a = (Float(c)/Float(columns)-0.5)*2*Float.pi
      let angle = abs(a)
      let i = line.firstIndex { $0.0 >= angle } ?? line.count-1
      let lo = line[max(0,i-1)], hi = line[i]
      let ratio = ease((angle-lo.0)/max(0.001,hi.0-lo.0))
      let wisps = 0.35*sin(5*a)+0.26*sin(17*a)+0.20*sin(41*a)+0.14*sin(87*a)
      let part = 0.86*ease(1-abs(a+0.59)/0.15)
      return lo.1+(hi.1-lo.1)*ratio + wisps + part - 0.8*ease(1-abs(a+0.32)/0.36)
    }
  }()

  // Continue the existing locks behind the ears onto the fitted nape.
  // Keep the seam periodic and the forehead and temple rows unchanged.
  static let portraitLine: [Float] = hairline.enumerated().map { c,row in
    let a = (Float(c)/Float(columns)-0.5)*2*Float.pi
    let back = ease((abs(a)-1.72)/0.87)
    return row-back*(12.8+0.68*cos(6*a)+0.35*sin(15*a))
  }

  // A single texel per cap column. Encode the integer and fraction
  // separately so linear filtering interpolates the row across each quad.
  static var rootPixels: [UInt8] { rootPixels(showcase:false) }

  static func rootPixels(showcase: Bool) -> [UInt8] {
    (showcase ? portraitLine : hairline).flatMap { row -> [UInt8] in
      [UInt8(row),UInt8(((row-floor(row))*255).rounded()),0,255]
    }
  }

  private static func ease(_ x: Float) -> Float {
    let v = max(0,min(1,x))
    return v*v*(3-2*v)
  }

  typealias P = SIMD3<Float>
  static func make(points: [P], uv: [SIMD2<Float>], showcase: Bool = false) -> TourHair.Surface? {
    guard points.count == uv.count else { return nil }
    let columns = 160, rows = 109
    var scalp = [P](repeating:P(repeating:.nan),count:columns*rows)
    for (p,t) in zip(points,uv) {
      let x = t.x*159, y = (0.22257143-min(t.y,1-t.y))*108/0.222
      guard x.isFinite, y.isFinite, x >= -0.35, x <= 159.35, y >= -0.35, y <= 108.35,
            abs(x.rounded()-x) < 0.35, abs(y.rounded()-y) < 0.35 else { return nil }
      scalp[Int(y.rounded())*columns+Int(x.rounded())] = p
    }
    let hairline = showcase ? portraitLine : Self.hairline
    let firstRow = showcase ? 22 : 32
    guard scalp.dropFirst(firstRow*columns).allSatisfy({ $0.y > 1.57 && $0.y < 1.86 }) else { return nil }
    func sample(_ u: Float, _ row: Float) -> P {
      let x = min(159,max(0,u*159)), i = min(158,Int(x)), j = min(107,Int(row))
      let k = j*columns+i
      let a = scalp[k]+(scalp[k+1]-scalp[k])*(x-Float(i))
      let b = scalp[k+columns]+(scalp[k+columns+1]-scalp[k+columns])*(x-Float(i))
      return a+(b-a)*(row-Float(j))
    }
    let across = Self.columns, up = Self.rows
    var points3D = [P](), chart = [SIMD2<Float>]()
    let peak = P(-0.007,1.834,0.021)
    for c in 0...across {
      let u = Float(c)/Float(across)
      let a = (u-0.5)*2*Float.pi
      let angle = abs(a)
      let edge = hairline[c]
      let front = ease((1.59-angle)/1.19)
      let crest = front*(0.64+0.36*cos(3.1*a+0.48))
      let taper = ease((angle-0.53)/0.86)
      for r in 0...up {
        let t = Float(r)/Float(up)
        let row = edge+(108-edge)*t
        let p = sample(u,row)
        let radial = simd_normalize(P(p.x*1.32,p.y-1.729,p.z-0.026))
        // Leave the first few scalp rows visible under the fine hairs.
        // Stagger the start of solid coverage between neighbouring locks.
        let fringe = ease((2.0-angle)/0.52)
        let delay = fringe*(0.92+0.26*sin(39*a)+0.19*sin(71*a))
        let fade = ease((row-edge-delay)/5)
        let top = ease((row-77)/26)
        let sweep = sin(t*Float.pi)
        let comb = sin(a)*0.42*t + front*(0.49*sweep+0.15*t)
        let turn = 0.18*ease((angle-1.65)/1.05)*ease((.pi-angle)/0.50)
        let flow = a - comb - turn*sweep + (0.065*sin(3*a)+0.022*sin(9*a))*sweep
        let wave = sin(21*flow+0.58*sin(7*flow))+0.38*sin(37*flow+0.61)
        // A shallow part leads into a high sweep, with much shorter
        // growth at the temples. Fade all ridges before the crown pole.
        let part = ease(1-abs(flow+0.59)/0.105)*ease((0.64-t)/0.32)
        let crop = taper*(1-ease((row-83)/18))
        let volume = 0.0023 + 0.0085*top + 0.010*crest*sweep
                   - 0.0011*crop - 0.0026*part*sweep
        let locks = wave + 0.38*sin(52*flow+1.8*sin(5*flow)+3*t)
        let relief = (0.00022+0.00082*front)*locks*ease((106-row)/10)
        let depth = (volume+relief+0.0015)*fade-0.0015
        var q = p+radial*depth
        q.y += crest*fade*sweep*0.009
        q.x -= crest*fade*sweep*0.011
        q.z += crest*fade*sin(2*t*Float.pi)*0.004
        // Smooth the dip behind the ears and let the rear fringe turn inward.
        let rear = ease((-p.z+0.021)/0.062)
        let y = (q.y-1.736)/0.105
        let x = q.x/0.094
        let shell = 0.024-0.100*sqrt(max(0.04,1-y*y-x*x))
        let tuck = ease((1.729-q.y)/0.071)
        let rounded = shell+0.008*tuck
        // The nape narrows rapidly. Limit inward travel or the first
        // centimetre of hair disappears inside the head on rear views.
        let rounding = min(0.00065,rounded-q.z)
        q.z += rear*fade*ease((1.835-q.y)/0.042)*rounding*0.91
        q += (peak-q)*ease((row-101)/7)
        points3D.append(q)
        chart.append([min(0.99999,max(0,0.5+flow/(2*Float.pi))),t])
      }
    }
    var result = TourHair.Surface()
    result.sheet(columns:across,rows:up) { c,r in
      let k = c*(up+1)+r
      let left = (c == 0 ? across-1 : c-1)*(up+1)+r
      let right = (c == across ? 1 : c+1)*(up+1)+r
      let along = points3D[right]-points3D[left]
      let rise = points3D[min(k+1,c*(up+1)+up)]-points3D[max(k-1,c*(up+1))]
      let n = simd_cross(along,rise)
      let p = points3D[k]
      let radial = simd_normalize(P(p.x*1.32,p.y-1.729,p.z-0.026))
      let normal = simd_length_squared(n) > 1e-16 ? simd_normalize(n) : radial
      let blend = 0.54*ease((1-chart[k].y)*6)
      return TourHair.Vertex(p,simd_normalize(radial+(normal-radial)*blend),chart[k].x,chart[k].y)
    }
    // Keep the cap opaque. Narrow strips ride on its curved surface,
    // forming a swept crest, finer temple hairs and a broken hairline.
    let base = result.vertices
    func at(_ u: Float, _ v: Float) -> (P,P) {
      let x = (u-floor(u))*Float(across), y = min(0.98,max(0,v))*Float(up)
      let i = min(across-1,Int(x)), j = Int(y), k = j*(across+1)+i
      let a = x-Float(i), b = y-Float(j)
      func mix(_ key: KeyPath<TourHair.Vertex,P>) -> P {
        let next = k+across+1
        let lower = base[k][keyPath:key]*(1-a)+base[k+1][keyPath:key]*a
        let upper = base[next][keyPath:key]*(1-a)+base[next+1][keyPath:key]*a
        return lower+(upper-lower)*b
      }
      return (mix(\.point),simd_normalize(mix(\.normal)))
    }
    // Integer U bands select the shader treatment. V is distance from
    // the root, shared with the cap so wind cannot detach the layers.
    func tuft(_ seed: Int, layer: Int, u: Float, start: Float, length: Float,
              width: Float, height: Float, bend: Float) {
      let steps = layer == 1 ? 13 : 7
      let slices = layer == 1 ? 4 : 1
      let phase = Float(seed)*2.399963
      let front = ease(1-abs(u-0.5)*4.1)
      let side = sin((u-0.5)*2*Float.pi)
      result.sheet(columns:slices,rows:steps) { c,r in
        let t = Float(r)/Float(steps), across = Float(c)*2/Float(slices)-1
        let v = start+length*t
        let arch = sin(Float.pi*t)
        let lift = arch*(0.87+0.13*sin(phase+4*t))
        let part = front*(0.071*sin(.pi*v)+0.018*v)+0.066*side*v
        let center = u+part+bend*t+0.0045*arch*sin(phase+3*t)
        let halfWidth = width*(0.20+0.80*arch)*(1-0.86*t*t)
        let (point,n) = at(center+across*halfWidth,v)
        let ridge = layer == 1 ? 1-across*across : 1
        let depth = height*lift*ridge - 0.00028*(1-lift)
        let tangent = P(cos((center-0.5)*2*Float.pi),0,-sin((center-0.5)*2*Float.pi))
        let normal = simd_normalize(n+tangent*(layer == 1 ? 0.21*across : 0))
        // Give each lock a distinct core and two softer margins. Keep
        // the entire triangle in one material band, including the tips.
        let shade = 0.5+0.26*sin(phase)+0.09*across+0.095*ridge*lift
        return TourHair.Vertex(point+n*depth,normal,Float(layer)+shade,v)
      }
    }
    for i in 0..<56 {
      let f = Float(i), u = (f+0.5+0.29*sin(f*3.7))/56
      let top = ease(1-abs(u-0.5)*4)
      tuft(i,layer:1,u:u,start:0.064+0.031*sin(f*2.4),length:0.52+0.22*top+0.085*sin(f),
           width:0.009+0.006*top,height:0.0012+top*(0.0041+0.0013*cos(f*1.32)),bend:0.013*cos(f))
    }
    for i in 0..<310 {
      let f = Float(i), u = (f+0.5+0.35*sin(17*f))/310
      let top = ease(1-abs(u-0.5)*4)
      let loose = i.isMultiple(of:7)
      tuft(i,layer:loose ? 3 : 2,u:u,start:loose ? 0.22+0.12*cos(f) : 0.024+0.019*sin(5*f),
           length:loose ? 0.31+0.13*top : 0.19+0.09*sin(f)+0.18*top,
           width:loose ? 0.00045 : 0.00068,
           height:loose ? 0.0016+0.0042*top : 0.00105+0.0016*top,bend:0.011*sin(f*2.17))
    }
    // Short hairs start directly on the head chart, below the dense
    // cap. Stagger their roots and lengths, then bury the tapered ends
    // under the sweep. These ribbons share the head bone and draw call.
    let count = 384
    for i in 0..<count {
      let phase = Float(i)*2.399963
      // Reuse a sixth of the short ribbons for a feathered rear edge.
      // Keep each strand on one side of the UV seam.
      var angle = ((Float(i)+0.5+0.38*sin(phase*3.7))/Float(count)-0.5)*3.73
      if showcase && i.isMultiple(of:6) {
        let side: Float = i.isMultiple(of:12) ? -1 : 1
        angle = side*(1.89+1.19*(Float(i/12)+0.5+0.23*sin(phase))/32)
      }
      let u = 0.5+angle/(2*Float.pi)
      let front = ease((1.52-abs(angle))/0.76)
      let fine = i.isMultiple(of:5)
      let start = (fine ? -1.12 : 0.33)+0.72*sin(phase*5.3)+0.37*cos(phase)
      let length = 3.65+0.83*sin(phase*1.7)+0.54*front
      let lean = 0.013*front+sin(angle)*0.008+0.007*sin(phase)
      let width: Float = fine ? 0.00016 : 0.00031
      result.sheet(columns:1,rows:6) { c,r in
        let t = Float(r)/6
        let arch = sin(t*Float.pi)
        let drift = lean*t+0.0034*sin(phase+2*t)*arch
        let halfWidth = width*(0.12+0.88*arch)
        let x = u+drift+(c == 0 ? -halfWidth : halfWidth)
        let column = x*Float(across), k = Int(column)
        let edge = hairline[k]+(hairline[k+1]-hairline[k])*(column-Float(k))
        let p = sample(x,edge+start+length*t)
        let n = simd_normalize(P(p.x*1.32,p.y-1.729,p.z-0.026))
        let lift = (0.00083+0.00029*cos(phase))*arch-0.00015
        let shade = (fine ? Float(0.75) : 0.38)+0.17*cos(phase*2.7)
        return TourHair.Vertex(p+n*lift,n,4+shade,0)
      }
    }
    return result
  }
}
