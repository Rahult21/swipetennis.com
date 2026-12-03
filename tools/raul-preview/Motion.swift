private typealias V3 = SIMD3<Float>
private typealias Q = simd_quatf
private let files = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
private func note(_ s:String) {
  let url=files.appendingPathComponent("report.txt")
  let t=(try? String(contentsOf:url,encoding:.utf8)) ?? ""
  try? (t+s+"\n").write(to:url,atomically:true,encoding:.utf8)
}
private func norm3(_ v:V3)->V3 { simd_length(v)>0.0001 ? simd_normalize(v) : [0,1,0] }
private func basis(_ x:V3,_ y:V3)->Q {
  let u=norm3(x),w=norm3(simd_cross(u,y))
  return Q(simd_float3x3(columns:(u,simd_cross(w,u),w)))
}
@MainActor private final class RaulDriver {
 let root:Entity
 var stats=""
 var nodes=[ModelEntity]()
 var indices=[[Int]]()
 var shadows=[ModelEntity]()
 let names=["root","pelvis","spine","chest","neck","head","clavicleR","upperArmR","forearmR","handR","thighR","shinR","footR","toeR","clavicleL","upperArmL","forearmL","handL","thighL","shinL","footL","toeL","shortsR","shortsL","racket"]
 var bind=[V3](repeating:.zero,count:25)
 init(_ sceneRoot:Entity) {
  root=try! Entity.load(contentsOf:Bundle.main.url(forResource:"Raul",withExtension:"usdz")!)
  sceneRoot.addChild(root)
  func visit(_ e:Entity) {
   if let m=e as? ModelEntity,!m.jointNames.isEmpty {
    if nodes.isEmpty {note("joints \(m.jointNames) \(m.jointTransforms.map{$0.translation})")}
    let ids=m.jointNames.map{names.firstIndex(of:String($0.split(separator:"/").last!))!}
    for (j,i) in ids.enumerated(){bind[i]=m.jointTransforms[j].translation}
    nodes.append(m); indices.append(ids)
   }
   for child in e.children {visit(child)}
  }
  visit(root); note("nodes \(nodes.count), bounds \(root.visualBounds(relativeTo:root))")
  for _ in 0..<2 { let stamp=CourtReplayView.shadowStamp();sceneRoot.addChild(stamp);shadows.append(stamp) }
 }
 func apply(_ p:AthletePose, legs:[SolvedLeg]) {
  stats=""
  let original=(p[.rightHip]+p[.leftHip])*0.5
  let hip=(legs[0].hip+legs[1].hip)*0.5
  let shift=hip-original
  let shoulders=(p[.leftShoulder]+p[.rightShoulder])*0.5+shift
  let up=norm3(shoulders-hip)
  let pelvis=basis(p[.leftHip]-p[.rightHip],[0,1,0])
  let torso=basis(p[.leftShoulder]-p[.rightShoulder],up)
  let neutral=Q(angle:.pi,axis:[0,1,0])
  var t=[Transform](repeating:Transform(),count:25)
  func put(_ i:Int,_ pos:V3,_ rot:Q) {t[i]=Transform(scale:.one,rotation:rot,translation:pos-hip)}
  func aim(_ i:Int,_ j:Int,_ start:V3,_ end:V3,_ frame:Q)->Q {
   Q(from:norm3(frame.act(bind[j]-bind[i])),to:norm3(end-start))*frame
  }
  root.position=hip
  put(1,hip,pelvis)
  put(2,hip+(shoulders-hip)*0.32,simd_slerp(pelvis,torso,0.32))
  put(3,shoulders-up*0.14,torso)
  let headRot=Q(angle:-p.gaze.x,axis:[0,1,0])*neutral*Q(angle:-p.gaze.y*0.66,axis:[1,0,0])
  let neck=shoulders+simd_slerp(torso,headRot,0.40).act([0,0.078,0])
  let headBase=neck+norm3(up+V3(0,1.5,0))*0.078
  put(4,neck,simd_slerp(torso,headRot,0.65));put(5,headBase,headRot)
  for side in 0...1 {
   let right=side==0, i=right ? 6:14
   let shoulder=shoulders+torso.act(right ? [-0.194,0,0] : [0.194,0,0])
   let elbow=(right ? p[.rightElbow]:p[.leftElbow])+shift*0.5
   let hand=right ? p[.grip]:p[.leftHand]
   let arm=aim(i+1,i+2,shoulder,elbow,torso)
   let sleeve=simd_slerp(torso,arm,0.52)
   let lower=aim(i+2,i+3,elbow,hand,arm)
   let wrist=hand-lower.act(right ? (bind[24]-bind[9]) : V3(0,-0.065,0.015))
   put(i,shoulder+sleeve.act(bind[i]-bind[i+1]),sleeve)
   put(i+1,shoulder,arm);put(i+2,elbow,lower);put(i+3,wrist,lower)
   let leg=legs[side]
   let socket=leg.hip, knee=leg.knee
   // Raul faces +Z at bind and has a splayed stance. Undo that toe-out
   // before applying the game's planted heading and heel roll.
   let toe=bind[i+7]-bind[i+6]
   let foot=leg.rotation*Q(angle:.pi-atan2(toe.x,toe.z),axis:[0,1,0])
   var ankle=leg.ankle
   let contact=leg.rotation.act([0,-0.089,-0.174])
   let heel=leg.rotation.act([0,-0.089,0.087])
   ankle.y=leg.clearance-min(contact.y,heel.y)
   let upperLeg=aim(i+4,i+5,socket,knee,pelvis)
   let shin=aim(i+5,i+6,knee,ankle,foot)
   func flex(_ a:V3)->Float {acos(max(-1,min(1,simd_dot(norm3(knee-socket),norm3(a-knee)))))*180/Float.pi}
   stats += " \(flex(leg.ankle)) \(flex(ankle)) \(ankle.x) \(ankle.y) \(ankle.z) \(leg.clearance)"
   put(i+4,socket,upperLeg);put(i+5,knee,shin);put(i+6,ankle,foot)
   put(i+7,ankle+foot.act(bind[i+7]-bind[i+6]),foot)
   let hem=socket+upperLeg.act(bind[22+side]-bind[i+4])
   put(22+side,hem,simd_slerp(pelvis,upperLeg,0.90))
   let sh=shadows[side];sh.position=[ankle.x,0.009,ankle.z-0.045];sh.scale=[0.26,1,0.45];sh.isEnabled=ankle.y<0.2
  }
  let shaft=norm3([-0.245,-0.964,0.105])
  let across=norm3(simd_cross(shaft,[1.28,0,1]))
  let racket=p.racketOrientation(at:p[.grip])*basis(across,shaft).inverse
  put(24,p[.grip],racket)
  for (m,ids) in zip(nodes,indices){m.jointTransforms=ids.map{t[$0]}}
 }
}
extension CourtReplayView {
 func showRaul() {
  try? "".write(to:files.appendingPathComponent("report.txt"),atomically:true,encoding:.utf8)
  players[0].root.isEnabled=false
  let raul=RaulDriver(court)
  let quick=ProcessInfo.processInfo.arguments.contains("-test")
  var frames=[(RallyFrame,Int,Int)]()
  for k in 5...6 {
   var g=PracticeEngine(settings:.init())
   g.phase = .live
   g.playerModels=AthleteModel.roster(localSide:0,selected:reviewModel)
   g.players[0].pos=Vec(x:4.115,y:24.6)
   g.players[0].destination=g.players[0].pos
   var performance=CourtPerformance(game:g)
   for n in 0..<(k==5 ? 276:360) {
    if n==36 {g.players[0].destination=k==5 ? Vec(x:4.115,y:14.7):Vec(x:2.1,y:24.6)}
    if k==6 && n==136 {g.players[0].destination=Vec(x:6.25,y:24.6)}
    if k==6 && n==254 {g.players[0].destination=Vec(x:4.115,y:24.6)}
    g.time+=1.0/120
    g.updateFootwork(1.0/120,only:0)
    performance.update(game:g,dt:1.0/120)
    if n%6==0,let f=performance.frame {frames.append((f,k,n))}
   }
  }
  let demos:[DemoLesson]=[.serveWide,.crosscourt,.downLine,.approachVolley,.rallyRecovery]
  for (k,lesson) in demos.enumerated() {
   var g=PracticeEngine(settings:.init())
   g.beginShotDemo(lesson,attempt:k==1 ? 1:0,demonstration:true)
   g.playerModels=AthleteModel.roster(localSide:0,selected:reviewModel)
   var performance=CourtPerformance(game:g), samples=[RallyFrame](),hits=[Int]()
   var last=g.contactSerial
   for _ in 0..<1440 {
    g.stepShotDemo(1.0/120)
    performance.update(game:g,dt:1.0/120)
    if last != g.contactSerial && g.flight?.hitter==0 {hits.append(samples.count)}
    last=g.contactSerial
    if let f=performance.frame { samples.append(f) }
    if g.demo?.result != nil {break}
   }
   note("Demo \(lesson) hits \(hits), samples \(samples.count)")
   guard let h=(k==4 ? hits.first:hits.last) else {continue}
   let f=samples[h]
   note("Hit \(k) hip \(f.near[.rightHip]) grip \(f.near[.grip]) strings \(f.near[.strings]) ball \(f.ball)")
   let start=[-162,-108,-108,-228,-96][k]
   let chosen=Array(stride(from:start,through:k==4 ? 264:78,by:6))
   for d in chosen where samples.indices.contains(h+d) {frames.append((samples[h+d],k,d))}
  }
  let shots=frames.filter { !quick || ($0.1>=5 ? [48,72,90,114,156,186,210,240].contains($0.2):[-48,-18,0,24].contains($0.2)) }
  note("model \(players[0].model) count \(shots.count)")
  var stock=false
  var index=0
  func advance() {
   guard index<shots.count else {note("DONE \(index)");return}
   let (f,k,d)=shots[index]
   let pose=f.near
   self.draw(f,angle:.neutral,reduceMotion:false,powerBeat:nil,time:Double(index)/20,live:true)
   self.players[0].root.isEnabled=stock
   raul.root.isEnabled = !stock
   raul.apply(pose,legs:self.players[0].solvedLegs)
   if stock {raul.shadows.forEach{$0.isEnabled=false}}
   else { note("sample \(index) \(k) \(d) \(pose[.rightHip].x) \(pose[.rightHip].z)"+raul.stats) }
   let hip=(pose[.rightHip]+pose[.leftHip])*0.5
   var target=V3(hip.x,k==0 ? 1.42:1.01,hip.z)
   let offsets:[V3]=[[3.1,0.33,-3.6],[2.5,0.44,-3.7],[-2.8,0.38,-3.45],[-2.5,0.94,3.8],[0,0,0],[4.8,0.22,-0.75],[0,0.36,-4.9]]
   if k==1 {target.x+=0.24};if k==2 {target.x-=0.20}
   var eye=target+offsets[k]
   if k==5 {target.z-=0.12;eye=target+offsets[k]}
   if k==4 {
    target=[4.115+(hip.x-4.115)*0.15,0.62,18.3]
    eye=[4.115+(hip.x-4.115)*0.41,4.18,32.1]
   }
   self.camera.camera.fieldOfViewInDegrees=k==4 ? 58:55
   self.camera.look(at:target,from:eye,relativeTo:nil)
   self.audience?.face(camera:eye,view:self.audienceView)
   let filename=String(format:(quick ? (stock ? "n":"j") : (stock ? "i":"r"))+"%03d-%d-%d.jpg",index,k,d)
   DispatchQueue.main.asyncAfter(deadline:.now()+(index==0 && !stock ? 1.0 : 0.055)) {
    self.snapshot(saveToHDR:false) { img in
     Task { @MainActor in
      if let data=img?.jpegData(compressionQuality:0.94) {try? data.write(to:files.appendingPathComponent(filename))}
      if stock {index+=1};stock.toggle(); advance()
     }
    }
   }
  }
  whenRendering {advance()}
 }
}
