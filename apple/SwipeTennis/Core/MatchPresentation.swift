import Foundation
import simd

/// Fixed physics steps consume elapsed foreground time. A late display callback
/// can spread catch-up work over frames without slowing the remainder of a rally.
struct CourtFrameClock {
  private var advancedTo: TimeInterval?
  mutating func reset() { advancedTo = nil }
  mutating func advance(to now: TimeInterval) -> Double {
    guard let advancedTo, now >= advancedTo else { self.advancedTo = now; return 0 }
    let delta = min(0.25,now-advancedTo)
    self.advancedTo = advancedTo + delta
    return delta
  }
}

enum CoinFace: String, Codable { case heads = "Heads", tails = "Tails" }

enum CourtOfficial {
  case woman, man
}

/// Two independent draws from the persisted match UUID. A new match can
/// change the official and kit. Replays, reconnects and saves keep both.
struct MatchOfficial: Equatable {
  enum Person: CaseIterable { case man, woman, womanWithBraid }
  enum Uniform: CaseIterable { case suit, blueShirt }
  let person: Person
  let uniform: Uniform
  func welcome(_ recording: String) -> String { voice == .woman ? "umpire-good-luck-both" : recording }
  var welcomeDuration: Double { voice == .woman ? 28280.0/24000 : MatchVoiceLines.openingDuration }
  var voice: CourtOfficial { person == .man ? .man : .woman }

  // Every tour model is selectable. Keep the draw stable, but never seat
  // either competitor in the chair. The three pools also work in mirrors.
  func portrait(excluding near: AthleteModel, _ far: AthleteModel) -> AthleteModel {
    let pool: (AthleteModel,AthleteModel,AthleteModel)
    switch person {
    case .man: pool = (.ilan,.emil,.tomas)
    case .woman: pool = (.etta,.faye,.sylvie)
    case .womanWithBraid: pool = (.zuri,.mara,.tessa)
    }
    if pool.0 != near && pool.0 != far { return pool.0 }
    return pool.1 != near && pool.1 != far ? pool.1 : pool.2
  }

  init(session: UUID) {
    let bytes = session.uuid
    person = Person.allCases[Int(bytes.0) % Person.allCases.count]
    uniform = Uniform.allCases[Int(bytes.1) % Uniform.allCases.count]
  }
}

/// Tour meshes share a 1.80 m neutral bind. Keep the neck inside the
/// collar and expand the groom away from the roots, including loose locks.
enum OfficialFit {
  static func aboveCollar(_ p: CourtPoint3D, neck: CourtPoint3D) -> Bool {
    abs(p.x) < 0.132 && p.y > neck.y-0.025
  }

  static func neckline(_ p: CourtPoint3D, neck: CourtPoint3D) -> CourtPoint3D {
    // The tour shirt normally hides the flare into the trapezius. Turn
    // those last two courses under the smaller dress collar. Keep the jaw.
    let d = p-neck
    guard d.y < 0.030, d.z > -0.108 else { return p }
    let tuck = Float(StrokeAnimation.ease(Double((0.030-d.y)/0.034)))
    let extent = simd_length(SIMD2(d.x,d.z))
    let inset = min(1,0.052/max(0.001,extent))
    let scale = 1+(inset-1)*tuck
    return neck+[d.x*scale,d.y-0.027*tuck,d.z*scale]
  }

  static func groom(_ p: CourtPoint3D, head: CourtPoint3D, woman: Bool) -> CourtPoint3D {
    let offset = p-head
    // Leave the forehead and temples attached. Add volume at the crown
    // and behind the ears, carrying ties and strands with the foundation.
    let back = Float(StrokeAnimation.ease(Double((offset.z-0.015)/0.085)))
    let height = Float(StrokeAnimation.ease(Double((offset.y-0.065)/0.112)))
    let root = Float(StrokeAnimation.ease(Double((offset.y+0.10)/0.16)))
    // Taper the outer corners and follow the part instead of lifting
    // the whole cap as a flat shelf.
    let crest = min(1,abs(offset.x+(woman ? -0.013 : 0.019))/0.105)
    let volume = max(height*(1-0.50*crest),back*root)
    let fullness: Float = woman ? 0.145 : 0.125
    // The front of the face is -Z. Sweep low tips above the brows on
    // all nine portraits, blending out before the temples and side locks.
    let front = Float(StrokeAnimation.ease(Double((-offset.z-0.065)/0.015)))
    let center = Float(StrokeAnimation.ease(Double((0.072-abs(offset.x))/0.026)))
    let lift = max(0,0.070-offset.y)*front*center
    return p+CourtPoint3D(offset.x*fullness*volume,
      lift+height*((woman ? 0.023 : 0.027)-0.017*crest*crest)+back*root*0.005,
      offset.z*0.095*volume)
  }
}


extension OfficialFit {
  typealias V = CourtPoint3D
  // Both poses share the same garment lengths. A grip is measured to
  // the contact pad, not to the cuff or to the tips of the fingers.
  struct Arm: Equatable {
    var shoulder, elbow, palm: V
    var thumb: V
    var curl: Float
    var snap: Float = 0
    var forward: V { simd_normalize(palm-elbow) }
    var wrist: V { palm-forward*0.086 }
    var frames: [simd_quatf] {
      let upper = simd_normalize(elbow-shoulder)
      let start = simd_quatf(from:V(0,-1,0),to:upper)
      let end = simd_quatf(from:upper,to:forward)*start
      return [start,simd_slerp(start,end,0.24),simd_slerp(start,end,0.5),
              simd_slerp(start,end,0.76),end]
    }
  }


  static func basis(_ forward: V, _ thumb: V) -> simd_quatf {
    let y = simd_normalize(forward)
    let z = simd_normalize(simd_cross(thumb,y))
    return simd_quatf(simd_float3x3(columns:(simd_cross(y,z),y,z)))
  }

  struct Cloth {
    struct Vertex {
      let bone: Int
      let offset, normal: V
    }
    var vertices = [Vertex]()
    var triangles = [UInt32]()
  }

  // Ring offsets use the local axes of the humerus, three elbow guides
  // and the radius. Carry the seam through the bend without twisting it.
  static func sleeve(woman: Bool, cuff: Bool) -> Cloth {
    let rows: [(bone:Int,along:Float,radius:Float)] = cuff
      ? [(4,0.188,0.039),(4,0.193,0.041),(4,0.211,0.040),(4,0.214,0.039),(4,0.214,0.028)]
      : [(0,-0.060,0.004),(0,-0.055,0.035),(0,-0.042,0.056),(0,-0.020,0.070),
         (0,0.012,0.077),(0,0.055,0.075),(0,0.100,0.069),(0,0.160,0.063),
         (0,0.184,0.058),(0,0.199,0.061),(0,0.212,0.056),
         (1,-0.039,0.055),(2,0,0.054),(3,0.039,0.053),(4,0.072,0.052),
         (4,0.083,0.055),(4,0.102,0.052),(4,0.147,0.046),(4,0.174,0.043),
         (4,0.188,0.045),(4,0.194,0.044),(4,0.195,0.038)]
    var result = Cloth()
    let count = 20
    for (j,row) in rows.enumerated() {
      let lo = rows[max(j-1,0)], hi = rows[min(j+1,rows.count-1)]
      let slope = hi.bone == lo.bone ? (hi.radius-lo.radius)/max(0.001,hi.along-lo.along) : 0
      for k in 0..<count {
        let t = Float(k)*2 * .pi/Float(count)
        let radial = V(cos(t),0,sin(t))
        let r = row.radius*(woman ? 0.916 : 1)
        result.vertices.append(.init(bone:row.bone,offset:radial*r-[0,row.along,0],
                                      normal:simd_normalize(radial+[0,slope,0])))
        guard j > 0 else { continue }
        let a = UInt32(j*count+k), b = UInt32(j*count+(k+1)%count), n = UInt32(count)
        result.triangles += [a-n,b-n,a,b-n,b,a]
      }
    }
    return result
  }

  static func tossArm(right: Bool, woman: Bool, rotation: simd_quatf, snap: Float) -> Arm {
    let side: Float = right ? 1 : -1
    let shoulder = V(side*(woman ? 0.159 : 0.172),woman ? 1.263 : 1.288,-0.07)
    let upper = simd_normalize(V(side*0.067,-0.235,right ? -0.15 : -0.07))
    let elbow = shoulder+upper*0.285
    let lower = simd_normalize(right ? V(-0.11,0.045,-0.215) : V(-0.025,-0.24,-0.12))
    let palm = elbow+rotation.act(lower*0.31)
    // Rotate the thumb with the forearm so the coin rests on the open palm.
    let thumb = right ? simd_normalize(simd_cross(lower,V(0,1,0))) : V(0,0,-1)
    return Arm(shoulder:shoulder,elbow:elbow,palm:palm,thumb:rotation.act(thumb),
               curl:right ? 0.055 : 0.29,snap:right ? snap : 0)
  }

  static func supportedArm(lean: simd_quatf, woman: Bool, reach: Float) -> Arm {
    let shoulder = V(0,0.07,0)+lean.act([woman ? -0.159 : -0.172,0.408,-0.04])
    let home = V(-0.132,0.185,-0.305)
    // Slide just a little as the other shoulder comes forward. The hand
    // bears weight on the outer thigh rather than swinging with the chest.
    let far = max(0,-lean.imag.y*5.8)
    let palm = home+V(-0.018+0.053*far,0.002,-0.024)*reach
    let pole = V(-0.60,-0.35,0.85)+V(-0.42,-0.20,-0.55)*far
    let elbow = LimbGeometry(upper:0.285,lower:0.31).hinge(from:shoulder,to:palm,
      guide:shoulder+pole,fallback:pole)
    return Arm(shoulder:shoulder,elbow:elbow,palm:palm,thumb:[0.92,0.28,0],curl:0.20)
  }

