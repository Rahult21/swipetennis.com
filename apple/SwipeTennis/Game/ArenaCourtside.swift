import RealityKit
import UIKit

/// Physical fixtures shared by the live court and its replay.
@MainActor final class ArenaCourtside {
  private let tickers: [ModelEntity]
  private var tickerFrame: Int?
  private let flags: [(pole: Entity, panels: [Entity])]
  private var windFrame: Int?
  private let scores: [ModelEntity]
  private let cheerBoards: [ModelEntity?]
  private let sideAds: [Entity?]
  private var cheer: String?
  private var cheerSide: Int?
  private let radars: [ModelEntity]
  private let umpireHead: Entity?
  private var headYaw: Float = 0
  private var score: Score?
  private var speed: Int?
  private var session: UUID?
  private var contact: Int?

  private struct Score: Equatable {
    let player, opponent: String
    let round: String?
    let games, points: [Int]
    let server: Int
    let format: PracticeScoring
    let winner: Int?
  }

  init(court: Entity) {
    flags = (0...1).compactMap { end in
      guard let pole = court.findEntity(named:"wind-flag-" + String(end)) else { return nil }
      return (pole, (0..<3).compactMap { pole.findEntity(named:"fabric-" + String($0)) })
    }
    tickers = (0..<5).flatMap { ad in
      (0...1).compactMap { end in court.findEntity(named: "ad-ticker-\(ad)-\(end)") as? ModelEntity }
    }
    umpireHead = court.findEntity(named:"chair-umpire-head")
    cheerBoards = (0...1).map { court.findEntity(named: "club-cheer-\($0)") as? ModelEntity }
    sideAds = (0...1).map { court.findEntity(named: "ad-ticker-4-\($0)")?.parent }
    scores = (0...1).compactMap { court.findEntity(named:"match-score-\($0)") as? ModelEntity }
    radars = (0...1).compactMap { court.findEntity(named:"ball-radar-\($0)") as? ModelEntity }
  }

  func scrollAds(time: Double, reduceMotion: Bool) {
    let frame = reduceMotion ? -1 : Int(time * 24)
    guard frame != tickerFrame else { return }
    tickerFrame = frame
    for face in tickers {
      face.isEnabled = !reduceMotion
      guard !reduceMotion, var material = face.model?.materials.first as? PhysicallyBasedMaterial else { continue }
      // Advance at the same fraction of the visible panel width per second.
      let u = Float(frame) / 24 * 0.17 * material.textureCoordinateTransform.scale.x
      material.textureCoordinateTransform.offset.x = u.truncatingRemainder(dividingBy: 1)
      face.model?.materials = [material]
    }
  }

  func moveFlags(at time: Double, venue: TennisVenue, reduceMotion: Bool) {
    let frame = reduceMotion ? -1 : Int(time*20)
    guard frame != windFrame else { return }
    windFrame = frame
    let t = reduceMotion ? 0 : Double(frame)/20
    for (pole, panels) in flags {
      let wind = venue.wind(at:t,position:pole.position.courtPosition)
      pole.orientation = simd_quatf(angle:-wind.bearing,axis:[0,1,0])
      let strength = wind.strength
      for (i, panel) in panels.enumerated() {
        // A ripple travels away from the luff. Each joint carries the next
        // segment so the cloth stays connected to the pole in a lull.
        let wave: Float = reduceMotion ? 0 : sin(Float(t)*4.4+pole.position.z*0.3-Float(i)*1.1)
        let yaw = wave*(0.08+0.15*Float(i))*strength
        let sag = (1-strength)*(i == 0 ? -0.34 : -0.19)
        panel.orientation = simd_quatf(angle:yaw,axis:[0,1,0])*simd_quatf(angle:sag,axis:[0,0,1])
      }
    }
  }

