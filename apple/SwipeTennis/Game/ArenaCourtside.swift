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
  private var umpireHead, chairBody, upperArm, lowerArm, chairEyes, chairSmile: Entity?
  private var seated, standing: Entity?
  private var portrait: OfficialPortrait?
  private var tossHead: Entity?
  private var woman = false
  private var reaching = false
  private var lastTrack: TimeInterval?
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

  // The cached stadium is independent of the draw. Build just one
  // standing and seated pair for this session, outside the render loop.
  func installOfficial(_ choice: MatchOfficial, model: AthleteModel, in court: Entity) {
    standing?.removeFromParent()
    seated?.removeFromParent()
    woman = choice.voice == .woman
    portrait = OfficialPortrait(model,coat:Self.coat(blue:choice.uniform == .blueShirt))
    let complexion = portrait == nil ? nil : AvatarWardrobe.tour(model).skinTone.tint
    standing = nil
    let tailored = portrait?.arms != nil
    let chair = Self.crew(.umpire,choice:choice,complexion:complexion,tailored:tailored)
    chair.name = "chair-official"
    chair.position = MatchHandshake.chair
    chair.orientation = simd_quatf(angle:.pi/2,axis:[0,1,0])
    court.addChild(chair)
    seated = chair
    chairBody = chair.findEntity(named:"chair-body")
    upperArm = chair.findEntity(named:"chair-upper")
    lowerArm = chair.findEntity(named:"chair-lower")
    umpireHead = chair.findEntity(named:"chair-umpire-head")
    chairEyes = chair.findEntity(named:"official-eyes")
    chairSmile = chair.findEntity(named:"official-smile")
    reaching = true
    headYaw = 0
    lastTrack = nil
    present(nil,time:0,reduceMotion:true)
    let official = Self.crew(.toss,choice:choice,complexion:complexion,tailored:tailored)
    tossHead = official.findEntity(named:"crew-head")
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
    court.addChild(official)
    standing = official
  }

  func tossHands(coin: simd_quatf, welcome: simd_quatf, snap: Float) {
    guard let arms = portrait?.arms, let standing else { return }
    arms.apply(left:OfficialFit.tossArm(right:false,woman:woman,rotation:welcome,snap:0),
               right:OfficialFit.tossArm(right:true,woman:woman,rotation:coin,snap:snap),to:standing)
    reaching = true
  }

  func tossExpression(blink:Float, speech:Float, smile:Float, look:Float) {
    guard let portrait, let tossHead else { return }
    if portrait.entity.parent !== tossHead { tossHead.addChild(portrait.entity) }
    portrait.express(blink:blink,speech:speech,smile:smile,look:look)
  }

  func present(_ greeting: MatchHandshake.ChairGreeting?, time: Double, reduceMotion: Bool) {
    if reaching || greeting != nil {
      let pose = MatchHandshake.chairPose(greeting,woman:woman)
      if let seated, standing?.isEnabled != true {
        portrait?.arms?.apply(left:pose.left,right:pose.right,to:seated)
      }
      let pivot = CourtPoint3D(0,0.07,0)
      chairBody?.orientation = pose.lean
      chairBody?.position = pivot-pose.lean.act(pivot)
      func align(_ part: Entity?, from start: CourtPoint3D, to end: CourtPoint3D, length: Float) {
        let ray = end-start
        part?.position = start
        part?.orientation = simd_quatf(from:[0,-1,0],to:simd_normalize(ray))
        part?.scale.y = simd_length(ray)/length
      }
      align(upperArm,from:pose.shoulder,to:pose.elbow,length:0.285)
      align(lowerArm,from:pose.elbow,to:pose.palm,length:0.31)
      chairSmile?.scale.y = 1+0.62*pose.smile
      umpireHead?.orientation = simd_quatf(angle:pose.look,axis:[0,1,0])*simd_quatf(angle:pose.pitch-0.12,axis:[1,0,0])
      reaching = greeting != nil || standing?.isEnabled == true
      headYaw = 0
    } else {
      umpireHead?.orientation = simd_quatf(angle:headYaw,axis:[0,1,0])*simd_quatf(angle:-0.12,axis:[1,0,0])
    }
    let blink = reduceMotion ? 0 : max(0,1-abs(time.truncatingRemainder(dividingBy:3.73)-1.48)/0.092)
    chairEyes?.scale.y = 1-0.93*Float(blink)
    if let portrait, let umpireHead, standing?.isEnabled != true {
      if portrait.entity.parent !== umpireHead { umpireHead.addChild(portrait.entity) }
      let reach = greeting?.reach ?? 0
      portrait.express(blink:Float(blink),speech:0,smile:0.09+0.83*reach,look:-0.64*reach)
    }
  }

  func update(_ game: PracticeEngine, reduceMotion: Bool) {
    // Follow the ball without snapping between five-degree increments.
    let now = ProcessInfo.processInfo.systemUptime
    let dt = min(0.08,max(0,now-(lastTrack ?? now)))
    lastTrack = now
    let target = Float(atan2(game.ball.y-PracticeEngine.net,11.10-game.ball.x))
    let difference = min(0.92,max(-0.92,target))-headYaw
    headYaw = reduceMotion ? 0 : headYaw+difference*Float(1-exp(-dt*7))
    present(nil,time:now,reduceMotion:reduceMotion)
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
          Self.type(event+"  ·  "+game.settings.venueLabel.uppercased(),28,18,8,578,38,.white)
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
    let posters = ads.enumerated().map { index, ad in
      ink(width:960,height:256) { ctx in
        artwork(ctx,index:index,tint:ad.2)
        type(ad.0,94,268,19,668,128,.white,.left)
        type(ad.1,46,270,151,660,83,.white,.left)
        diodeGrid(ctx,width:960,height:256)
      }
    }
    let strips = ads.map { _, copy, tint in scrollingStrip(copy, tint: tint) }
    func adPanel(_ parent: Entity, at point: CourtPoint3D, yaw: Float, width: Float, height: Float, ad: Int, end: Int) {
      let mount = panel(parent, at: point, yaw: yaw, width: width, height: height, material: posters[ad])
      let w = width * 0.71, h = height * 0.36
      var (material, pixelWidth) = strips[ad]
      material.textureCoordinateTransform.scale.x = (w / h) * 96 / pixelWidth
      let strip = ModelEntity(mesh: .generatePlane(width: w, height: h), materials: [material])
      strip.name = "ad-ticker-\(ad)-\(end)"
      strip.position = [width * 0.125, -height * 0.25, 0.079]
      mount.addChild(strip)
    }
    let judge = crew(.line), attendant = crew(.ball)
    func place(_ figure: Entity,_ atPoint: CourtPoint3D,_ yaw: Float,_ parent: Entity) {
      let copy = figure.clone(recursive:true)
      copy.position = atPoint; copy.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
      parent.addChild(copy)
    }
    for end in 0...1 {
      let sign: Float = end == 0 ? 1 : -1
      let yaw: Float = end == 0 ? 0 : .pi
      let stand = ends[end]
      let base: Float = end == 0 ? 0 : 23.77
      func pos(_ dx: Float,_ y: Float,_ dz: Float) -> CourtPoint3D { [4.115+sign*dx,y,base+sign*dz] }
      panel(stand,at:pos(0,1.42,-CourtRunoff.rearBoard),yaw:yaw,width:9.65,height:2.64,material:.init(color:board),name:"match-score-\(end)")
      for (ad,offset) in [(0,Float(-9.94)),(1,Float(9.94))] {
        adPanel(stand,at:pos(offset,1.14,-CourtRunoff.rearBoard),yaw:yaw,width:9.42,height:2.09,ad:ad,end:end)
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

  private static let ads: [(String,String,UIColor)] = [
    ("RPSXO","Play on your Apple Watch",UIColor(red:0.27,green:0.14,blue:0.64,alpha:1)),
    ("Play Judgement","Family card night",UIColor(red:0.59,green:0.075,blue:0.18,alpha:1)),
    ("SwipeTennis","Your courtside coach",UIColor(red:0.025,green:0.37,blue:0.27,alpha:1)),
    ("DriveHabits","Build a daily routine",UIColor(red:0.06,green:0.27,blue:0.57,alpha:1)),
    ("SantaAgents","Your personal assistants",UIColor(red:0.61,green:0.11,blue:0.095,alpha:1))
  ]

  // Original artwork baked into the existing poster texture. Keep the
  // illustration outside the ticker so it stays visible throughout play.
  private static func artwork(_ c: CGContext,index: Int,tint: UIColor) {
    let paper = UIColor(white:0.98,alpha:1)
    let ink = UIColor(red:0.035,green:0.065,blue:0.115,alpha:1)
    let gold = UIColor(red:1,green:0.79,blue:0.25,alpha:1)
    let mint = UIColor(red:0.32,green:0.97,blue:0.82,alpha:1)
    let colors = [tint.cgColor,ink.cgColor] as CFArray
    if let g = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors,locations:nil) {
      c.drawLinearGradient(g,start:.zero,end:CGPoint(x:940,y:240),options:[.drawsAfterEndLocation])
    }
    c.saveGState()
    c.translateBy(x:130,y:128)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat,_ color:UIColor) {
      c.setFillColor(color.cgColor)
      c.addPath(CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil))
      c.fillPath()
    }
    func line(_ points:[CGPoint],_ width:CGFloat,_ color:UIColor) {
      c.setStrokeColor(color.cgColor)
      c.setLineWidth(width)
      c.addLines(between:points)
      c.strokePath()
    }
    func ring(_ x:CGFloat,_ y:CGFloat,_ radius:CGFloat,_ width:CGFloat,_ color:UIColor) {
      c.setStrokeColor(color.cgColor)
      c.setLineWidth(width)
      c.strokeEllipse(in:CGRect(x:x-radius,y:y-radius,width:2*radius,height:2*radius))
    }
    ring(0,0,140,38,paper.withAlphaComponent(0.065))
    ring(0,0,108,2,paper.withAlphaComponent(0.29))
    switch index {
    case 0:
      c.rotate(by:-0.23)
      rect(-43,-127,86,254,26,mint)
      rect(71,-32,15,32,7,paper)
      rect(-77,-82,154,164,39,paper)
      rect(-70,-75,140,150,34,ink)
      for i in [-1,1] {
        let x = CGFloat(i)*29
        ring(x,x,17,9,mint)
        for j in [-1,1] {
          let d = CGFloat(j)*14
          line([CGPoint(x:x-14,y:-x-d),CGPoint(x:x+14,y:-x+d)],9,gold)
        }
      }
    case 1:
      for i in [-1,0,1] {
        c.saveGState()
        c.translateBy(x:0,y:65)
        c.rotate(by:CGFloat(i)*0.46)
        rect(-57,-149,114,159,13,ink)
        rect(-53,-145,106,151,10,i == 1 ? paper : gold)
        let color = i == 1 ? tint : ink
        for y: CGFloat in [-121,-69,-17] {
          let x: CGFloat = y == -121 ? -33 : y == -17 ? 33 : 0
          let r: CGFloat = x == 0 ? 19 : 7
          c.setFillColor(color.cgColor)
          c.addLines(between:[CGPoint(x:x,y:y-r*1.5),CGPoint(x:x+r,y:y),
                              CGPoint(x:x,y:y+r*1.5),CGPoint(x:x-r,y:y)])
          c.fillPath()
        }
        c.restoreGState()
      }
    case 2:
      c.rotate(by:-0.56)
      let ball = CGRect(x:-88,y:-88,width:176,height:176)
      c.setFillColor(UIColor(red:0.82,green:0.98,blue:0.16,alpha:1).cgColor)
      c.fillEllipse(in:ball)
      c.addEllipse(in:ball)
      c.clip()
      for x:CGFloat in [-118,118] { ring(x,0,83,11,paper) }
    case 3:
      for i in 0..<3 {
        let d = CGFloat(i)*24
        rect(-88+d,-90+d,128,128,28,[tint,mint,paper][i])
      }
      line([CGPoint(x:-10,y:20),CGPoint(x:13,y:45),CGPoint(x:60,y:-5)],14,tint)
    default:
      rect(-89,-61,178,132,44,paper)
      rect(-69,-34,138,83,29,ink)
      for x:CGFloat in [-29,29] { rect(x-9,-12,18,35,9,mint) }
      line([CGPoint(x:-52,y:-60),CGPoint(x:3,y:-89),CGPoint(x:63,y:-67)],24,gold)
      rect(50,-86,36,36,18,paper)
    }
    c.restoreGState()
  }

  private static func diodeGrid(_ ctx: CGContext, width: Int, height: Int) {
    ctx.setFillColor(UIColor.black.withAlphaComponent(0.21).cgColor)
    for x in stride(from: 0, to: width, by: 4) { ctx.fill(CGRect(x: x, y: 0, width: 1, height: height)) }
    for y in stride(from: 0, to: height, by: 4) { ctx.fill(CGRect(x: 0, y: y, width: width, height: 1)) }
  }

  private static func scrollingStrip(_ text: String, tint: UIColor) -> (PhysicallyBasedMaterial, Float) {
    let font = UIFont.systemFont(ofSize: 55, weight: .semibold)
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

  private static func coat(blue: Bool) -> UIColor {
    blue ? UIColor(red:0.36,green:0.62,blue:0.82,alpha:1)
         : UIColor(red:0.075,green:0.125,blue:0.225,alpha:1)
  }

  /// All uniforms and limbs are built once per role. The chair pose uses
  /// the seat as its origin. Standing and kneeling figures use the sole.
  private static func crew(_ role: Role, choice: MatchOfficial? = nil, complexion: UIColor? = nil, tailored: Bool = false) -> Entity {
    let shirt = ReplayMeshLines(), skin = ReplayMeshLines(), pants = ReplayMeshLines(), trim = ReplayMeshLines()
    let tossArm = Entity(), freeArm = Entity()
    let formal = role == .umpire || role == .toss
    let woman = formal && choice?.voice == .woman
    let braid = choice?.person == .womanWithBraid
    let blue = choice?.uniform == .blueShirt
    let seated = role == .umpire || role == .seatedLine, kneeling = role == .ball
    let navy = coat(blue:blue)
    let tone: UIColor = complexion ?? (braid ? .init(red:0.48,green:0.29,blue:0.20,alpha:1) : woman ? .init(red:0.68,green:0.47,blue:0.35,alpha:1)
      : formal ? .init(red:0.59,green:0.38,blue:0.26,alpha:1) : .init(red:0.73,green:0.50,blue:0.35,alpha:1))
    let hips: Float = seated ? 0.07 : kneeling ? 0.60 : woman ? 0.855 : 0.88
    let lean: Float = seated ? -0.04 : kneeling ? -0.25 : role == .toss ? -0.07 : -0.15
    let pelvis = CourtPoint3D(0,hips,0)
    if formal {
      pants.contour(pelvis,rings:[(-0.080,0.110,0.076,0),(-0.061,0.155,0.109,0),
        (-0.026,0.161,0.111,0),(0.026,0.156,0.104,0),(0.064,0.146,0.092,0)],sectors:24)
      shirt.contour(pelvis,rings:[(seated ? -0.025 : blue ? -0.043 : -0.105,woman ? 0.194 : 0.206,0.137,0),
        (0.023,0.171,0.125,0),(0.052,0.168,0.118,lean*0.09),(0.064,0.169,0.122,lean*0.12),
        (0.17,woman ? 0.146 : 0.159,0.112,lean*0.35),(0.25,woman ? 0.163 : 0.18,0.116,lean*0.55),
        (0.34,woman ? 0.18 : 0.199,0.125,lean*0.78),(0.404,woman ? 0.194 : 0.212,0.118,lean*0.92),
        (0.44,woman ? 0.186 : 0.204,0.108,lean),(0.466,0.157,0.098,lean),
        (0.489,0.112,0.079,lean),(0.51,0.073,0.069,lean)],sectors:28)
    } else {
      shirt.contour(pelvis,rings:[(-0.025,0.16,0.12,0),(0.12,0.145,0.11,lean*0.25),
        (0.34,0.195,0.125,lean*0.75),(0.43,0.214,0.12,lean),(0.51,0.08,0.074,lean)])
    }
    let neck = pelvis+[0,0.50,lean]
    if complexion != nil {
      skin.contour(neck,rings:[(-0.035,0.074,0.064,0),(0,0.061,0.059,0.001),
        (0.035,0.054,0.055,0),(0.068,0.049,0.047,-0.006)],sectors:24)
    } else { skin.line(neck,neck+[0,0.11,0],radius:0.059) }
    let face = ReplayMeshLines(), hair = ReplayMeshLines()
    if formal && complexion == nil {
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
    } else if !formal {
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
        let leg = OfficialFit.leg(right:side > 0,seated:seated,woman:woman)
        pants.sleeve(leg.trousers(woman:woman))
        trim.dressShoe(leg)
      } else {
        pants.line(hip,knee,radius:0.09); pants.oval(knee,radii:[0.084,0.088,0.085])
        let lower = kneeling ? skin : pants
        lower.line(knee,ankle,radius:kneeling ? 0.056 : 0.066)
        trim.oval(ankle+[0,-0.03,-0.052],radii:[0.069,0.057,0.133])
      }
      let shoulder = pelvis+[side*(woman ? 0.159 : 0.172),0.408,lean]
      if tailored {
        // Keep the coin's flight and catch attached to the animated palm.
        // The visible arm and thumb are on the player skin.
        if role == .toss {
          let right = side > 0
          let pose = OfficialFit.tossArm(right:right,woman:woman,rotation:simd_quatf(angle:0,axis:[1,0,0]),snap:0)
          let arm = right ? tossArm : freeArm
          arm.name = right ? "coin-forearm" : "welcome-forearm"
          arm.position = pose.elbow
          if right {
            let coin = Entity()
            coin.name = "coin-palm"
            coin.position = pose.palm-pose.elbow+[0,0.021,0]
            arm.addChild(coin)
          }
        }
        continue
      }
      if role == .umpire && side > 0 { continue }
      let tossing = role == .toss && side > 0
      let elbow = shoulder+[side*0.067,-0.235,tossing ? -0.15 : -0.07]
      let hand = tossing ? elbow+[-0.11,0.045,-0.215] : seated ? knee+[0,0.13,0.06] : kneeling ? elbow+[-side*0.10,-0.22,-0.14] : knee+[0,0.20,-0.03]
      let sleeve = shoulder+(elbow-shoulder)*0.62
      if formal {
        shirt.oval(shoulder,radii:[0.068,0.067,0.080],sectors:16,rings:10)
        let span = elbow-shoulder
        shirt.sleeve([(shoulder,0.068),(shoulder+span*0.32,0.070),(shoulder+span*0.65,0.061),
                      (shoulder+span*0.80,0.055),(shoulder+span*0.86,0.058),(elbow,0.053)])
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
    let figure = Entity()
    let root = Entity()
    figure.addChild(root)
    if role == .umpire {
      root.name = "chair-body"
    }
    if role == .umpire && !tailored {
      let upper = ReplayMeshLines()
      upper.oval(.zero,radii:[0.069,0.066,0.069],sectors:14,rings:8)
      upper.sleeve([(.zero,0.068),([0,-0.15,0],0.061),([0,-0.285,0],0.051)])
      upper.oval([0,-0.285,0],radii:[0.052,0.052,0.052],sectors:12,rings:6)
      let arm = upper.model(color:navy)
      arm.name = "chair-upper"
      figure.addChild(arm)
      let lower = Entity()
      lower.name = "chair-lower"
      dressForearm(lower,to:[0,-0.31,0],palmUp:false,coat:navy,tone:tone)
      figure.addChild(lower)
    }
    if formal {
      root.addChild(tossArm)
      if role == .toss { root.addChild(freeArm) }
      dressJacket(root,pelvis:pelvis,lean:lean,blue:blue)
    }
    root.addChild(shirt.model(color:formal ? navy : kneeling ? .init(red:0.09,green:0.18,blue:0.27,alpha:1) : .init(red:0.46,green:0.70,blue:0.77,alpha:1)))
    figure.addChild(pants.model(color:formal ? .init(white:0.20,alpha:1) : .init(red:0.105,green:0.14,blue:0.19,alpha:1)))
    root.addChild(skin.model(color:tone))
    let head = Entity()
    head.name = role == .umpire ? "chair-umpire-head" : "crew-head"
    head.position = complexion == nil ? neck : neck+[0,0.046,0.004]
    if complexion != nil {
      // Empty pivots are shared by the two body poses. One skinned
      // head changes parent when the toss finishes.
      root.addChild(head)
      figure.addChild(trim.model(color:.init(white:0.085,alpha:1)))
      return figure
    }
    if woman { head.scale = [0.97,0.99,0.97] }
    head.addChild(face.model(color:tone))
    if formal { dressOfficialHair(head,woman:woman,braid:braid) }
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
    figure.addChild(trim.model(color:formal ? .init(white:0.085,alpha:1) : .init(white:0.91,alpha:1)))
    return figure
  }

  private static func dressOfficialHair(_ head: Entity, woman: Bool, braid: Bool) {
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
    if braid {
      // Low, tapered plait with alternating locks behind the collar.
      for i in 0..<8 {
        let t = Float(i)/7
        let center = CourtPoint3D(i%2 == 0 ? -0.008 : 0.008,0.18-0.22*t,0.099+0.046*sin(t*1.72))
        let r: Float = 0.037-0.021*t
        cap.oval(center,radii:[r,0.037,r],sectors:14,rings:8)
        strands.line(center+[0,r*0.52,r],center+[0.012,-r*0.5,r*0.88],radius:0.002)
      }
    } else if woman {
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
      // Continue the forearm direction through the wrist. The four
      // fingertips curl toward the palm with staggered lengths.
      let axis = simd_normalize(palm)
      let across = simd_normalize(simd_cross(axis,CourtPoint3D(0,0,1)))
      let inward = simd_cross(axis,across)
      hand.oval(palm,radii:[0.036,0.045,0.028],sectors:14,rings:8)
      hand.oval(palm+across*0.027+inward*0.014,radii:[0.014,0.029,0.016])
      for finger in 0..<4 {
        let lateral = (Float(finger)-1.5)*0.015
        let start = palm+axis*0.019+across*lateral
        let length: Float = [0.040,0.048,0.045,0.034][finger]
        let bend = start+axis*(length*0.63)+inward*0.005
        let tip = start+axis*length+inward*0.021
        hand.sleeve([(start,0.010),(bend,0.008),(tip,0.0068)])
        hand.oval(tip,radii:[0.0068,0.0068,0.0068])
      }
    }
    arm.addChild(sleeve.model(color:coat))
    arm.addChild(cuff.model(color:.init(white:0.91,alpha:1)))
    arm.addChild(hand.model(color:tone))
  }

  private static func dressJacket(_ root: Entity, pelvis: CourtPoint3D, lean: Float, blue: Bool) {
    let shirt = ReplayMeshLines(), collarPoints = ReplayMeshLines(), lapels = ReplayMeshLines()
    let details = ReplayMeshLines(), crest = ReplayMeshLines()
    let forward = CourtPoint3D(0,0,-1)
    func chest(_ x: Float,_ y: Float,_ depth: Float) -> CourtPoint3D { pelvis+[x,y,lean-depth] }
    // Follow the shoulder slope to keep the points seated against the
    // shirt in profile. The back of the collar wraps around the neck.
    collarPoints.contour(pelvis,rings:[(0.495,0.096,0.081,lean),
      (0.509,0.081,0.074,lean),(0.528,0.072,0.065,lean)],sectors:28)
    let collarLeft = chest(-0.055,0.50,0.080), collarRight = chest(0.055,0.50,0.080)
    let upperLeft = chest(-0.056,0.431,0.126), upperRight = chest(0.056,0.431,0.126)
    let lowerLeft = chest(-0.034,0.34,0.127), lowerRight = chest(0.034,0.34,0.127)
    shirt.panel(collarLeft,collarRight,upperRight,upperLeft,facing:forward)
    shirt.panel(upperLeft,upperRight,lowerRight,lowerLeft,facing:forward)
    shirt.panel(lowerLeft,lowerRight,chest(0.015,0.255,0.113),chest(-0.015,0.255,0.113),facing:forward)
    for sign: Float in [-1,1] {
      let collar = chest(sign*0.062,0.50,0.090)
      let notch = chest(sign*0.098,0.434,0.120)
      let bottom = chest(sign*0.015,0.238,0.113)
      let tip = chest(sign*0.060,0.433,0.115)
      let seam = chest(sign*0.016,0.488,0.096)
      let outer = chest(sign*0.088,0.482,0.073)
      collarPoints.panel(chest(sign*0.044,0.526,0.055),seam,tip,outer,facing:forward)
      collarPoints.panel(tip,outer,chest(sign*0.088,0.481,0.047),chest(sign*0.060,0.435,0.097),facing:forward)
      lapels.panel(collar,notch,chest(sign*0.079,0.401,0.129),bottom,facing:forward)
      lapels.panel(notch,chest(sign*0.117,0.407,0.116),chest(sign*0.101,0.378,0.124),bottom,facing:forward)
      if !blue {
        let inset = lean*0.22
        details.line(pelvis+[sign*0.072,0.098,inset-0.105],
                     pelvis+[sign*0.13,0.105,inset-0.067],radius:0.0035)
      }
    }
    for height: Float in [0.12,0.21] {
      details.oval(chest(0.006,height,0.109),radii:[0.008,0.008,0.004])
    }
    let badge = chest(0.136,0.345,0.104)
    crest.panel(badge+[-0.021,0.019,0],badge+[0.021,0.019,0],badge+[0.016,-0.008,0],
                badge+[-0.016,-0.008,0],facing:forward)
    crest.panel(badge+[-0.016,-0.008,0],badge+[0.016,-0.008,0],badge+[0.005,-0.021,0],
                badge+[-0.005,-0.021,0],facing:forward)
    if blue {
      let placket = ReplayMeshLines()
      let seam = [chest(0,0.477,0.091),
                  pelvis+[0,0.404,lean*0.92-0.119],pelvis+[0,0.34,lean*0.78-0.126],
                  pelvis+[0,0.25,lean*0.55-0.117],pelvis+[0,0.17,lean*0.35-0.113],
                  pelvis+[0,0.064,lean*0.12-0.123],pelvis+[0,0.023,-0.126]]
      for (a,b) in zip(seam,seam.dropFirst()) { placket.line(a,b,radius:0.004) }
      for dot in seam.dropFirst().dropLast() { placket.oval(dot,radii:[0.005,0.005,0.006]) }
      root.addChild(placket.model(color:.init(red:0.76,green:0.88,blue:0.97,alpha:1)))
    } else {
      root.addChild(shirt.model(color:.init(white:0.94,alpha:1)))
    }
    let facing = blue ? UIColor(red:0.42,green:0.68,blue:0.86,alpha:1) : .init(white:0.90,alpha:1)
    root.addChild(collarPoints.model(color:facing))
    if !blue { root.addChild(lapels.model(color:.init(red:0.112,green:0.169,blue:0.278,alpha:1))) }
    if !blue { root.addChild(details.model(color:.init(red:0.14,green:0.19,blue:0.27,alpha:1))) }
    root.addChild(crest.model(color:.init(red:0.75,green:0.65,blue:0.41,alpha:1)))
  }
}