  // The chair and shoe maker use the same top plane. Leave room ahead
  // of the seat for the back of the calf and stagger the feet slightly.
  static let footrest: Float = -0.4875
  struct Leg {
    let hip, knee, ankle: V
    let yaw: Float
    func trousers(woman: Bool) -> [(center:V,radius:Float)] {
      let upper = knee-hip, lower = ankle-knee
      let cut: Float = woman ? 0.945 : 1
      // Round the bend with a curved patella section. Crease the cloth
      // just above the knee, then widen over the calf and break at the shoe.
      let rows: [(V,Float)] = [
        (hip,0.091),(hip+upper*0.18,0.094),(hip+upper*0.43,0.088),
        (hip+upper*0.65,0.076),(hip+upper*0.71,0.078),(hip+upper*0.78,0.071),
        (knee-upper*0.125,0.070),(knee-upper*0.040+lower*0.040,0.072),
        (knee+lower*0.13,0.066),(knee+lower*0.20,0.064),(knee+lower*0.34,0.069),
        (knee+lower*0.53,0.066),(knee+lower*0.78,0.055),(knee+lower*0.86,0.053),
        (knee+lower*0.91,0.058),(knee+lower*0.95,0.054),(ankle-[0,0.022,0],0.057)]
      return rows.map { ($0.0,$0.1*cut) }
    }
    var sole: V { ankle-[0,0.084,0] }
  }
  static func leg(right: Bool, seated: Bool, woman: Bool) -> Leg {
    let sign: Float = right ? 1 : -1
    let hips: Float = seated ? 0.07 : woman ? 0.855 : 0.88
    let hip = V(sign*(woman ? 0.093 : 0.099),hips,0)
    let knee = seated ? V(sign*(woman ? 0.119 : 0.14),0.076,-0.426+sign*0.006)
                      : V(sign*0.133,(hips+0.084)*0.5,-0.043)
    let ankle = seated ? V(sign*0.14,footrest+0.084,-0.411+sign*0.024)
                       : V(sign*0.161,0.084,sign*0.026)
    return Leg(hip:hip,knee:knee,ankle:ankle,yaw:-sign*(seated ? 0.09 : 0.135))
  }
}

extension PracticeEngine {
  var matchOfficial: MatchOfficial { MatchOfficial(session:coach.sessionID) }
}

enum RefereeCall: String {
  case tossQuestion = "toss-question", heads = "toss-heads", tails = "toss-tails", out = "out-call"
  case networkRestart = "umpire-network-restart"
  case doubleFault = "umpire-double-fault"
  case loveAll = "umpire-love-all", oneLove = "umpire-one-love", love = "umpire-love", all = "umpire-all"

  func recording(for official: CourtOfficial) -> String {
    switch self {
    case .tossQuestion,.heads,.tails:
      return official == .woman ? rawValue : rawValue + "-male"
    default:
      return rawValue
    }
  }

  static func lineCall(from phase: PracticePhase, to game: PracticeEngine) -> Self? {
    guard phase.isPlaying, !game.phase.isPlaying, game.demo == nil,
          let impact = game.pointResolution?.impact else { return nil }
    if game.flight?.serve == true, game.flight?.serveNumber == 2 { return .doubleFault }
    return impact.isNet ? nil : .out
  }

}

struct TossAnnouncer {
  private var last: RefereeCall?
  private var greeted = false

  mutating func finish(_ toss: MatchCoinToss?) -> Bool {
    guard toss?.server != nil, !greeted else { return false }
    greeted = true
    return toss?.skipped != true
  }

  mutating func call(for toss: MatchCoinToss, revealing face: CoinFace?) -> RefereeCall? {
    guard toss.result == face else { return nil }
    let cue: RefereeCall
    switch face {
    case nil: cue = .tossQuestion
    case .heads: cue = .heads
    case .tails: cue = .tails
    }
    guard cue != last else { return nil }
    last = cue
    return cue
  }
}

struct HandshakeLine {
  let words: String
  let name: String
  let maleFrames: Int
  let femaleFrames: Int

  func recording(for player: AthleteModel) -> String { name + (player.isWoman ? "-female" : "-male") }

  func duration(for player: AthleteModel?) -> Double {
    let frames = player.map { $0.isWoman ? femaleFrames : maleFrames } ?? max(maleFrames,femaleFrames)
    return Double(frames)/24_000
  }
}

struct HandshakeDialogue {
  let winner: HandshakeLine
  let reply: HandshakeLine

  // Keep captions and voices on the same recorded takes. Avoid openers
  // that congratulate the opponent or ask for a rematch after a win.
  static let openings = MatchVoiceLines.winner.filter {
    ["handshake-winner-2","handshake-winner-4","handshake-winner-6",
     "handshake-winner-8","handshake-winner-10"].contains($0.name)
  }
  static let concessions = MatchVoiceLines.reply.filter {
    ["handshake-reply-2","handshake-reply-7"].contains($0.name)
  }
  static let firstExchange = Self(winner:openings[0],reply:concessions[1])

  func line(for role: MatchHandshake.Greeting) -> HandshakeLine { role == .thanks ? winner : reply }
}

struct MatchVoiceRotation {
  private var openings = Set<UUID>()
  private var dialogues: [UUID: HandshakeDialogue] = [:]
  private var previousOpening: Int?
  private var previousWinner: Int?
  private var previousReply: Int?

  mutating func opening(for match: UUID) -> String? {
    guard openings.insert(match).inserted else { return nil }
    let index = Self.pick(MatchVoiceLines.openingCount, excluding:previousOpening)
    previousOpening = index
    return "match-open-\(index+1)"
  }

  mutating func handshake(for match: UUID, automatic: Bool) -> (dialogue: HandshakeDialogue?, speaks: Bool) {
    if let dialogue = dialogues[match] { return (dialogue,false) }
    guard automatic else { return (nil,false) }
    let dialogue: HandshakeDialogue
    if previousWinner == nil {
      dialogue = .firstExchange
    } else {
      let winner = Self.pick(HandshakeDialogue.openings.count, excluding:previousWinner)
      let reply = Self.pick(HandshakeDialogue.concessions.count, excluding:previousReply)
      dialogue = HandshakeDialogue(winner:HandshakeDialogue.openings[winner],reply:HandshakeDialogue.concessions[reply])
    }
    previousWinner = HandshakeDialogue.openings.firstIndex { $0.name == dialogue.winner.name }
    previousReply = HandshakeDialogue.concessions.firstIndex { $0.name == dialogue.reply.name }
    dialogues[match] = dialogue
    return (dialogue,true)
  }

  private static func pick(_ count: Int, excluding previous: Int?) -> Int {
    (0..<count).filter { $0 != previous }.randomElement()!
  }
}

extension TennisVenue {
  /// Horizontal breeze in court coordinates, shared by clothing and arena flags.
  func wind(at seconds: Double, position: Vec) -> (bearing: Float, strength: Float) {
    let t = Float(seconds), x = Float(position.x), z = Float(position.y)
    let bearing: Float
    switch self {
    case .harbor: bearing = 0.42
    case .lawn: bearing = 2.12
    case .mesa: bearing = -0.68
    case .night: bearing = 2.72
    }
    let phase = t*0.84 - x*0.12 - z*0.075
    // A gust crosses the court, swells, then dies. Local eddies vary
    // with position so two players feel the same front at different times.
    let pulse = max(0,sin(phase*0.50+0.7)+0.23*sin(phase*0.31))
    let gust = min(1, pulse*pulse) * (0.82 + 0.16*sin(phase*1.7))
    let ripple = 0.12*sin(t*4.7 + x*0.96 + z*0.42)
    let angle = bearing + 0.38*sin(phase*0.57)
    let breeze = 0.27 + 0.045*sin(phase*1.21)
    return (angle,(breeze + 0.70*gust)*(1+ripple))
  }

  func breeze(at seconds: Double, position: Vec) -> SIMD2<Float> {
    let wind = wind(at:seconds,position:position)
    return SIMD2<Float>(cos(wind.bearing),sin(wind.bearing))*wind.strength
  }
}

extension AthletePose {
  mutating func applyBreeze(at seconds: Double, position: Vec, side: Int, venue: TennisVenue, reduceMotion: Bool) {
    sampleTime = seconds
    guard !reduceMotion else {
      hemDrift = .zero; hairWind = .zero; hairTipWind = .zero; hemRipple = .zero
      return
    }
    hemDrift = venue.breeze(at:seconds,position:position)*0.035
    hairWind = venue.breeze(at:seconds-0.17,position:position)
    hairTipWind = venue.breeze(at:seconds-0.36,position:position)
    let strength = simd_length(hemDrift)
    // Carry the ripple with the recorded pose so pause, scrubbing and slow
    // motion sample the same loose edge on both sides of the body.
    let t = Float(seconds)*6.4-Float(position.x)*0.35-Float(position.y)*0.19
    hemRipple = SIMD2<Float>(sin(t)+0.28*sin(t*1.67),sin(t-1.4)+0.28*sin(t*1.67-1.0))*strength
  }
}

struct MatchCoinToss: Codable, Equatable {
  static let officialScale: Float = 1.12
  static let releaseTime = 0.67
  static let catchTime = 1.59
  static let revealTime = 2.16
  static let revealDuration = 3.60

  static func flightProgress(at elapsed: Double) -> Float {
    Float(clamp((elapsed-releaseTime)/(catchTime-releaseTime),0,1))
  }

  static func coinPosition(from release: CourtPoint3D, to catchPoint: CourtPoint3D, progress: Float) -> CourtPoint3D {
    let duration = Float(catchTime-releaseTime)
    let height = 0.5*9.81*duration*duration*progress*(1-progress)
    return release + (catchPoint-release)*progress + [0,height,0]
  }

