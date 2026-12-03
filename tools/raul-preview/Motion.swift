private typealias V3 = SIMD3<Float>
private typealias Q = simd_quatf
private let files = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
private func note(_ s:String) {
  let url=files.appendingPathComponent("report.txt")
  let t=(try? String(contentsOf:url,encoding:.utf8)) ?? ""
  try? (t+s+"\n").write(to:url,atomically:true,encoding:.utf8)
}
extension CourtReplayView {
 func showRaul() {
  try? "".write(to:files.appendingPathComponent("report.txt"),atomically:true,encoding:.utf8)
  players[0].root.isEnabled=false
  guard let raul=RaulDriver(side:0) else { note("Raul failed to load"); return }
  court.addChild(raul.root)
  var stats = ""
  raul.measure = { ref,angle,ankle,clearance in
   stats += " \(ref) \(angle) \(ankle.x) \(ankle.y) \(ankle.z) \(clearance)"
  }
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
   stats = ""
   raul.apply(pose,legs:self.players[0].solvedLegs)
   if !stock { note("sample \(index) \(k) \(d) \(pose[.rightHip].x) \(pose[.rightHip].z)"+stats) }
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