  func update(_ game: PracticeEngine, reduceMotion: Bool) {
    // From the right net post the umpire looks along the flight to each baseline.
    let target = reduceMotion ? 0 : Float(atan2(game.ball.y-11.8,11.10-game.ball.x))
    let yaw = min(0.92,max(-0.92,target))
    if abs(yaw-headYaw) > 0.05 {
      headYaw = yaw
      umpireHead?.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
    }
    let s = game.scoring
    let value = Score(player:game.settings.playerName,opponent:game.settings.opponentName,round:game.settings.slamRound,games:s.games,points:s.points,
                      server:s.server,format:s.format,winner:s.winner)
    if value != score {
      score = value
      let mat = Self.ink(width:1000,height:290) { ctx in
        Self.fill(ctx,0,0,1000,290,Self.board)
        Self.fill(ctx,0,0,1000,51,UIColor(red:0.06,green:0.26,blue:0.23,alpha:1))
        let event = s.format == .tiebreak ? "TIEBREAK" : "SINGLES"
        if let eventTitle = game.settings.eventTitle, let round = value.round {
          Self.type((eventTitle + "  ·  " + round).uppercased(),24,18,8,578,38,.white)
        } else {
          Self.type(event+"  ·  "+game.settings.matchVenue.rawValue.uppercased(),28,18,8,578,38,.white)
        }
        Self.type("GAMES",26,632,8,150,38,.white,.center)
        Self.type("PTS",26,831,8,144,38,Self.lime,.center)
        Self.fill(ctx,16,169,968,2,UIColor(white:0.35,alpha:1))
        for side in 0...1 {
          let y = 52+side*119
          if (s.winner ?? s.server) == side {
            ctx.setFillColor(Self.lime.cgColor)
            ctx.fillEllipse(in:CGRect(x:22,y:y+48,width:20,height:20))
          }
          Self.type(game.name(side),64,60,y,540,116,.white)
          Self.type(String(s.games[side]),70,620,y,170,116,.white,.center)
          Self.type(s.pointLabel(side),78,802,y,170,116,Self.lime,.center)
        }
      }
      for face in scores { face.model?.materials = [mat]; face.isEnabled = true }
    }
    if session != game.coach.sessionID {
      session = game.coach.sessionID
      contact = nil
      speed = nil
      if game.flight == nil { showSpeed(nil) }
    }
    if let flight = game.flight, contact != game.contactSerial {
      contact = game.contactSerial
      let reading = flight.launchSpeedKPH
      guard reading != speed else { return }
      speed = reading
      showSpeed(reading)
    }
  }