  static func coinRotation(face: CoinFace, progress: Float) -> simd_quatf {
    let turns: Float = face == .heads ? 6 : 6.5
    return simd_quatf(angle:2 * .pi * turns * progress,axis:[1,0,0])
  }
  // Allow the recorded toss result and longest welcome before presenting the first serve.
  static let welcomeDuration = Duration.seconds(MatchVoiceLines.openingDuration + 0.65)

  var call: CoinFace?
  var result: CoinFace?
  var server: Int?
  var guestDefers: Bool?
  var skipped: Bool?
  var winner: Int? {
    guard let call, let result else { return nil }
    return call == result ? 0 : 1
  }
}

extension PracticeEngine {
  var openingToss: MatchCoinToss? { phase == .ready ? matchToss : nil }

  mutating func beginCoinToss(guestDefers: Bool = false) {
    guard phase == .ready, demo == nil, matchToss == nil else { return }
    matchToss = MatchCoinToss(guestDefers:guestDefers ? true : nil)
    for side in players.indices {
      let place = Vec(x: 4.0, y: Self.net + (side == 0 ? 1.03 : -1.03))
      players[side].pos = place
      players[side].destination = place
      players[side].velocity = .zero
    }
  }

  mutating func callCoin(_ face: CoinFace, side: Int, flip: () -> Bool = { Bool.random() }) {
    guard side == 0, let toss = openingToss, toss.call == nil, toss.server == nil else { return }
    matchToss?.call = face
    matchToss?.result = flip() ? .heads : .tails
  }

  var openingChooser: Int? {
    guard let winner = openingToss?.winner else { return nil }
    // The solo opponent and Cup guests on versions without a toss screen
    // defer their choice. Two current players can each win the decision.
    return settings.local && openingToss?.guestDefers != true ? winner : 0
  }

  // The authority draws once. A repeated skip or a late request during
  // the welcome can shorten the presentation but cannot reroll the server.
  mutating func skipOpeningToss(draw: () -> Bool = { Bool.random() }) {
    guard let toss = openingToss, toss.skipped != true else { return }
    if toss.server == nil {
      let server = draw() ? 0 : 1
      matchToss?.server = server
      scoring.chooseOpeningServer(server)
    }
    matchToss?.skipped = true
  }

  mutating func chooseOpeningServe(_ serve: Bool, side: Int) {
    guard openingChooser == side, openingToss?.server == nil else { return }
    let server = serve ? side : 1 - side
    matchToss?.server = server
    scoring.chooseOpeningServer(server)
  }
}

enum TennisVenue: String, Codable, CaseIterable {
  case harbor = "Harbor Glass", mesa = "Copper Terraces", lawn = "Linden Gardens", night = "Midnight Pier"
  var surface: CourtSurface {
    switch self { case .harbor, .night: return .hard; case .mesa: return .clay; case .lawn: return .grass }
  }
  static func standard(_ surface: CourtSurface) -> Self {
    switch surface { case .grass: return .lawn; case .clay: return .mesa; case .hard: return .harbor }
  }
}

enum TourBackground: String, CaseIterable {
  case indigenousAmerican = "American Indian / Alaska Native"
  case asian = "Asian"
  case black = "Black / African American"
  case latino = "Hispanic or Latino"
  case mena = "Middle Eastern or North African (MENA)"
  case pacificIslander = "Native Hawaiian / Pacific Islander"
  case white = "White"
}

enum AthleteModel: String, CaseIterable, Codable {
  case woman = "Woman", mara = "Mara", iconPlayer = "Icon player", etta = "Etta", zuri = "Zuri"
  case lina = "Lina", bea = "Bea", sylvie = "Sylvie", tessa = "Tessa", faye = "Faye", sara = "Sara"
  case man = "Man", ilan = "Ilan", nico = "Nico", emil = "Emil", anton = "Anton"
  case luca = "Luca", finn = "Finn", remy = "Remy", tomas = "Tomas", ellis = "Ellis"

  case midnightBlue = "MidnightBlue", raul = "Raul"

  var hasClosedSmile: Bool {
    switch self {
    case .faye, .zuri, .tessa, .iconPlayer, .mara, .woman: true
    default: !isWoman
    }
  }

  var displayName: String {
    switch self {
    case .midnightBlue: "Paes"
    case .woman: "Asha"
    case .iconPlayer: "Ria"
    case .man: "Theo"
    default: rawValue
    }
  }
  // Fictional player biographies. Background and complexion are independent.
  var background: TourBackground {
    switch self {
    case .etta, .luca: return .indigenousAmerican
    case .woman, .remy: return .asian
    case .mara, .zuri, .ellis, .midnightBlue: return .black
    case .iconPlayer, .faye, .nico, .raul: return .latino
    case .lina, .ilan, .sara: return .mena
    case .tessa, .tomas: return .pacificIslander
    case .bea, .sylvie, .man, .emil, .anton, .finn: return .white
    }
  }
  var specialty: String { playStyle.title }
  var playStyle: AthleteSpecialty {
    switch self {
    case .bea, .tomas: .counterpuncher
    case .lina, .nico: .allCourt
    case .tessa, .finn: .aggressiveBaseliner
    case .etta, .man: .serveAndVolley
    case .faye, .emil: .bigServer
    case .woman, .remy: .pusher
    case .sylvie, .ellis: .junkballer
    case .sara, .iconPlayer, .ilan, .midnightBlue, .raul: .shotmaker
    case .zuri, .luca: .grinder
    case .mara, .anton: .chipAndCharger
    }
  }
  /// Each group shares a hair rig and a wire-compatible avatar on older Cup builds.
  var template: Self {
    switch self {
    case .woman, .zuri, .sylvie, .sara: .woman
    case .mara, .lina, .tessa: .mara
    case .iconPlayer, .etta, .bea, .faye: .iconPlayer
    case .man, .anton, .luca, .ellis: .man
    case .ilan, .emil, .remy, .midnightBlue, .raul: .ilan
    case .nico, .finn, .tomas: .nico
    }
  }
  // These are fictional tour biographies. Keep age out of matchmaking,
  // player accounts, and the serialized model identifier.
  var age: Int {
    switch self {
    case .bea, .finn: 18
    case .tessa: 19
    case .remy: 20
    case .iconPlayer: 21
    case .nico: 22
    case .faye: 23
    case .sara: 24
    case .woman, .emil: 25
    case .zuri, .man: 26
    case .mara: 27
    case .ellis: 28
    case .lina: 29
    case .ilan: 30
    case .etta: 31
    case .raul: 32
    case .anton: 33
    case .sylvie: 34
    case .tomas: 35
    case .luca, .midnightBlue: 36
    }
  }
  var ageFraction: Float { Float(age-18)/18 }

  // Small changes to the cross section of the skinned limbs. The imported
  // build still dominates. Never scale the long axis or the contact anchors.
  var muscleProfile: Float {
    let development = Float(StrokeAnimation.ease(Double(age-18)/9))
    return -0.036 + 0.050*development
  }

  var heightCM: Int {
    switch self {
    case .woman, .sara: 169
    case .mara: 176
    case .iconPlayer: 175
    case .etta: 171
    case .zuri: 183
    case .lina: 177
    case .bea: 165
    case .sylvie: 168
    case .tessa: 173
    case .faye: 174
    case .man: 196
    case .ilan, .midnightBlue, .raul: 188
    case .nico: 187
    case .emil: 185
    case .anton: 195
    case .luca: 189
    case .finn: 191
    case .remy: 177
    case .tomas: 193
    case .ellis: 183
    }
  }
  var leftHanded: Bool { [.mara,.nico,.tessa,.finn,.remy,.ellis].contains(self) }
  // Only restrict new local choices. Draws, remote players, saved matches and
  // replays still use the full, stable set of model identifiers.
  static func selectionOrder(women: Bool) -> [Self] {
    women ? [.sara,.mara,.tessa,.bea] : [.raul,.nico,.remy,.luca]
  }

  var isSelectable: Bool { Self.selectionOrder(women:isWoman).contains(self) }

  var playableSelection: Self {
    isSelectable ? self : (isWoman ? .sara : .raul)
  }

  static let defaultSelection: Self = .raul
  static func playerSelection(_ rawValue: String?) -> Self {
    rawValue.flatMap(Self.init(rawValue:))?.playableSelection ?? defaultSelection
  }
  static var selected: Self {
    playerSelection(UserDefaults.standard.string(forKey:"athleteModel"))
  }

  static func roster(localSide: Int, selected: AthleteModel) -> [AthleteModel] {
    // Preserve the original six opponents. The new singles draws pair each
    // additional style with its counterpart from the other half of the tour.
    let category = allCases.filter { $0.isWoman == selected.isWoman }
    let opponents = allCases.filter { $0.isWoman != selected.isWoman }
    let index = category.firstIndex(of:selected) ?? 0
    let opponentIndex = index < 3 || index >= opponents.count ? 0 : index
    let other = opponents[opponentIndex]
    return localSide == 0 ? [selected,other] : [other,selected]
  }
  // Ready height is a playing habit independent of body shape.
  var readyDrop: Float {
    switch template {
    case .iconPlayer: 0.018
    case .mara: 0.031
    case .nico: 0.023
    case .ilan: 0.010
    case .man: 0.014
    default: 0
    }
  }
  var isWoman: Bool { [.woman,.mara,.iconPlayer].contains(template) }
  var meshName: String { "Court" + (self == .iconPlayer ? "IconPlayer" : rawValue) }
}
enum TennisKit: String, CaseIterable, Codable { case crew = "Crew neck", polo = "Polo", sleeveless = "Sleeveless" }
enum KitColor: String, CaseIterable, Codable { case tide = "Lagoon", navy = "Midnight", ember = "Ember", violet = "Iris", white = "Chalk" }
enum KitProp: String, CaseIterable, Codable { case band = "Headband", visor = "Visor", plain = "None" }

extension PracticeSettings {
  var matchVenue: TennisVenue { venue.flatMap { $0.surface == surface ? $0 : nil } ?? .standard(surface) }
}

extension PointReplay {
  var finishingShot: PointReplay {
    guard let hit = strikes.last else { return self }
    // Keep the wind-up, but stop the clip from including an earlier contact.
    let lead = hit.preparation
    let afterPrevious = strikes.dropLast().last.map { $0.time + Self.tick } ?? 0
    let first = min(frames.count - 1, max(0, Int(ceil(max(afterPrevious, hit.time - lead) / Self.tick))))
    return suffix(from: first)
  }
}

/// Elapsed presentation time is independent of the simulation clock. The
/// contact window runs in half time. Longer flights use the remaining screen
/// time to reach their first bounce without cutting across a racket contact.
struct PointBroadcast {
  let celebration: WinnerCelebration?
  static let gestureDuration = 1.0
  var reactionDuration: Double { celebration == nil ? 0 : Self.gestureDuration }
  static let shotDuration = 2.0
  var duration: Double { reactionDuration + Self.shotDuration }
  let start, contactEnd, end: Double
  init(_ shot: PointReplay, celebration: WinnerCelebration?) {
    self.celebration = celebration
    let contact = shot.strikes.last?.time ?? 0
    start = max(0,contact-0.14)
    // Exclude any appended ceremony. Leave a few frames to read the bounce.
    let lastFrame = Double(max(0,shot.frames.count-1))*PointReplay.tick
    end = min(lastFrame,shot.lastShotBounceTime.map { $0+0.10 } ?? lastFrame)
    contactEnd = min(end,contact+0.10)
  }
  func sourceTime(at elapsed: Double) -> Double {
    let u = clamp((elapsed-reactionDuration)/Self.shotDuration,0,1)
    let length = max(0,end-start)
    // Linear half-speed through the swing. When a long lob needs more time,
    // accelerate smoothly only in its flight; a short net fault slows to fit.
    let base = min(length,Self.shotDuration*PointReplay.speed)
    let extra = length-base
    let onset = min(0.80,(contactEnd-start)/max(base,PointReplay.tick))
    let after = max(0,(u-onset)/(1-onset))
    return start+base*u+extra*after*after*(3-2*after)
  }
}

/// Walk between fixed footprints, including the first push-off and final gathering step.
/// Tuned only for the final ceremony. Keep the rally solver, opening walk
/// and the wire model independent of these presentation choices.
struct CeremonyStyle {
  let model: AthleteModel
  let stride, lane, swing, carry, roll, transfer, turn, warmth, anticipation: Float

  static func profile(_ model: AthleteModel) -> Self? {
    // Stride is a full cycle in metres. Fit it to the athlete, then let
    // the final path choose an integral number of alternating steps.
    let rhythm: Float
    let values: (Float, Float, Float, Float, Float, Float, Float, Float)
    switch model {
    //              lane   arm   racket heel  shift  turn  smile look lead
    case .bea:  rhythm = 0.66; values = (0.070,0.88,0.48,0.51,0.017,0.56,0.75,1.36)
    case .sara: rhythm = 0.70; values = (0.073,0.74,0.42,0.48,0.019,0.69,0.66,1.22)
    case .mara: rhythm = 0.72; values = (0.079,0.78,0.39,0.53,0.022,0.76,0.57,1.06)
    case .tessa: rhythm = 0.74; values = (0.076,0.87,0.44,0.55,0.020,0.68,0.71,1.14)
    case .remy: rhythm = 0.69; values = (0.078,0.76,0.41,0.52,0.018,0.63,0.62,1.32)
    case .luca: rhythm = 0.71; values = (0.088,0.81,0.46,0.56,0.023,0.73,0.53,1.26)
    case .man:  rhythm = 0.72; values = (0.091,0.74,0.43,0.49,0.025,0.83,0.60,1.43)
    case .nico: rhythm = 0.66; values = (0.082,0.92,0.52,0.57,0.023,0.61,0.79,1.29)
    case .raul: rhythm = 0.73; values = (0.087,0.70,0.38,0.50,0.021,0.78,0.56,1.17)
    default: return nil
    }
    let (lane,arm,carry,roll,transfer,turn,smile,look) = values
    return Self(model:model,stride:Float(model.heightCM)*0.01*rhythm,lane:lane,swing:arm,
                carry:carry,roll:roll,transfer:transfer,turn:turn,warmth:smile,anticipation:look)
  }
}

enum CourtWalk {
  static let hipHeight: Float = 0.966
  static let strideLength: Float = 1.31
  static let cruisingSpeed = 1.25
  static let rampTime = 0.44
  static func duration(_ distance: Double, pace: Double = 1) -> Double {
    distance < 0.001 ? 0 : max(2*rampTime, distance / (cruisingSpeed*pace) + rampTime)
  }

  static func travel(at seconds: Double, duration: Double) -> Double {
    guard duration > 0 else { return 1 }
    let t = clamp(seconds,0,duration), ramp = min(rampTime,duration/2)
    if t < ramp { return t*t/(2*ramp*(duration-ramp)) }
    if t > duration-ramp { let left = duration-t; return 1-left*left/(2*ramp*(duration-ramp)) }
    return (t-ramp/2)/(duration-ramp)
  }

  // The capture has 26 keys per stride. A periodic cubic B-spline keeps
  // velocity and acceleration continuous at each key and at the loop seam.
  private static func walkingSample(_ track: [CourtPoint3D], phase: Float) -> CourtPoint3D {
    let u = phase*Float(track.count)
    let i = Int(u), t = u-Float(i), r = 1-t
    let a = track[(i+track.count-1)%track.count], b = track[i%track.count]
    let c = track[(i+1)%track.count], d = track[(i+2)%track.count]
    let middle = b*(4-6*t*t+3*t*t*t)+c*(4-6*r*r+3*r*r*r)
    return (a*(r*r*r)+middle+d*(t*t*t))/6
  }