  func showCheer(_ message: String?, side: Int) {
    let visibleSide = message == nil ? nil : side
    guard cheer != message || cheerSide != visibleSide else { return }
    cheer = message
    cheerSide = visibleSide
    for index in cheerBoards.indices {
      cheerBoards[index]?.parent?.isEnabled = index == visibleSide
      sideAds[index]?.isEnabled = index != visibleSide
    }
    guard let message, let board = cheerBoards[side] else { return }
    board.model?.materials = [Self.ink(width: 1100, height: 300) { context in
      Self.fill(context, 0, 0, 1100, 300, Self.board)
      Self.fill(context, 0, 0, 1100, 7, Self.lime)
      Self.type("FROM THE CLUB STANDS", 38, 24, 15, 1052, 52, Self.lime, .center)
      let centered = NSMutableParagraphStyle()
      centered.alignment = .center
      centered.lineBreakMode = .byWordWrapping
      let attributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 58, weight: .bold), .foregroundColor: UIColor.white, .paragraphStyle: centered
      ]
      let text = message as NSString
      let height = text.boundingRect(with: CGSize(width: 1052, height: CGFloat.greatestFiniteMagnitude),
                                     options: .usesLineFragmentOrigin, attributes: attributes, context: nil).height
      text.draw(with: CGRect(x: 24, y: 72 + max(0, (208 - height) / 2), width: 1052, height: 208),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil)
      Self.diodeGrid(context, width: 1100, height: 300)
    }]
  }

  private func showSpeed(_ reading: Int?) {
    let mat = Self.ink(width:440,height:228) { ctx in
      Self.fill(ctx,0,0,440,228,Self.board)
      Self.type("BALL SPEED",31,12,7,416,40,.white,.center)
      Self.type(reading.map(String.init) ?? "—",132,8,35,424,147,Self.amber,.center)
      Self.type("KM/H",32,12,181,416,40,.white,.center)
    }
    for face in radars { face.model?.materials = [mat]; face.isEnabled = true }
  }

  private static let board = UIColor(red:0.025,green:0.070,blue:0.082,alpha:1)
  private static let lime = UIColor(red:0.82,green:0.98,blue:0.53,alpha:1)
  private static let amber = UIColor(red:1,green:0.77,blue:0.24,alpha:1)

  private static func fill(_ ctx: CGContext,_ x: Int,_ y: Int,_ w: Int,_ h: Int,_ color: UIColor) {
    ctx.setFillColor(color.cgColor); ctx.fill(CGRect(x:x,y:y,width:w,height:h))
  }
  private static func type(_ text: String,_ size: CGFloat,_ x: Int,_ y: Int,_ w: Int,_ h: Int,
                           _ color: UIColor,_ align: NSTextAlignment = .left) {
    let line = NSMutableParagraphStyle()
    line.alignment = align
    line.lineBreakMode = .byTruncatingTail
    let rect = CGRect(x:x,y:y,width:w,height:h)
    let string = text as NSString
    var font = UIFont.systemFont(ofSize:size,weight:.bold)
    let width = string.size(withAttributes:[.font:font]).width
    if width > rect.width { font = font.withSize(max(size*0.66,size*rect.width/width)) }
    let area = rect.insetBy(dx:0,dy:max(0,(rect.height-font.lineHeight)*0.5))
    string.draw(with:area,options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine],
                attributes:[.font:font,.foregroundColor:color,.paragraphStyle:line],context:nil)
  }
  private static func ink(width: Int,height: Int,draw: (CGContext)->Void) -> UnlitMaterial {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1; format.opaque = true
    let image = UIGraphicsImageRenderer(size:CGSize(width:width,height:height),format:format).image { draw($0.cgContext) }
    var mat = UnlitMaterial(color:board)
    if let cg = image.cgImage, let map = try? TextureResource.generate(from:cg,options:.init(semantic:.color)) {
      mat.color = .init(tint:.white,texture:.init(map))
    }
    return mat
  }

  @discardableResult private static func panel(_ parent: Entity,at atPoint: CourtPoint3D,yaw: Float,
    width: Float,height: Float,material: UnlitMaterial,name: String = "") -> Entity {
    let mount = Entity()
    mount.position = atPoint; mount.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
    let backing = ModelEntity(mesh:.generateBox(size:[width+0.09,height+0.09,0.14]),
                              materials:[SimpleMaterial(color:board,roughness:0.9,isMetallic:false)])
    mount.addChild(backing)
    let face = ModelEntity(mesh:.generatePlane(width:width,height:height),materials:[material])
    face.name = name; face.position.z = 0.075
    face.isEnabled = name.isEmpty
    mount.addChild(face); parent.addChild(mount)
    return mount
  }

  static func build(scenery: Entity, ends: [Entity], venue: TennisVenue) {
    for (end, stand) in ends.enumerated() {
      let top = CourtPoint3D(end == 0 ? -9.8 : 18.0, 9.5, end == 0 ? -17.5 : 41.3)
      let mast = ReplayMeshLines()
      mast.line(top-[0,4.5,0],top+[0,0.32,0],radius:0.035)
      stand.addChild(mast.model(color:.lightGray))
      let flag = Entity()
      flag.name = "wind-flag-" + String(end)
      flag.position = top
      stand.addChild(flag)
      var previous = flag
      for i in 0..<3 {
        let cloth = ReplayMeshLines()
        let h = Float(3-i)*0.105, next = max(0.012,h-0.105)
        let a = CourtPoint3D(0,h,0), b = CourtPoint3D(0.45,next,0)
        let c = CourtPoint3D(0.45,-next,0), d = CourtPoint3D(0,-h,0)
        cloth.panel(a,b,c,d,facing:[0,0,1])
        cloth.panel(d,c,b,a,facing:[0,0,-1])
        let panel = cloth.model(color: i == 1 ? .white : UIColor(red:0.81,green:0.45,blue:0.20,alpha:1))
        panel.name = "fabric-" + String(i)
        panel.position.x = i == 0 ? 0.035 : 0.45
        previous.addChild(panel)
        previous = panel
      }
    }
    let ads: [(String,String,UIColor)] = [
      ("RPSXO","most fun apple watch game",UIColor(red:0.17,green:0.12,blue:0.40,alpha:1)),
      ("Play Judgement,","most addictive family card game",UIColor(red:0.35,green:0.085,blue:0.13,alpha:1)),
      ("SwipeTennis","- revolutionizing tennis coaching",UIColor(red:0.045,green:0.23,blue:0.19,alpha:1)),
      ("DriveHabits:","Best productivity app",UIColor(red:0.09,green:0.20,blue:0.34,alpha:1)),
      ("SantaAgents:","Worlds most helpful personalized agents!",UIColor(red:0.39,green:0.12,blue:0.12,alpha:1))
    ]
    // The stationary face remains fully readable with Reduce Motion. During
    // play the emissive strip covers its lower row and scrolls the same copy.
    let posters = ads.map { brand, copy, tint in
      ink(width: 960, height: 256) { ctx in
        fill(ctx, 0, 0, 960, 256, UIColor(white: 0.055, alpha: 1))
        fill(ctx, 0, 8, 960, 5, tint.withAlphaComponent(0.95))
        type(brand, 92, 20, 15, 920, 127, .white, .center)
        type(copy, 55, 20, 143, 920, 98, .white, .center)
        diodeGrid(ctx, width: 960, height: 256)
      }
    }
    let strips = ads.map { _, copy, tint in scrollingStrip(copy, tint: tint) }
    func adPanel(_ parent: Entity, at point: CourtPoint3D, yaw: Float, width: Float, height: Float, ad: Int, end: Int) {
      let mount = panel(parent, at: point, yaw: yaw, width: width, height: height, material: posters[ad])
      let w = width * 0.96, h = height * 0.40
      var (material, pixelWidth) = strips[ad]
      material.textureCoordinateTransform.scale.x = (w / h) * 96 / pixelWidth
      let strip = ModelEntity(mesh: .generatePlane(width: w, height: h), materials: [material])
      strip.name = "ad-ticker-\(ad)-\(end)"
      strip.position = [0, -height * 0.25, 0.079]
      mount.addChild(strip)
    }
    let chair = crew(.umpire, style:venue.official), judge = crew(.line), attendant = crew(.ball)
    chair.name = "chair-official"
    func place(_ figure: Entity,_ atPoint: CourtPoint3D,_ yaw: Float,_ parent: Entity) {
      let copy = figure.clone(recursive:true)
      copy.position = atPoint; copy.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
      parent.addChild(copy)
    }
    place(chair,[11.10,2.315,11.80],.pi/2,scenery)
    let official = crew(.toss, style:venue.official)
    official.name = "toss-official"
    official.position = [5.42,0,Float(PracticeEngine.net)+0.35]
    official.scale = SIMD3(repeating:MatchCoinToss.officialScale)
    official.orientation = simd_quatf(angle: .pi/2, axis: [0,1,0])
    for side: Float in [-1,1] {
      let shadow = CourtReplayView.shadowStamp(opacity:0.35)
      shadow.position = [side*0.175,0.007,-0.022]
      shadow.scale = [0.24,1,0.40]
      official.addChild(shadow)
    }
    official.isEnabled = false
    scenery.addChild(official)
    for end in 0...1 {
      let sign: Float = end == 0 ? 1 : -1
      let yaw: Float = end == 0 ? 0 : .pi
      let stand = ends[end]
      let base: Float = end == 0 ? 0 : 23.77
      func pos(_ dx: Float,_ y: Float,_ dz: Float) -> CourtPoint3D { [4.115+sign*dx,y,base+sign*dz] }
      panel(stand,at:pos(0,1.42,-9.68),yaw:yaw,width:9.65,height:2.64,material:.init(color:board),name:"match-score-\(end)")
      for (ad,offset) in [(0,Float(-9.94)),(1,Float(9.94))] {
        adPanel(stand,at:pos(offset,1.14,-9.68),yaw:yaw,width:9.42,height:2.09,ad:ad,end:end)
      }
      for (ad,offset) in [(2,Float(-8.3)),(3,Float(8.3))] {
        adPanel(stand,at:pos(offset,0.74,-0.70),yaw:yaw-offset*0.045,width:4.7,height:1.39,ad:ad,end:end)
      }
      panel(stand,at:pos(-10.75*sign,0.73,3.4),yaw:yaw+sign*0.34,width:2.68,height:1.36,material:.init(color:board),name:"ball-radar-\(end)")
      // The radar head sits on a short tripod beside its digital readout.
      let hardware = ReplayMeshLines()
      for i in 0..<3 {
        let a = Float(i)*2 * .pi/3
        hardware.line(pos(-12.52*sign,1.02,3.3),pos(-12.52*sign+0.36*cos(a),0.03,3.3+0.36*sin(a)),radius:0.033)
      }
      hardware.box(center:pos(-12.52*sign,1.09,3.3),size:[0.25,0.21,0.43])
      stand.addChild(hardware.model(color:.darkGray))
      for x: Float in [-5.485,5.485] { place(judge,pos(x,0,-5.6),yaw + .pi,stand) }
      place(attendant,pos(-9.0,0,-5.2),yaw + .pi,stand)
    }
    let sidelineChairs = ReplayMeshLines()
    let seatedJudge = crew(.seatedLine)
    for z: Float in [5.485,18.285] {
      let seat = CourtPoint3D(-4.25,0.51,z)
      sidelineChairs.box(center:seat,size:[0.48,0.065,0.52])
      sidelineChairs.box(center:seat+[-0.22,0.20,0],size:[0.045,0.40,0.52])
      for dx: Float in [-0.19,0.19] { for dz: Float in [-0.21,0.21] {
        sidelineChairs.line(seat+[dx,-0.02,dz],seat+[dx*1.22,-0.50,dz*1.12],radius:0.023)
      } }
      place(seatedJudge,seat+[0,0.035,0],-.pi/2,scenery)
    }
    scenery.addChild(sidelineChairs.model(color:board))
    for sign: Float in [-1,1] {
      let x = 4.115+sign*12.6
      let side = sign > 0 ? 0 : 1
      let z = 11.885 - sign * 5.1
      let yaw = -sign * .pi / 2
      adPanel(scenery,at:[x,0.72,z],yaw:yaw,width:5.85,height:1.36,ad:4,end:side)
      let name = "club-cheer-\(side)"
      let fanBoard = panel(scenery, at: [4.115 + sign * 14.84, 1.86, z], yaw: yaw,
                           width: 13.2, height: 3.6, material: .init(color: board), name: name)
      fanBoard.findEntity(named: name)?.isEnabled = true
      fanBoard.isEnabled = false
      place(attendant,[4.115+sign*8.45,0,11.885+sign*0.55],sign * .pi/2,scenery)
    }
  }

  private static func diodeGrid(_ ctx: CGContext, width: Int, height: Int) {
    ctx.setFillColor(UIColor.black.withAlphaComponent(0.32).cgColor)
    for x in stride(from: 0, to: width, by: 4) { ctx.fill(CGRect(x: x, y: 0, width: 1, height: height)) }
    for y in stride(from: 0, to: height, by: 4) { ctx.fill(CGRect(x: 0, y: y, width: width, height: 1)) }
  }

  private static func scrollingStrip(_ text: String, tint: UIColor) -> (PhysicallyBasedMaterial, Float) {
    let font = UIFont.monospacedSystemFont(ofSize: 65, weight: .semibold)
    let phrase = text as NSString
    let width = Int(ceil((phrase.size(withAttributes: [.font: font]).width + 100) / 4)) * 4
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: 96), format: format).image { renderer in
      let ctx = renderer.cgContext
      fill(ctx, 0, 0, width, 96, .black)
      fill(ctx, 0, 0, width, 96, tint.withAlphaComponent(0.34))
      phrase.draw(at: CGPoint(x: 12, y: (96 - font.lineHeight) / 2),
                  withAttributes: [.font: font, .foregroundColor: UIColor(white: 0.98, alpha: 1)])
      diodeGrid(ctx, width: width, height: 96)
    }
    var material = PhysicallyBasedMaterial()
    material.baseColor = .init(tint: .black)
    if let cg = image.cgImage, let map = try? TextureResource.generate(from: cg, options: .init(semantic: .color)) {
      var sampler = MaterialParameters.Texture.Sampler()
      sampler.modify { $0.sAddressMode = .repeat }
      material.emissiveColor = .init(color: .white, texture: .init(map, sampler: sampler))
      material.emissiveIntensity = 1
    }
    return (material, Float(width))
  }

  private enum Role { case umpire, toss, line, seatedLine, ball }

  /// All uniforms and limbs are built once per role. The chair pose uses
  /// the seat as its origin. Standing and kneeling figures use the sole.
  private static func crew(_ role: Role, style: CourtOfficial = .man) -> Entity {
    let shirt = ReplayMeshLines(), skin = ReplayMeshLines(), pants = ReplayMeshLines(), trim = ReplayMeshLines()
    let tossArm = Entity(), freeArm = Entity()
    let formal = role == .umpire || role == .toss
    let woman = formal && style == .woman
    let seated = role == .umpire || role == .seatedLine, kneeling = role == .ball
    let navy = UIColor(red:0.075,green:0.125,blue:0.225,alpha:1)
    let tone: UIColor = woman ? .init(red:0.68,green:0.47,blue:0.35,alpha:1)
      : formal ? .init(red:0.59,green:0.38,blue:0.26,alpha:1) : .init(red:0.73,green:0.50,blue:0.35,alpha:1)
    let hips: Float = seated ? 0.07 : kneeling ? 0.60 : woman ? 0.855 : 0.88
    let lean: Float = seated ? -0.04 : kneeling ? -0.25 : role == .toss ? -0.07 : -0.15
    let pelvis = CourtPoint3D(0,hips,0)
    if formal {
      shirt.contour(pelvis,rings:[(seated ? -0.025 : -0.105,woman ? 0.171 : 0.178,0.119,0),(0.055,0.168,0.120,0),
        (0.17,woman ? 0.142 : 0.154,0.112,lean*0.35),(0.34,woman ? 0.187 : 0.199,0.126,lean*0.78),
        (0.43,woman ? 0.194 : 0.212,0.116,lean),
        (0.489,0.112,0.079,lean),(0.51,0.073,0.069,lean)],sectors:20)
    } else {
      shirt.contour(pelvis,rings:[(-0.025,0.16,0.12,0),(0.12,0.145,0.11,lean*0.25),
        (0.34,0.195,0.125,lean*0.75),(0.43,0.214,0.12,lean),(0.51,0.08,0.074,lean)])
    }
    let neck = pelvis+[0,0.50,lean]
    skin.line(neck,neck+[0,0.11,0],radius:0.059)
    let face = ReplayMeshLines(), hair = ReplayMeshLines()
    if formal {
      face.contour(.zero,rings:[(0.056,woman ? 0.030 : 0.034,0.049,-0.021),
        (0.078,woman ? 0.050 : 0.062,0.070,-0.016),(0.114,woman ? 0.068 : 0.075,0.083,-0.013),
        (0.148,0.088,0.090,-0.003),(0.177,0.090,0.090,0),
        (0.201,0.088,0.091,0.004),(0.240,0.082,0.085,0.007),(0.273,0.048,0.062,0.013)],sectors:24)
      face.oval([0,0.166,-0.091],radii:[0.012,0.033,0.018])
      face.oval([0,0.143,-0.108],radii:[0.014,0.011,0.015])
      for side: Float in [-1,1] {
        face.oval([side*0.013,0.140,-0.101],radii:[0.009,0.008,0.010])
        face.oval([side*0.086,0.154,0.013],radii:[0.013,0.030,0.020])
      }
    } else {
      face.contour(.zero,rings:[(0.058,0.045,0.065,-0.024),(0.10,0.083,0.085,-0.014),
        (0.19,0.096,0.102,0),(0.248,0.083,0.087,0.006),(0.27,0.047,0.051,0.01)])
      face.oval([0,0.151,-0.10],radii:[0.021,0.028,0.023])
      hair.oval([0,0.228,0.014],radii:[0.104,0.078,0.105])
    }
    if role == .ball || role == .line { hair.oval([0,0.222,-0.067],radii:[0.11,0.018,0.127]) }
    if !formal {
      trim.line(neck+[-0.079,-0.012,0],neck+[0,-0.068,-0.086],radius:0.014)
      trim.line(neck+[0.079,-0.012,0],neck+[0,-0.068,-0.086],radius:0.014)
    }
    for side: Float in [-1,1] {
      let hip = pelvis+[side*0.098,0,0]
      let knee = seated ? hip+[side*0.04,-0.07,-0.37] :
        kneeling ? CourtPoint3D(side*0.17,side < 0 ? 0.095 : 0.38,side < 0 ? 0.14 : -0.34) :
        hip+[side*0.07,-0.40,-0.09]
      let ankle = seated ? knee+[0,-0.395,0.025] : CourtPoint3D(side*0.175,0.09,kneeling ? (side < 0 ? 0.50 : -0.27) : 0.03)
      if formal {
        // Join the trouser leg at the knee with a continuous surface and a tapered hem.
        pants.sleeve([(hip,0.092),(hip+(knee-hip)*0.55,0.083),(knee,0.072),
          (knee+(ankle-knee)*0.56,0.064),(ankle+[0,0.026,0],0.058)])
        trim.oval(ankle+[0,-0.041,-0.055],radii:[0.064,0.046,0.13])
      } else {
        pants.line(hip,knee,radius:0.09); pants.oval(knee,radii:[0.084,0.088,0.085])
        let lower = kneeling ? skin : pants
        lower.line(knee,ankle,radius:kneeling ? 0.056 : 0.066)
        trim.oval(ankle+[0,-0.03,-0.052],radii:[0.069,0.057,0.133])
      }
      let shoulder = pelvis+[side*(woman ? 0.159 : 0.172),0.408,lean]
      let tossing = role == .toss && side > 0
      let elbow = shoulder+[side*0.067,-0.235,tossing ? -0.15 : -0.07]
      let hand = tossing ? elbow+[-0.11,0.045,-0.215] : seated ? knee+[0,0.13,0.06] : kneeling ? elbow+[-side*0.10,-0.22,-0.14] : knee+[0,0.20,-0.03]
      let sleeve = shoulder+(elbow-shoulder)*0.62
      if formal {
        shirt.oval(shoulder,radii:[0.068,0.067,0.072])
        shirt.sleeve([(shoulder+[0,0.018,0],0.070),(shoulder+(elbow-shoulder)*0.55,0.062),(elbow,0.053)])
        shirt.oval(elbow,radii:[0.052,0.052,0.052])
        let forearm = tossing ? tossArm : role == .toss ? freeArm : Entity()
        forearm.name = tossing ? "coin-forearm" : "welcome-forearm"
        forearm.position = elbow
        let grip = role == .toss && !tossing ? CourtPoint3D(-0.035,-0.18,-0.10) : hand-elbow
        dressForearm(forearm,to:grip,palmUp:tossing,coat:navy,tone:tone)
        if tossing {
          let palm = Entity()
          palm.name = "coin-palm"; palm.position = grip+[0,0.023,-0.018]
          forearm.addChild(palm)
        } else if seated { tossArm.addChild(forearm) }
      } else {
        shirt.oval(shoulder,radii:[0.083,0.076,0.081])
        shirt.line(shoulder,sleeve,radius:0.081); skin.line(sleeve,elbow,radius:0.054)
        skin.line(elbow,hand,radius:0.047); skin.oval(hand,radii:[0.042,0.061,0.047])
      }
    }
    let root = Entity()
    if formal {
      root.addChild(tossArm)
      if role == .toss { root.addChild(freeArm) }
      dressJacket(root,pelvis:pelvis,lean:lean)
    }
    root.addChild(shirt.model(color:formal ? navy : kneeling ? .init(red:0.09,green:0.18,blue:0.27,alpha:1) : .init(red:0.46,green:0.70,blue:0.77,alpha:1)))
    root.addChild(pants.model(color:formal ? .init(white:0.20,alpha:1) : .init(red:0.105,green:0.14,blue:0.19,alpha:1)))
    root.addChild(skin.model(color:tone))
    let head = Entity()
    head.name = role == .umpire ? "chair-umpire-head" : "crew-head"
    head.position = neck
    if woman { head.scale = [0.97,0.99,0.97] }
    head.addChild(face.model(color:tone))
    if formal { dressOfficialHair(head,woman:woman) }
    else { head.addChild(hair.model(color:board)) }
    if formal {
      let whites = ReplayMeshLines(), pupils = ReplayMeshLines(), brows = ReplayMeshLines()
      let glints = ReplayMeshLines(), lids = ReplayMeshLines()
      for side: Float in [-1,1] {
        let inner = CourtPoint3D(side*0.020,-0.001,-0.090)
        let center = CourtPoint3D(side*0.037,0,-0.087)
        let outer = CourtPoint3D(side*0.054,0.001,-0.076)
        whites.oval(center,radii:[0.016,0.006,0.0055])
        lids.line(inner,center+[0,0.0055,-0.004],radius:0.0017)
        lids.line(center+[0,0.0055,-0.004],outer,radius:0.0017)
        pupils.oval(center+[0,0,-0.0045],radii:[0.0064,0.0052,0.0023])
        glints.oval(center+[-0.002,0.002,-0.0065],radii:[0.0018,0.0016,0.0012])
        brows.line([side*0.018,0.191,-0.090],[side*0.039,0.197,-0.084],radius:0.0035)
        brows.line([side*0.039,0.197,-0.084],[side*0.057,0.193,-0.073],radius:0.003)
      }
      let eyes = Entity()
      eyes.name = "official-eyes"
      eyes.position.y = 0.177
      eyes.addChild(whites.model(color:.init(white:0.98,alpha:1)))
      eyes.addChild(lids.model(color:.init(red:0.24,green:0.12,blue:0.084,alpha:1)))
      let gaze = Entity()
      gaze.name = "official-gaze"
      gaze.addChild(pupils.model(color:.init(red:0.105,green:0.066,blue:0.051,alpha:1)))
      gaze.addChild(glints.model(color:.white))
      eyes.addChild(gaze)
      head.addChild(eyes)
      let eyebrows = brows.model(color:.init(red:0.17,green:0.098,blue:0.068,alpha:1))
      eyebrows.name = "official-brows"
      head.addChild(eyebrows)
      let lips = ReplayMeshLines()
      for i in 0..<8 {
        func arc(_ index: Int) -> CourtPoint3D {
          let u = Float(index)/4-1
          return [0.025*u,0.008*u*u,-0.002+0.007*u*u]
        }
        lips.line(arc(i),arc(i+1),radius:0.0038)
      }
      let smile = lips.model(color:.init(red:0.33,green:0.145,blue:0.12,alpha:1))
      smile.name = "official-smile"
      smile.position = [0,0.113,-0.095]
      head.addChild(smile)
      let opening = ReplayMeshLines()
      opening.oval(.zero,radii:[0.018,0.009,0.0035])
      let mouth = opening.model(color:.init(red:0.14,green:0.048,blue:0.036,alpha:1))
      mouth.name = "official-mouth"
      mouth.position = [0,0.110,-0.097]
      mouth.scale.y = 0.12
      head.addChild(mouth)
    }
    root.addChild(head)
    root.addChild(trim.model(color:formal ? .init(white:0.085,alpha:1) : .init(white:0.91,alpha:1)))
    return root
  }

  private static func dressOfficialHair(_ head: Entity, woman: Bool) {
    let cap = ReplayMeshLines(), strands = ReplayMeshLines()
    let center = CourtPoint3D(0,0.194,0.010)
    let radius = CourtPoint3D(woman ? 0.100 : 0.098,woman ? 0.108 : 0.110,0.105)
    func lock(_ angle: Float, _ t: Float, lift: Float = 0) -> CourtPoint3D {
      // End each lock at the local hairline. The temples taper into the nape.
      let front = max(0,cos(angle))
      let back = max(0,-cos(angle))
      let part = 0.095*sin(2*angle+0.4)*front
      let edge = 1.50-0.42*front+0.61*back+part
      let theta = max(0.008,edge*t)
      let swept = angle+(woman ? 0.28 : 0.48)*(1-t)*(0.5+0.5*front)
      let direction = CourtPoint3D(sin(theta)*sin(swept),cos(theta),-sin(theta)*cos(swept))
      return center+(radius+SIMD3(repeating:lift))*direction
    }
    let sectors = 36, rings = 12
    for sector in 0..<sectors {
      let angle = 2 * Float.pi * Float(sector)/Float(sectors)
      let next = angle+2 * .pi/Float(sectors)
      for ring in 0..<rings {
        let start = Float(ring)/Float(rings), end = Float(ring+1)/Float(rings)
        let a = lock(angle,start), b = lock(next,start)
        let c = lock(next,end), d = lock(angle,end)
        let normal = simd_normalize(((a+b+c+d)*0.25-center)/radius)
        cap.panel(a,b,c,d,facing:normal)
      }
      let trace = angle+0.057
      for segment in 0..<9 {
        let start = 0.19+Float(segment)*0.086
        strands.line(lock(trace,start,lift:0.0010),lock(trace,start+0.086,lift:0.0010),radius:0.0015)
      }
    }
    if woman {
      let knot = CourtPoint3D(-0.009,0.172,0.110)
      cap.oval(knot,radii:[0.047,0.048,0.043])
      for row in 0..<5 {
        let y = Float(row-2)*0.013
        for segment in 0..<10 {
          func wrap(_ i: Int) -> CourtPoint3D {
            let t = Float(i)*0.23-1.15
            let taper = sqrt(1-y*y/(0.048*0.048))
            return knot+[sin(t)*0.048*taper,y+0.006*sin(t),cos(t)*0.044*taper]
          }
          strands.line(wrap(segment),wrap(segment+1),radius:0.0014)
        }
      }
    }
    head.addChild(cap.model(color:woman ? .init(red:0.105,green:0.062,blue:0.046,alpha:1)
                                      : .init(red:0.089,green:0.057,blue:0.043,alpha:1)))
    head.addChild(strands.model(color:woman ? .init(red:0.168,green:0.101,blue:0.068,alpha:1)
                                          : .init(red:0.139,green:0.088,blue:0.060,alpha:1)))
  }

  private static func dressForearm(_ arm: Entity, to palm: CourtPoint3D, palmUp: Bool, coat: UIColor, tone: UIColor) {
    let sleeve = ReplayMeshLines(), cuff = ReplayMeshLines(), hand = ReplayMeshLines()
    sleeve.sleeve([(.zero,0.051),(palm*0.46,0.048),(palm*0.81,0.040)])
    cuff.line(palm*0.77,palm*0.87,radius:0.040)
    hand.line(palm*0.85,palm,radius:0.031)
    if palmUp {
      hand.oval(palm,radii:[0.038,0.021,0.047],sectors:20,rings:12)
      let thumb: CourtPoint3D = [0.033,0.006,-0.022]
      let thumbMesh = ReplayMeshLines()
      thumbMesh.oval([0,0,-0.012],radii:[0.012,0.014,0.024],sectors:16,rings:10)
      let thumbJoint = thumbMesh.model(color:tone)
      thumbJoint.name = "coin-thumb"
      thumbJoint.position = palm+thumb+[0,0,0.012]
      arm.addChild(thumbJoint)
      for finger in 0..<4 {
        let x = (Float(finger)-1.5)*0.017
        hand.oval(palm+[x,0.003,-0.035],radii:[0.010,0.014,0.027-abs(x)*0.27],sectors:16,rings:10)
      }
    } else {
      hand.oval(palm,radii:[0.037,0.050,0.028])
      hand.oval(palm+[0.028,0.017,-0.016],radii:[0.014,0.014,0.025])
    }
    arm.addChild(sleeve.model(color:coat))
    arm.addChild(cuff.model(color:.init(white:0.91,alpha:1)))
    arm.addChild(hand.model(color:tone))
  }

  private static func dressJacket(_ root: Entity, pelvis: CourtPoint3D, lean: Float) {
    let shirt = ReplayMeshLines(), collarPoints = ReplayMeshLines(), lapels = ReplayMeshLines()
    let details = ReplayMeshLines(), crest = ReplayMeshLines()
    let forward = CourtPoint3D(0,0,-1)
    func chest(_ x: Float,_ y: Float,_ depth: Float) -> CourtPoint3D { pelvis+[x,y,lean-depth] }
    let collarLeft = chest(-0.069,0.50,0.085), collarRight = chest(0.069,0.50,0.085)
    let upperLeft = chest(-0.056,0.431,0.126), upperRight = chest(0.056,0.431,0.126)
    let lowerLeft = chest(-0.034,0.34,0.127), lowerRight = chest(0.034,0.34,0.127)
    shirt.panel(collarLeft,collarRight,upperRight,upperLeft,facing:forward)
    shirt.panel(upperLeft,upperRight,lowerRight,lowerLeft,facing:forward)
    shirt.panel(lowerLeft,lowerRight,chest(0.015,0.255,0.113),chest(-0.015,0.255,0.113),facing:forward)
    for sign: Float in [-1,1] {
      let collar = chest(sign*0.062,0.50,0.090)
      let notch = chest(sign*0.098,0.434,0.120)
      let bottom = chest(sign*0.015,0.238,0.113)
      collarPoints.panel(chest(sign*0.049,0.50,0.091),chest(sign*0.026,0.463,0.116),
                         chest(sign*0.039,0.432,0.131),chest(sign*0.064,0.467,0.108),facing:forward)
      lapels.panel(collar,notch,chest(sign*0.079,0.401,0.129),bottom,facing:forward)
      lapels.panel(notch,chest(sign*0.117,0.407,0.116),chest(sign*0.101,0.378,0.124),bottom,facing:forward)
      details.line(chest(sign*0.079,0.098,0.083),chest(sign*0.135,0.105,0.063),radius:0.005)
    }
    for height: Float in [0.12,0.21] {
      details.oval(chest(0.006,height,0.109),radii:[0.008,0.008,0.004])
    }
    let badge = chest(0.136,0.345,0.104)
    crest.panel(badge+[-0.021,0.019,0],badge+[0.021,0.019,0],badge+[0.016,-0.008,0],
                badge+[-0.016,-0.008,0],facing:forward)
    crest.panel(badge+[-0.016,-0.008,0],badge+[0.016,-0.008,0],badge+[0.005,-0.021,0],
                badge+[-0.005,-0.021,0],facing:forward)
    root.addChild(shirt.model(color:.init(white:0.94,alpha:1)))
    root.addChild(collarPoints.model(color:.init(white:0.81,alpha:1)))
    root.addChild(lapels.model(color:.init(red:0.112,green:0.169,blue:0.278,alpha:1)))
    root.addChild(details.model(color:.init(red:0.14,green:0.19,blue:0.27,alpha:1)))
    root.addChild(crest.model(color:.init(red:0.75,green:0.65,blue:0.41,alpha:1)))
  }
}