  static func pose(distance: Float, total: Float, travelYaw: Float, side: Int, at root: CourtPoint3D,
                   carryingLeft: Bool = false, womenStride: Bool = false, turningOut: Bool = false, style: CeremonyStyle? = nil,
                   footprintOffset: (Int,Float) -> CourtPoint3D = { _,_ in .zero },
                   headingAt: (Float) -> Float) -> AthletePose {
    let nominalStride = style?.stride ?? (strideLength*(womenStride ? 0.936 : side == 0 ? 1 : 0.96))
    // Footprints draw closer as the player starts and stops. In the middle
    // of the path the stride clock advances metre for metre with the hips.
    // The distance map and its inverse below must use the same radius.
    // Match Raúl’s footprint ramp to the travel clock. A longer ramp
    // squeezes extra footfalls into the first and last few centimetres.
    let raul = style?.model == .raul
    let rampLength = raul ? Float(cruisingSpeed*rampTime) : nominalStride*(style == nil ? 1 : 1.36)
    let ramp = min(rampLength,total/2)
    let path = total+ramp
    func footprintDistance(_ mark: Float) -> Float {
      let s = min(path,max(0,mark))
      if s < ramp { return s*s/(2*ramp) }
      if s > path-ramp { return total-(path-s)*(path-s)/(2*ramp) }
      return s-ramp/2
    }
    let clock: Float
    if distance < ramp/2 { clock = sqrt(2*ramp*max(0,distance)) }
    else if distance > total-ramp/2 { clock = path-sqrt(2*ramp*max(0,total-distance)) }
    else { clock = distance+ramp/2 }
    let stride = path > 0 ? 2*path/max(1,(2*path/nominalStride).rounded(.up)) : nominalStride
    let effort = Float(StrokeAnimation.ease(Double(min(distance,total-distance))/(womenStride ? 0.58 : 0.36)))
    // Keep the captured cadence. Land the next heel closer under the body
    // so the leading knee can take weight without pulling the torso down.
    let lead: Float = raul ? 0.24 : style != nil ? 0.22 : womenStride ? 0.210 : 0.18
    let toeOff: Float = raul ? 0.57 : style != nil ? 0.555 : womenStride ? 0.567 : 0.582
    let cycle = clock/stride+lead+(side == 0 ? 0 : 0.5)
    let phase = cycle.truncatingRemainder(dividingBy:1)
    func cyclic(_ track: [CourtPoint3D], phase: Float) -> CourtPoint3D {
      walkingSample(track,phase:phase)
    }
    let turn = cyclic(WalkingCapture.turn,phase:phase)
    let tilt = cyclic(WalkingCapture.tilt,phase:phase)
    let pelvis = cyclic(WalkingCapture.pelvis,phase:phase)
    let yaw = headingAt(distance)
    let rotation = simd_quatf(angle:yaw,axis:[0,1,0])
    let forward = CourtPoint3D(-sin(travelYaw),0,-cos(travelYaw))
    var weightShift = CourtPoint3D(pelvis.x,0.26*pelvis.y-0.009,0.62*pelvis.z)
    if womenStride {
      // Weight passes over the standing leg before the opposite heel
      // lands. Leave the footprints fixed through the gather and turn.
      let support = cos(2*Float.pi*(phase-0.31))
      weightShift.x = 0.70*pelvis.x-0.018*support
      weightShift.y = -0.015+0.008*(2*support*support-1)
      weightShift.z *= 0.40
    }
    if let style {
      // Move over the support foot before lifting the other heel. Keep
      // the seat highest at midstance, lower during double support.
      let load = cos(2*Float.pi*(phase-0.29))
      weightShift.x = raul ? -0.032*load+0.18*pelvis.x : -style.transfer*load+0.32*pelvis.x
      weightShift.y = (raul ? -0.005 : -0.012)+(raul ? 0.010 : 0.003)*(2*load*load-1)
      weightShift.z = 0.24*pelvis.z
    }
    let center = CourtPoint3D(0,hipHeight,0)+weightShift*effort
    let hips = simd_quatf(angle:(turn.x-0.062)*effort,axis:[0,1,0])
      * simd_quatf(angle:tilt.x*effort,axis:[0,0,1])
    let counter: Float = (womenStride ? -0.040 : -0.027)*sin(2*Float.pi*(phase-0.12))
    let chest = simd_quatf(angle:(turn.y-0.019+counter)*effort,axis:[0,1,0])
      * simd_quatf(angle:tilt.y*effort,axis:[0,0,1])
    let shoulders = center + CourtPoint3D(-pelvis.x*0.45*effort,0.49,-0.027*effort)
    var p = AthletePose()
    p[.head] = shoulders+[0,0.19,-0.015]
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    var soleHeading = SIMD2<Float>.zero
    for i in 0...1 {
      let right = i == 1, sign: Float = right ? 1 : -1
      let hip: BodyJoint = right ? .rightHip : .leftHip, knee: BodyJoint = right ? .rightKnee : .leftKnee
      let ankle: BodyJoint = right ? .rightShoe : .leftShoe
      let shoulder: BodyJoint = right ? .rightShoulder : .leftShoulder
      let elbow: BodyJoint = right ? .rightElbow : .leftElbow, hand: BodyJoint = right ? .grip : .leftHand
      let beat = cycle+Float(i)*0.5
      let footPhase = beat.truncatingRemainder(dividingBy:1)
      // Use an integer step index for Raúl. Subtracting two phases
      // can put the initial support mark on either side of zero,
      // alternating between the opening swing and the planted roll.
      let offset = Float(side+i)*0.5
      let mark = (beat.rounded(.down)-offset)*stride
      let from = footprintDistance(mark), to = footprintDistance(mark+stride)
      let collecting = mark+stride > path+0.001 && mark < path
      // Once the opposite heel lands, the trailing shoe finishes the
      // shortened last step while the body settles between the two soles.
      let liftOff = max(0,collecting ? path-lead*stride : mark+(toeOff-lead)*stride)
      let landing = min(path,mark+(1-lead)*stride)
      let swing = max(0,min(1,(clock-liftOff)/max(0.001,landing-liftOff)))
      let step = min(1,(to-from)/(0.60*stride))
      // Open the first free foot toward the chair while the supporting
      // heel is still square to the net. The torso follows over the step.
      func footHeading(_ mark: Float) -> Float {
        headingAt(turningOut ? min(total,mark*(style == nil ? 3.8 : 5.8)) : mark)
      }
      func footprint(_ mark: Float) -> CourtPoint3D {
        let heading = footHeading(mark)
        let lane: Float
        if let style {
          let cruise = Float(StrokeAnimation.ease(Double(min(mark,total-mark))/0.72))
          lane = 0.096+(style.lane-0.096)*cruise
        } else {
          lane = womenStride ? 0.102-0.031*Float(StrokeAnimation.ease(Double(min(mark,total-mark))/0.63)) : 0.088
        }
        return forward*(mark-distance)+[sign*lane*cos(heading),0,-sign*lane*sin(heading)]+footprintOffset(i,mark)
      }
      let back = footprint(from), front = footprint(to)
      // The captured toe advances in small bursts near the heel strike.
      // Give the sole one continuous path with level speed at mid-swing
      // and zero speed at each fixed footprint.
      // Pick the shoe up before accelerating across the court. Slow
      // it down again before contact without changing either footprint.
      let smooth = swing*swing*(3-2*swing)
      // Integrate a smooth velocity ramp at both ends. This keeps
      // acceleration zero at contact without speeding up mid-stride.
      func travel(_ u: Float) -> Float {
        let t = min(u,1-u)
        let v = min(1,3*t)
        let x = 0.5*v*v*v*(1-0.5*v)+1.5*max(0,t-1/3)
        return u < 0.5 ? x : 1-x
      }
      let progress = carryingLeft ? travel(swing) : smooth
      var foot = back+(front-back)*progress
      let arc = max(0,sin(.pi*swing))
      if turningOut {
        let opening = 1-Float(StrokeAnimation.ease(Double(from)/0.48))
        foot.z += sign*arc*arc*opening*(style == nil ? 0.112 : 0.115)
      }
      let heading = footHeading(from)+(footHeading(to)-footHeading(from))*progress
      soleHeading[i] = heading-(side == 0 ? 0 : .pi)
      p[hip] = center+hips.act([sign*0.10,0,0])
      // The shoe marker is the footprint. The rig rolls the sole around
      // its heel on landing and around its forefoot during toe-off.
      // Release the heel gradually during double support. Keep the toes
      // up across the loop seam, then lower the forefoot under load.
      func ease(_ start: Float, _ end: Float) -> Float {
        Float(StrokeAnimation.ease(Double((footPhase-start)/(end-start))))
      }
      let heel = ease(0.29,0.59)*(1-ease(0.61,0.88))
      let toe = 1-ease(0,0.16)+ease(0.81,0.985)
      let pitch: Float
      if raul, let style {
        // Roll off the planted toe, flex the knee in flight, then lead
        // with the heel. The last trailing foot gathers flat without a
        // second toe lift. Do not fade the first push with root speed.
        let rise = mark < 0 ? Float(StrokeAnimation.ease(Double(swing)/0.45)) : ease(0.35,0.57)
        let push = rise*(1-Float(StrokeAnimation.ease(Double(swing-0.04)/0.56)))
        let strike = collecting ? 0 : Float(StrokeAnimation.ease(Double(swing-0.56)/0.42))
        let settle = from > 0 ? 1-ease(0,0.155) : 0
        pitch = style.roll*push*(0.32+0.88*step)-0.18*(strike+settle)
      } else if let style {
        // Share the push between ankle and knee. Lower the toe gently
        // after strike, with a continuous angle across the phase seam.
        let release = ease(0.31,0.56)*(1-ease(0.57,0.83))
        let landingToe = 1-ease(0,0.185)+ease(0.78,0.99)
        pitch = (style.roll*release-0.16*landingToe)*effort
      } else {
        pitch = (0.72*heel-(womenStride ? 0.15 : 0.29)*toe)*effort
      }
      p.footRoll[i] = pitch
      // Low swing with zero vertical velocity at lift-off and heel strike.
      let lift: Float = style != nil ? 0.032 : womenStride ? 0.035 : 0.039
      // A short step still needs room for the outsole, especially when
      // the first free foot rotates to leave the net.
      let clearance: Float
      if raul {
        let size = min(1,simd_distance(front,back)/0.22)
        // The heel rises first, then the ankle passes the stance leg
        // with a flexed knee. Settle gently onto the leading heel.
        let gather: Float = collecting || mark < 0 ? 0.82 : 1
        let liftArc = arc*arc*(1+0.48*(0.5-swing))
        clearance = (0.060+0.043*step)*size*liftArc*gather
      } else if carryingLeft {
        let size = min(1,simd_distance(front,back)/0.28)
        clearance = (0.045+0.042*step)*size*arc*arc*(1+0.46*(0.5-swing))
      } else {
        clearance = (lift+0.009*(1-swing))*arc*arc*step
      }
      p[ankle] = rotation.inverse.act(foot)+[0,0.060+clearance,0]
      let joint = p[ankle]+CourtPoint3D(0,0.16*max(0,sin(pitch)),0)
      // A hard reach limit flips the knee velocity as soon as the leg
      // straightens. Ease into the last 4 cm without moving the sole.
      let ray = joint-p[hip]
      let span = simd_length(ray)
      let limit = (leg.upper+leg.lower)*0.997
      let range = 0.012+0.028*Float(StrokeAnimation.ease(Double(min(distance,total-distance))/0.045))
      let overlap = max(0,range-abs(limit-span))
      let reach = min(span,limit)-overlap*overlap/(4*range)
      let target = carryingLeft ? p[hip]+ray*(reach/max(span,0.001)) : joint
      p[knee] = leg.hinge(from:p[hip],to:target,guide:p[hip]+[sign*0.04,-0.3,-1],fallback:[0,0,-1])
      p[shoulder] = shoulders+chest.act([sign*0.18,0,0])
      let carry = carryingLeft ? !right : right
      func armRay(_ track: [CourtPoint3D], rest: CourtPoint3D) -> CourtPoint3D {
        var measured = cyclic(track,phase:footPhase)
        if right { measured.x = -measured.x }
        let amplitude: Float
        if let style {
          amplitude = carry ? style.carry : style.swing
        } else {
          amplitude = womenStride ? (carry ? 0.50 : 0.78) : (carry ? 0.56 : 0.86)
        }
        return simd_normalize(rest+(measured-rest)*(effort*amplitude))
      }
      let upper = armRay(WalkingCapture.upperArm,rest:[sign*0.17,-0.98,0.06])
      let lower = armRay(WalkingCapture.forearm,rest:[sign*0.06,-0.97,-0.24])
      p[elbow] = p[shoulder]+upper*0.276
      p[hand] = p[elbow]+lower*0.247
    }
    let forearm = simd_normalize(p[.grip]-p[.rightElbow])
    let shaft = simd_normalize(CourtPoint3D(0.35,-0.77,0.38)+forearm*0.30)
    p[.strings] = p[.grip]+shaft*0.49
    p[.racketEdge] = p[.strings]+simd_normalize(simd_cross(shaft,[0,0,-1]))*0.132
    for joint in BodyJoint.allCases { p[joint] = root+rotation.act(p[joint]) }
    let nextHeading = headingAt(min(total,distance+0.28))
    p.gaze.x = -0.55*atan2(sin(nextHeading-yaw),cos(nextHeading-yaw))*effort
    p.fabricLag = SIMD2<Float>(forward.x,forward.z)*(-0.009*effort)
    p.hemTwist = (turn.x-turn.y)*0.40*effort
    p.walkWeight = 1
    p.soleHeading = soleHeading
    return p
  }
}

/// Sample the walk on demand so ending a match never has to synthesize a
/// second recording on the game thread. Distance drives both pace and gait.
struct MatchHandshake {
  enum Greeting: CaseIterable, Hashable {
    case thanks, reply
    var words: String {
      switch self {
      case .thanks: return "Great match!"
      case .reply: return "Thanks. Well played!"
      }
    }
    func recording(for player: AthleteModel) -> String {
      let phrase = self == .thanks ? "good-match" : "well-played"
      return phrase + (player.isWoman ? "-female" : "-male")
    }
    var start: Double { self == .thanks ? 0.27 : 1.50 }
    var end: Double { self == .thanks ? Greeting.reply.start : 3.18 }
  }
  let starts: [Vec]
  let ball: CourtPoint3D
  let venue: TennisVenue
  let startTime: Double
  let firstSpeaker: Int
  private let models: [AthleteModel]?
  private let dialogue: HandshakeDialogue?
  // Each player stops on their own side of the chair, clear of the ladder.
  static let chair = CourtPoint3D(11.10,1.855,Float(PracticeEngine.net))
  static let walkToChair = 5.40
  private var conversationEnd: Double { greetingRange(.reply).upperBound }
  // Keep the last gathering step and both greetings on the original clock.
  var highlight: Range<Double> {
    max(0,arrival-0.52)..<(arrival+conversationEnd)
  }
  private func departure(_ side: Int) -> Double { conversationEnd + (side == firstSpeaker ? 0 : 0.51) }
  private func exitDistance(_ side: Int) -> Float { 10.26-Float(Self.place(side).x) }
  private func exitTravel(_ side: Int, at elapsed: Double) -> Float {
    exitDistance(side)*Float(CourtWalk.travel(at:elapsed-departure(side),duration:Self.walkToChair))
  }

  struct ChairGreeting {
    let side: Int
    let reach: Float
    let hand: CourtPoint3D
    let nod, clasp: Float
  }

  struct ChairPose {
    let lean: simd_quatf
    let shoulder, elbow, palm: CourtPoint3D
    let look, pitch, smile: Float
    let right, left: OfficialFit.Arm
  }

  // In the chair's local frame the official faces -Z. The arm joints
  // share a rigid shoulder socket with the jacket as the torso leans in.
  static func chairPose(_ greeting: ChairGreeting?, woman: Bool) -> ChairPose {
    let amount = greeting?.reach ?? 0
    let side: Float = greeting?.side == 0 ? 1 : -1
    let lean = simd_quatf(angle:(side > 0 ? 0.74 : -0.22)*amount,axis:[0,1,0])
      * simd_quatf(angle:(side > 0 ? -0.74 : -0.64)*amount,axis:[1,0,0])
    let pelvis = CourtPoint3D(0,0.07,0)
    let shoulder = pelvis+lean.act([woman ? 0.159 : 0.172,0.408,-0.04])
    let rest = CourtPoint3D(0.138,0.185,-0.30)
    let toChair = simd_quatf(angle: -.pi/2,axis:[0,1,0])
    let target = toChair.act((greeting?.hand ?? chair)-chair)
    let palm = rest+(target-rest)*amount+CourtPoint3D(0.025,0.07,-0.105)*(4*amount*(1-amount))
    // Keep the elbow outside the jacket as the hand crosses the body.
    let pole = lean.act([0.80,-0.36,0.42])
    let elbow = LimbGeometry(upper:0.285,lower:0.31).hinge(from:shoulder,to:palm,
      guide:shoulder+pole,fallback:pole)
    let turn = Float(StrokeAnimation.ease(Double(amount)/0.84))
    let thumb = CourtPoint3D(-0.93,0.30,0)*(1-turn)+CourtPoint3D(0,1,0)*turn
    let curl: Float = 0.22-0.12*turn+0.49*(greeting?.clasp ?? 0)
    let right = OfficialFit.Arm(shoulder:shoulder,elbow:elbow,palm:palm,thumb:thumb,curl:curl)
    let left = OfficialFit.supportedArm(lean:lean,woman:woman,reach:amount)
    return ChairPose(lean:lean,shoulder:shoulder,elbow:elbow,palm:palm,
      look:(side > 0 ? 0.16 : -0.34)*amount,pitch:0.32*amount-0.10*(greeting?.nod ?? 0),smile:amount,right:right,left:left)
  }

  // The seated rig, player rig and broadcast all sample this single clock.
  // Leave a pause for the umpire to release and turn to the other player.
  func chairGreeting(at seconds: Double) -> ChairGreeting? {
    let t = seconds-arrival-conversationEnd-Self.walkToChair
    guard t >= -0.22 && t < 2.88 else { return nil }
    let first = t < 1.33
    let side = first ? firstSpeaker : 1-firstSpeaker
    let local = first ? t : t-1.55
    func ease(_ start: Double,_ end: Double) -> Float { Float(StrokeAnimation.ease((local-start)/(end-start))) }
    let reach = ease(-0.22,0.40)*(1-ease(0.83,1.33))
    // Open on approach, close on contact, then release before withdrawal.
    let clasp = ease(0.37,0.50)*(1-ease(0.75,0.86))
    let dip = ease(0.46,0.615)*(1-ease(0.615,0.80))
    let hand = Self.chair+CourtPoint3D(-0.58-0.012*dip,0.048-0.032*dip,side == 0 ? 0.46 : -0.40)
    return ChairGreeting(side:side,reach:reach,hand:hand,nod:dip,clasp:clasp)
  }

  private let walks: [Double]
  let arrival: Double
  var duration: Double { arrival + conversationEnd + MatchCeremony.exitDuration }

  init(starts: [Vec], ball: CourtPoint3D, venue: TennisVenue = .harbor, startTime: Double = 0,
       firstSpeaker: Int = 0, paces: SIMD2<Double> = [1,1], models: [AthleteModel]? = nil,
       dialogue: HandshakeDialogue? = nil) {
    self.models = models
    self.dialogue = dialogue
    self.starts = starts
    self.ball = ball
    self.venue = venue
    self.startTime = startTime
    self.firstSpeaker = firstSpeaker
    walks = starts.enumerated().map { side, start in
      let distance = start.distance(to: Self.place(side))
      return CourtWalk.duration(distance,pace:paces[side])
    }
    arrival = walks.max() ?? 0
  }

  init(afterFinalPointAt positions: [Vec], ball: CourtPoint3D, venue: TennisVenue,
       startTime: Double, firstSpeaker: Int, models: [AthleteModel]? = nil, dialogue: HandshakeDialogue? = nil) {
    let near = Self.place(0)
    let first = positions[0].distance(to:near) <= positions[1].distance(to:Self.place(1)) ? 0 : 1
    let paces: SIMD2<Double> = first == 0 ? [1.04,0.96] : [0.96,1.04]
    let approach = CourtWalk.duration(PracticeEngine.length-near.y)/2
    let midcourt = positions.enumerated().map { side, position in
      let target = Self.place(side)
      let sign: Double = side == 0 ? 1 : -1
      let walkTime = approach - (side == first ? 0.52 : 0)
      let distance = (walkTime-CourtWalk.rampTime)*CourtWalk.cruisingSpeed*paces[side]
      // Carry some of the final point's lateral position into the wide cut.
      // Solve the depth from the path length so diagonal walks finish on cue.
      let offset = clamp((position.x-PracticeEngine.width/2)*0.60-sign*0.55,-2.20,2.20)
      let depth = sqrt(distance*distance-offset*offset)
      return Vec(x:target.x+offset,y:target.y+sign*depth)
    }
    self.init(starts:midcourt,ball:ball,venue:venue,startTime:startTime,firstSpeaker:firstSpeaker,paces:paces,models:models,dialogue:dialogue)
  }

  private static func place(_ side: Int) -> Vec {
    let sign: Double = side == 0 ? 1 : -1
    return Vec(x: 4.115-sign*0.14, y: PracticeEngine.net+sign*0.54)
  }

  func frame(at seconds: Double) -> RallyFrame {
    RallyFrame(near: pose(0, at: seconds), far: pose(1, at: seconds), ball: ball)
  }

  // In a completed match the celebration and both net roles must agree
  // even if the last recorded rally was cut off or belongs to an older point.
  static func reviewWinner(match: Int?, point: Int?, hitter: Int?) -> Int {
    match ?? point ?? hitter ?? 0
  }

  func speaker(for line: Greeting) -> Int { line == .thanks ? firstSpeaker : 1-firstSpeaker }

  func words(for line: Greeting) -> String { dialogue?.line(for:line).words ?? line.words }

  func recording(for line: Greeting, player: AthleteModel) -> String {
    let speakerModel = models?[speaker(for:line)] ?? player
    return dialogue?.line(for:line).recording(for:speakerModel) ?? line.recording(for:speakerModel)
  }

  func greetingRange(_ line: Greeting) -> Range<Double> {
    guard let dialogue else { return line.start..<line.end }
    let firstEnd = Greeting.thanks.start + dialogue.winner.duration(for:models?[firstSpeaker])
    if line == .thanks { return Greeting.thanks.start..<firstEnd }
    let replyStart = firstEnd + 0.16
    return replyStart..<(replyStart + dialogue.reply.duration(for:models?[1-firstSpeaker]))
  }

  func greeting(at seconds: Double) -> (speaker: Int, line: Greeting)? {
    let t = seconds-arrival
    if greetingRange(.thanks).contains(t) { return (speaker(for:.thanks),.thanks) }
    if greetingRange(.reply).contains(t) { return (speaker(for:.reply),.reply) }
    return nil
  }

  func camera(at seconds: Double, aspect: Float, reduceMotion: Bool) -> PlayerCamera {
    let elapsed = max(0,seconds-arrival)
    var close = MatchCeremony.camera(seconds:elapsed,aspect:aspect,reduceMotion:reduceMotion,conversationEnd:conversationEnd)
    if reduceMotion && elapsed >= departure(firstSpeaker) {
      let focus = CourtPoint3D(7.6,1,Float(PracticeEngine.net))
      var still = PlayerCamera(eye:focus+[-8.2,2.6,2.75],target:focus,verticalFOV:46)
      for side in 0...1 {
        let start = Self.place(side).world()
        for x: Float in [-0.4, exitDistance(side)+0.95] {
          for y: Float in [0,2.88] { still = still.including(start+[x,y,0],aspect:aspect,margin:1.15) }
        }
      }
      return still
    }
    if !reduceMotion {
      let exit = elapsed-conversationEnd
      let middle = (exitTravel(0,at:elapsed)+exitTravel(1,at:elapsed))*0.5
      if exit >= 0.94 {
        // Cut behind the pair and follow them to the chair. Keep both
        // outstretched arms, the official and the foot plants in frame.
        let settle = Float(StrokeAnimation.ease((exit-2.8)/2.7))
        let focus = CourtPoint3D(4.115+middle+0.28,1.16+0.30*settle,Self.chair.z)
        let radius = max(3.7,1.02/(max(aspect,0.29)*0.40))
        // Rise and move off the net line to see over both shoulders.
        let angle: Float = 0.18+0.35*settle
        let offset = CourtPoint3D(-radius*cos(angle),1.02+0.47*settle,radius*sin(angle))
        var shot = PlayerCamera(eye:focus+offset,target:focus,verticalFOV:46)
        for side in 0...1 {
          let foot = Self.place(side).world()+CourtPoint3D(exitTravel(side,at:elapsed),0,0)
          shot = shot.including(foot+[0,0,side == 0 ? 0.26 : -0.26],aspect:aspect,margin:1.10)
        }
        return shot.including(Self.chair+[0,0.96,0],aspect:aspect,margin:1.10)
      }
      // See the winner's face over the listener's shoulder on either end.
      let turn = Float(StrokeAnimation.ease((elapsed-greetingRange(.reply).lowerBound+0.47)/1.04))
      let bias: Float = (firstSpeaker == 0 ? -1 : 1)*(1-2*turn)
      let focus = Float(StrokeAnimation.ease((seconds-arrival+1.8)/1.65)*(1-StrokeAnimation.ease((exit+0.90)/1.44)))
      let pan = CourtPoint3D(middle,0,0)
      let side = (close.eye.z-close.target.z)*(bias-1)*focus
      close = PlayerCamera(eye:close.eye+pan+[0,0,side],target:close.target+pan+[0,0,-0.10*bias*focus],verticalFOV:close.verticalFOV)
    }
    guard seconds < arrival else { return close }
    let center = CourtPoint3D(4.115,0.9,Float(PracticeEngine.net))
    var wide = PlayerCamera(eye: center+[14,7.2,6.0], target:center, verticalFOV:48)
    for foot in starts {
      wide = wide.including(foot.world(height:1.9),aspect:aspect,margin:1.20)
        .including(foot.world(),aspect:aspect,margin:1.20)
    }
    if reduceMotion { return wide }
    let blend = Float(StrokeAnimation.ease(seconds/max(0.001,arrival)))
    var camera = PlayerCamera(eye:wide.eye+(close.eye-wide.eye)*blend,
      target:wide.target+(close.target-wide.target)*blend,
      verticalFOV:wide.verticalFOV+(close.verticalFOV-wide.verticalFOV)*blend)
    for (side,start) in starts.enumerated() {
      let from = start.world(), to = Self.place(side).world()
      let u = Float(CourtWalk.travel(at:seconds,duration:walks[side]))
      let root = from+(to-from)*u
      // Bound the full step along this player's path. A fixed diagonal
      // misses the trailing shoe when the players approach from opposite angles.
      let distance = simd_distance(from,to)
      let direction = (to-from)/max(distance,0.001)
      let rear = root-direction*min(distance*u,CourtWalk.strideLength*0.55)
      let front = root+direction*min(distance*(1-u),CourtWalk.strideLength*0.21)
      for foot in [rear,front] {
        for x: Float in [-0.20,0.20] { for z: Float in [-0.20,0.20] {
          camera = camera.including(foot+[x,0,z],aspect:aspect,margin:1.05)
        } }
      }
      camera = camera.including(root+[0,1.85,0],aspect:aspect,margin:1.05)
    }
    return camera
  }

  private func pose(_ side: Int, at seconds: Double) -> AthletePose {
    let sign: Float = side == 0 ? 1 : -1
    let start = starts[side].world(), end = Self.place(side).world()
    let u = Float(CourtWalk.travel(at:seconds,duration:walks[side]))
    let delta = end-start, distance = simd_length(delta)
    let t = seconds-arrival
    let depart = exitTravel(side,at:t)
    let root = start + delta*u + CourtPoint3D(depart,0,0)
    let facing: Float = side == 0 ? 0 : .pi
    let heading = distance > 0.01 ? atan2(-sign*delta.x,-sign*delta.z) : 0
    let isWoman = models?[side].isWoman == true
    let style = models.flatMap { CeremonyStyle.profile($0[side]) }
    let leaving = depart > 0
    let path = leaving ? Float.pi / -2 : facing+heading
    let length = leaving ? exitDistance(side) : distance
    let travelled = leaving ? depart : distance*u
    // Land slightly split at the net. Reuse the same world-space marks when
    // turning toward the chair so the supporting shoe stays on the ground.
    func stagger(_ foot: Int, _ mark: Float) -> CourtPoint3D {
      let weight = leaving ? 1-StrokeAnimation.ease(Double(mark)/(style != nil ? 0.105 : isWoman ? 0.15 : 0.8))
        : StrokeAnimation.ease(Double(mark-distance+0.8)/0.8)
      return [0,0,sign*(foot == 1 ? -0.105 : 0.07)*Float(weight)]
    }
    var body = CourtWalk.pose(distance:travelled,total:length,travelYaw:path,side:side,at:root,
                              carryingLeft:true,womenStride:isWoman,turningOut:(isWoman || style != nil) && leaving,
                              style:style,footprintOffset:stagger) { mark in
      if leaving {
        return facing-sign*(.pi/2)*Float(StrokeAnimation.ease(Double(mark)/Double(style?.turn ?? 0.66)))
      }
      return facing+heading*Float(StrokeAnimation.ease(Double(distance-mark)/(style == nil ? 0.72 : 0.94)))
    }
    body.sampleTime = startTime+seconds
    let lead = side == firstSpeaker
    if let style {
      // Let the earlier arrival settle over the front foot while waiting.
      // Keep the grip target independent of this shift.
      let load = Float(StrokeAnimation.ease((seconds-walks[side]+0.54)/0.56)
        * (1-StrokeAnimation.ease((t-departure(side)+0.24)/0.55)))
      let lean = CourtPoint3D(sign*style.transfer*0.52,-0.004,-sign*0.016)*load
      for joint in [BodyJoint.leftHip,.rightHip,.leftShoulder,.rightShoulder,.head,.leftElbow,.rightElbow,.leftHand,.grip,.strings,.racketEdge] {
        body[joint] += lean
      }
    }
    let reach = Float(StrokeAnimation.ease((t+(lead ? 0.62 : 0.50))/0.78)*(1-StrokeAnimation.ease((t-1.08)/0.54)))
    body.greetingReach = reach
    // Follow each player's last step and first push-off. The hands release
    // well before the conversation ends, so clasp weight cannot drive this.
    let settle = StrokeAnimation.ease((seconds-walks[side]+0.36)/0.36)
    let pushOff = StrokeAnimation.ease((t-departure(side))/0.28)
    body.netStance = Float(settle*(1-pushOff))
    let dip = Float(StrokeAnimation.ease((t-0.32)/0.23)*(1-StrokeAnimation.ease((t-0.55)/0.35)))
    let meet = CourtPoint3D(4.115+0.012*dip,1.19-0.035*dip,Float(PracticeEngine.net))
    if reach > 0 {
      let lean = CourtPoint3D(0,0,-sign*0.055)*reach
      for joint in [BodyJoint.head,.leftShoulder,.rightShoulder,.leftElbow,.leftHand,.rightElbow,.grip] {
        body[joint] += lean
      }
      let across = simd_normalize(body[.rightHip]-body[.leftHip])
      body[.grip] += (meet-body[.grip])*reach
      let arm = LimbGeometry(upper:0.34,lower:0.34)
      let pole = across*0.43-simd_cross([0,1,0],across)
      let clasp = arm.hinge(from:body[.rightShoulder],to:body[.grip],guide:body[.rightShoulder]+pole,fallback:pole)
      // The walking arm and the greeting use different elbow guides.
      // Ease both into the clasp and back into the first free swing.
      let transfer = Float(StrokeAnimation.ease(Double(reach)/0.84))
      body[.rightElbow] += (clasp-body[.rightElbow])*transfer
    }
    let closeHand = Float(StrokeAnimation.ease((t-0.18)/0.18)*(1-StrokeAnimation.ease((t-1.10)/0.27)))
    body.fingerCurl = [0.92,0.47-0.21*reach+0.41*closeHand]
    // They notice one another before the clasp. The second player returns the smile a beat later.
    let hello = Float(StrokeAnimation.ease((t+(lead ? 0.94 : 0.54))/0.82)
      * (1-StrokeAnimation.ease((t-conversationEnd+0.29)/1.05)))
    let smile: Float = 0.07+(lead ? 0.81 : 0.70)*hello
    body.smile = [smile,smile+0.07*hello]
    // The head finds the chair, then the shoulders turn as the first shoe
    // lifts. The hips catch up during the first step along the net.
    let turnTime = t-departure(side)
    let glance = Float(StrokeAnimation.ease((turnTime+0.66)/0.70)*(1-StrokeAnimation.ease(turnTime/0.84)))
    let shoulderLead = Float(StrokeAnimation.ease((turnTime+0.39)/0.49)*(1-StrokeAnimation.ease(turnTime/0.80)))
    if shoulderLead > 0 {
      let pivot = (body[.leftShoulder]+body[.rightShoulder])*0.5
      let turn = simd_quatf(angle:-sign*0.37*shoulderLead,axis:[0,1,0])
      for joint in [BodyJoint.leftShoulder,.rightShoulder,.head,.leftElbow,.leftHand,.rightElbow,.grip,.strings,.racketEdge] {
        body[joint] = pivot+turn.act(body[joint]-pivot)
      }
    }
    // Keep the weight transfer alive through the greeting. Only the upper
    // body moves here. The two shoes stay planted and the palms still meet.
    let phase = Float(seconds)*2.48 + (lead ? 0 : 1.24)
    let breath = (0.31+0.23*sin(phase))*body.netStance
    let resting = body.netStance*(1-reach)
    let shift = CourtPoint3D(0.011*sin(phase*0.68),0.005*sin(phase),-sign*0.009*cos(phase))*resting
    for joint in [BodyJoint.head,.leftShoulder,.rightShoulder,.leftElbow,.leftHand,.rightElbow,.grip,.strings,.racketEdge] {
      body[joint] += shift
    }
    body.recoveryBreath = breath
    let lookUp = Float(StrokeAnimation.ease((seconds-walks[side]+1.25)/0.78))*(1-glance)
    let toOther = Self.place(1-side).world()-root
    let acrossBody = simd_normalize(body[.rightHip]-body[.leftHip])
    let forward = simd_cross([0,1,0],acrossBody)
    let gazeToPartner = atan2(simd_dot(toOther,acrossBody),simd_dot(toOther,forward))
    // Transfer attention to the exit before the hips pass the other
    // player. Following the partner behind the shoulder can flip atan2.
    let attention = 1-Float(StrokeAnimation.ease((turnTime+0.66)/0.70))
    body.gaze.x += max(-0.66,min(0.66,gazeToPartner))*lookUp*attention+0.28*hello+sign*0.73*glance
    body.gaze.y = 0.025*hello
    let blinkTime = (seconds+(lead ? 1.67 : 0.35)).truncatingRemainder(dividingBy:3.9)
    body.blink = Float(StrokeAnimation.ease(blinkTime/0.075)*(1-StrokeAnimation.ease((blinkTime-0.075)/0.11)))
    if let greeting = greeting(at:seconds) {
      let range = greetingRange(greeting.line)
      let lineTime = t-range.lowerBound
      let envelope = Float(StrokeAnimation.ease(lineTime/0.14)
        * (1-StrokeAnimation.ease((t-range.upperBound+0.20)/0.20)))
      // Only the player speaking leads with a small head beat. The
      // listener holds eye contact until their own line begins.
      let speaking = greeting.speaker == side
      let nod = speaking ? Float(StrokeAnimation.ease(lineTime/0.24)
        * (1-StrokeAnimation.ease((lineTime-0.24)/0.35))) : 0
      body.jawOpen = speaking ? envelope*(0.10+0.18*abs(sin(Float(lineTime)*10.3))) : 0
      body.portraitSpeech = speaking ? envelope : 0
      body.gaze.y += 0.20*envelope*(speaking ? 1 : 0)-0.07*nod
      body.smile += SIMD2(repeating:(speaking ? 0.025*envelope : 0))
      body.lipRound = speaking ? envelope*0.35*max(0,sin(Float(lineTime)*8.7)) : 0
      if speaking && (isWoman || style != nil) {
        // Vary opening and rounding through the phrase, with soft closures.
        let beat = Float(lineTime)
        let syllable = sin(beat*10.3+0.42*sin(beat*4.2))
        body.jawOpen = envelope*(0.075+0.21*syllable*syllable)
        let round = 0.5+0.5*sin(beat*8.7)
        body.lipRound = envelope*0.35*round*round
      }
      body[.head] += [0,-0.012*nod,-sign*0.010*nod]
    }
    if isWoman && style == nil {
      // Her reaction continues through the walk. Notice the other player
      // before the reach, then follow the turn with the eyes first.
      let meeting = Float(StrokeAnimation.ease((t+1.26)/1.05))
      let recognise = Float(StrokeAnimation.ease((t+0.89)/0.74))
      let stride = Float(seconds)*6.05
      let pause = Float(StrokeAnimation.ease((seconds-walks[side]+0.72)/0.65))
      let exit = Float(StrokeAnimation.ease(turnTime/0.68))
      let moving = 1-pause+exit
      let exhale = Float(StrokeAnimation.ease(seconds/0.42)*(1-StrokeAnimation.ease((seconds-0.63)/1.28)))
      let easeOut = Float(StrokeAnimation.ease((turnTime+0.22)/1.18))
      body.exertion = 0.41-0.23*meeting
      body.recoveryBreath = 0.28+0.23*sin(Float(seconds)*2.48)+0.28*exhale
      let down = (lead ? Float(0.067) : 0.265)*(1-meeting)
      body.gaze.y += -down-0.078*exhale+0.013*moving*sin(stride)
      body.gaze.x += sign*(0.08*(1-meeting)+0.092*glance)
      body.eyeTarget = body.gaze+SIMD2(sign*0.12*glance,0.066*(meeting-recognise))
      let warm = (lead ? Float(0.56) : 0.035)*(1-recognise)
      let thanks = (lead ? Float(0.86) : 0.65)*recognise*(1-easeOut)
      let smile = warm+thanks+(lead ? 0.32 : 0.135)*easeOut
      body.smile = [smile,min(1,smile*0.924+0.055*hello)]
      if t < 0 { body.jawOpen += 0.18*exhale }
      let blink = Float(StrokeAnimation.ease((seconds-0.41)/0.065)*(1-StrokeAnimation.ease((seconds-0.495)/0.105)))
      body.blink = max(body.blink,blink)
      body.hairSway += [-0.078*glance+0.024*moving*sin(stride-0.37),0.038*moving*cos(stride-0.62)]
      body.hemTwist += -sign*0.084*shoulderLead
    }
    if let style {
      // The eyes find the other player before the smile. The listener
      // acknowledges the speaker, then looks toward the exit before turning.
      let notice = Float(StrokeAnimation.ease((t+Double(style.anticipation))/0.88))
      let leave = Float(StrokeAnimation.ease((turnTime+0.38)/0.94))
      let exhale = Float(StrokeAnimation.ease(seconds/0.48)*(1-StrokeAnimation.ease((seconds-0.60)/1.12)))
      let response = greetingRange(lead ? .reply : .thanks)
      let listening = Float(StrokeAnimation.ease((t-response.lowerBound)/0.55)
        * (1-StrokeAnimation.ease((t-response.upperBound)/0.35)))
      let thanks = notice*(1-leave)
      let relaxed: Float = lead ? 0.31 : 0.075
      let warmth = relaxed+(style.warmth-relaxed)*thanks
      let reaction = lead ? 0.06*listening*thanks : 0
      body.smile = [warmth+reaction,warmth*0.94+0.075*thanks+reaction]
      body.exertion = 0.35-0.21*notice
      body.recoveryBreath = 0.25+0.14*sin(phase)+0.27*exhale
      if t < 0 { body.jawOpen += 0.12*exhale*(1-notice) }
      body.gaze.y -= (lead ? 0.045 : 0.15)*(1-notice)+0.05*exhale
      // Compensate for the upper body lean, then meet the other player's
      // eyes across the net, including the largest height differences.
      let heightDelta = Float((models?[1-side].heightCM ?? 180)-(models?[side].heightCM ?? 180))
      let elevation = max(-0.22,min(0.22,heightDelta*0.008))
      body.gaze.y += (0.10+elevation)*thanks
      body.gaze.x -= 0.18*hello
      body.eyeTarget = body.gaze+SIMD2(sign*0.095*glance,0.065*notice*(1-hello)*(1-leave))
      body.hairSway += [-0.068*glance,0.024*exhale]
      body.hemTwist -= sign*0.068*shoulderLead
    }
    let atChair = Float(StrokeAnimation.ease((turnTime-Self.walkToChair+0.74)/0.74))
    if atChair > 0 {
      body.netStance = atChair
      body.gaze += (SIMD2<Float>(0.085*sign,0.41)-body.gaze)*atChair
      body.eyeTarget = body.gaze
      if let greeting = chairGreeting(at:seconds), greeting.side == side {
        let amount = greeting.reach
        body.greetingReach = amount
        body.fingerCurl.y += (0.10-body.fingerCurl.y)*amount+0.49*greeting.clasp
        let lean = CourtPoint3D(0.064,0.018,-sign*0.048)*amount
          + CourtPoint3D(0.009,-0.008,0)*greeting.nod
        for joint in [BodyJoint.head,.rightShoulder,.leftShoulder,.leftElbow,.leftHand] { body[joint] += lean }
        let shoulder = body[.rightShoulder]
        // Lift the elbow to the outside first, then extend the forearm.
        let arc = 4*amount*(1-amount)
        body[.grip] += (greeting.hand-body[.grip])*amount+CourtPoint3D(0.24,0,0.09)*arc
        // Turn the elbow around the outside as the player raises a
        // vertical palm. Keep the forearm pointing toward the chair.
        let roll = Float(StrokeAnimation.ease((Double(amount)-0.22)/0.78))
        let pole = CourtPoint3D(0.42,-0.75,0.54)+CourtPoint3D(side == 0 ? -0.69 : -1.18,0.49,side == 0 ? 0.27 : 0.085)*roll
        let elbow = LimbGeometry(upper:0.31,lower:0.32).hinge(from:shoulder,to:body[.grip],
          guide:shoulder+pole,fallback:pole)
        body[.rightElbow] += (elbow-body[.rightElbow])*Float(StrokeAnimation.ease(Double(amount)/0.35))
        body.gaze.y -= 0.09*greeting.nod
      }
    }
    body.applyBreeze(at:startTime+seconds,position:root.courtPosition,side:side,venue:venue,reduceMotion:false)
    return body
  }
}
