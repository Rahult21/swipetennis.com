import Foundation
import SceneKit
import AppKit
import Metal
import simd

// Place the clothed figures from the kit room in a set of seated poses.
// Bake the sixteen figures at eight viewpoints into one translucent atlas.
let args=CommandLine.arguments
let input=URL(fileURLWithPath:args[1],isDirectory:true)
let output=URL(fileURLWithPath:args[2])
let standing = args.dropFirst(3).first == "ovation"
let life = args.dropFirst(3).first == "life"
let rising = args.dropFirst(3).first == "rise"
let uprightFrame = standing || rising
let poses = life ? 4 : uprightFrame ? 2 : 1
let elevations: [Float] = [0.096,0.68,1.27]
let tileW=rising ? 64 : life ? 72 : 96, tileH=rising ? 96 : life ? 108 : 144, people=16, angles=8
let atlas=CGContext(data:nil,width:tileW*people*poses,height:tileH*angles*elevations.count,bitsPerComponent:8,bytesPerRow:0,
                    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
let renderer=SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
let scene=SCNScene()
renderer.scene=scene
let eye=SCNNode()
eye.camera=SCNCamera(); eye.camera!.usesOrthographicProjection=true; eye.camera!.orthographicScale=uprightFrame ? 1.02 : 0.715
eye.camera!.zNear=0.1; eye.camera!.zFar=20
scene.rootNode.addChildNode(eye); renderer.pointOfView=eye
let ambient=SCNNode(); ambient.light=SCNLight(); ambient.light!.type = .ambient; ambient.light!.intensity=630
scene.rootNode.addChildNode(ambient)
let key=SCNNode(); key.light=SCNLight(); key.light!.type = .directional; key.light!.intensity=730
key.position=SCNVector3(-3,7,-4); key.look(at:SCNVector3(0,0.63,0)); scene.rootNode.addChildNode(key)
let palette:[NSColor] = [.init(srgbRed:0.53,green:0.60,blue:0.65,alpha:1),.init(white:0.76,alpha:1),
 .init(srgbRed:0.34,green:0.49,blue:0.39,alpha:1),.init(srgbRed:0.65,green:0.42,blue:0.37,alpha:1),
 .init(srgbRed:0.66,green:0.62,blue:0.52,alpha:1),.init(srgbRed:0.39,green:0.43,blue:0.61,alpha:1),
 .init(srgbRed:0.36,green:0.45,blue:0.54,alpha:1),.init(srgbRed:0.71,green:0.70,blue:0.68,alpha:1)]
// Each ticket holder keeps the same wardrobe in every view and reaction.
let tops:[NSColor] = [
 .init(srgbRed:0.68,green:0.61,blue:0.51,alpha:1), .init(srgbRed:0.34,green:0.47,blue:0.64,alpha:1),
 .init(srgbRed:0.53,green:0.66,blue:0.53,alpha:1), .init(srgbRed:0.72,green:0.40,blue:0.35,alpha:1),
 .init(srgbRed:0.44,green:0.50,blue:0.57,alpha:1), .init(srgbRed:0.78,green:0.74,blue:0.65,alpha:1),
 .init(srgbRed:0.40,green:0.47,blue:0.63,alpha:1), .init(srgbRed:0.67,green:0.49,blue:0.53,alpha:1),
 .init(srgbRed:0.44,green:0.62,blue:0.65,alpha:1), .init(srgbRed:0.75,green:0.65,blue:0.39,alpha:1),
 .init(srgbRed:0.33,green:0.42,blue:0.38,alpha:1), .init(srgbRed:0.74,green:0.69,blue:0.64,alpha:1),
 .init(srgbRed:0.53,green:0.39,blue:0.38,alpha:1), .init(srgbRed:0.47,green:0.42,blue:0.58,alpha:1),
 .init(srgbRed:0.68,green:0.70,blue:0.74,alpha:1), .init(srgbRed:0.73,green:0.52,blue:0.43,alpha:1)
]
func tinted(_ texture:String,_ tint:NSColor) -> NSImage {
  let original=NSImage(contentsOf:input.appendingPathComponent(texture))!
  let size=original.size
  return NSImage(size:size,flipped:false) { rect in
    original.draw(in:rect)
    tint.setFill(); rect.fill(using:.multiply)
    return true
  }
}
// The close rows share the baked camera views with the upper terraces.
// These accessories are rendered into their tiles and add no live draw calls.
func solid(_ rgb: NSColor) -> SCNMaterial {
  let m = SCNMaterial()
  m.diffuse.contents = rgb
  m.lightingModel = .lambert
  m.isDoubleSided = true
  return m
}

func fabricLeg(thigh:SIMD3<Float>, knee:SIMD3<Float>, ankle:SIMD3<Float>,
               fabric:SCNMaterial, cropped:Bool) -> SCNNode {
  let upper = knee-thigh, lower = ankle-knee
  let hem:Float = cropped ? 0.72 : 0.96
  let rings:[(SIMD3<Float>,Float,Float)] = [
    (thigh+upper*0.03,0.086,0.096),(thigh+upper*0.25,0.118,0.129),(thigh+upper*0.65,0.114,0.123),
    (knee-upper*0.11,0.105,0.115),(knee,0.106,0.118),
    (knee+lower*0.13,0.107,0.107),(knee+lower*0.48,0.097,0.102),
    (knee+lower*(hem-0.035),0.072,0.071),(knee+lower*hem,0.075,0.069)]
  let n = 16
  var vertices:[SCNVector3] = [], normals:[SCNVector3] = [], faces:[UInt32] = []
  for (i,ring) in rings.enumerated() {
    let direction = simd_normalize(rings[min(i+1,rings.count-1)].0-rings[max(i-1,0)].0)
    let across = simd_normalize(SIMD3<Float>(1,0,0)-direction*direction.x)
    let depth = simd_cross(direction,across)
    for j in 0..<n {
      let theta = Float(j)*2 * .pi/Float(n)
      let crease = 1+0.027*cos(theta*4+Float(i)*0.86)
      let at = ring.0+(ring.1*cos(theta)*across+ring.2*sin(theta)*depth)*crease
      vertices.append(SCNVector3(at.x,at.y,at.z))
      let normal=simd_normalize(cos(theta)*across/ring.1+sin(theta)*depth/ring.2)
      normals.append(SCNVector3(normal.x,normal.y,normal.z))
      if i+1 < rings.count {
        let a=UInt32(i*n+j), b=UInt32(i*n+(j+1)%n), d=UInt32(n)
        faces += [a,b,b+d,a,b+d,a+d]
      }
    }
  }
  let mesh=SCNGeometry(sources:[SCNGeometrySource(vertices:vertices),SCNGeometrySource(normals:normals)],
    elements:[SCNGeometryElement(indices:faces,primitiveType:.triangles)])
  mesh.materials=[fabric]
  return SCNNode(geometry:mesh)
}

// A spectator's shirt hangs from the shoulders, with room at the waist.
// Vary the cut, stripes and button placket in the mesh before baking.
func looseTop(hip: SIMD3<Float>, chest: simd_quatf, shoulder: SIMD3<Float>,
              color:NSColor, number:Int) -> SCNNode {
  let root=SCNNode()
  root.simdPosition=hip
  root.simdOrientation=chest
  let rise=shoulder.y
  let abdomen:Float=[0.181,0.166,0.182,0.172,0.198,0.173,0.187,0.176][number%8]
  let breadth=max(abs(shoulder.x),abdomen*0.96)
  let base=solid(color)
  let light=solid(color.blended(withFraction:0.34,of:.white) ?? color)
  let dark=solid(color.blended(withFraction:0.40,of:NSColor(white:0.14,alpha:1)) ?? color)
  let rings:[(Float,Float,Float)] = [(-0.092,abdomen*1.04,0.152),(-0.074,abdomen*1.035,0.150),
    (0.02,abdomen,0.146),(0.14,abdomen,0.148),(rise*0.72,breadth*0.95,0.155),
    (rise*0.82,breadth,0.153),(rise*0.93,breadth*1.035,0.141),(rise+0.033,breadth*0.98,0.126),
    (rise+0.082,0.093,0.089),(rise+0.089,0.067,0.069)]
  let n=28
  var vertices:[SCNVector3]=[], normals:[SCNVector3]=[], groups=[[UInt32]](repeating:[],count:3)
  for (j,ring) in rings.enumerated() {
    let mid=Float(j)/Float(rings.count-1)
    // The torso's sagittal centre moves towards the chest as the shirt rises.
    let cz=shoulder.z*mid*0.58-0.018
    for k in 0..<n {
      let a=Float(k)*2 * .pi/Float(n)
      let fold=1+0.016*cos(a*7+mid*2)*(1-mid)
      vertices.append(SCNVector3(sin(a)*ring.1*fold,ring.0,cz-cos(a)*ring.2*fold))
      normals.append(SCNVector3(sin(a),j>=7 ? 0.55 : 0.06,-cos(a)))
      if j+1<rings.count {
        let i=UInt32(j*n+k), b=UInt32(j*n+(k+1)%n), width=UInt32(n)
        let stripe = [1,6,11,14].contains(number) && (j==4 || (number==14 && j==6))
        let yoke = [0,8,12].contains(number) && j>=7
        let placket = [4,6,10,12].contains(number) && j>=3 && (k==0 || k==n-1)
        let tone=stripe ? 1 : (yoke || placket) ? 2 : 0
        groups[tone] += [i,b,b+width,i,b+width,i+width]
      }
    }
  }
  var elements:[SCNGeometryElement]=[], materials:[SCNMaterial]=[]
  for (i,faces) in groups.enumerated() where !faces.isEmpty {
    elements.append(.init(indices:faces,primitiveType:.triangles))
    materials.append([base,light,dark][i])
  }
  let mesh=SCNGeometry(sources:[SCNGeometrySource(vertices:vertices),SCNGeometrySource(normals:normals)],elements:elements)
  mesh.materials=materials;root.geometry=mesh
  return root
}

func oval(_ center:SIMD3<Float>,_ radii:SIMD3<Float>,_ material:SCNMaterial) -> SCNNode {
  let sphere=SCNSphere(radius:1)
  sphere.segmentCount=20; sphere.materials=[material]
  let node=SCNNode(geometry:sphere)
  node.simdScale=radii; node.simdPosition=center
  return node
}

for beat in 0..<poses {
for number in 0..<people {
 let roster = ["Ellis","Zuri","Finn","Lina","Luca","Bea","Tomas","Sylvie","Ilan","Tessa","Anton","Faye","Emil","Etta","Nico","IconPlayer"]
 let hairMaps = ["ManHair.png","WomanHair.png","CopperStrands.png","WomanHair.png","ManHair.png","IconPlayerHair.png",
                 "NicoHair.png","HoneyStrands.png","IlanHair.png","AshStrands.png","ManHair.png","AuburnStrands.png","IlanHair.png","IconPlayerHair.png","NicoHair.png","IconPlayerHair.png"]
 let src=try SCNScene(url:input.appendingPathComponent("Court"+roster[number]+".usdz"))
 let body=src.rootNode.childNode(withName:"Athlete",recursively:true)!
 body.removeFromParentNode(); scene.rootNode.addChildNode(body)
 let anchor=body.childNode(withName:"Rig",recursively:true)!
 let bones=Dictionary(uniqueKeysWithValues:anchor.childNodes[0].childNodes.map{($0.name ?? "",$0)})
 var joints=bones
 if bones.isEmpty { anchor.enumerateChildNodes{n,_ in joints[n.name ?? ""]=n} }
 let bind = joints.mapValues{$0.simdPosition}
 let rotation = joints.mapValues{$0.simdOrientation}
 func set(_ id:String,_ p:SIMD3<Float>,_ q:simd_quatf) {
   guard let n=joints[id],let rest=rotation[id] else{return}
   n.simdPosition=p; n.simdOrientation=q*rest
 }
 func bone(_ id:String,_ end:String,_ p:SIMD3<Float>,_ next:SIMD3<Float>) -> simd_quatf {
   let q = simd_quatf(from:simd_normalize(bind[end]!-bind[id]!),to:simd_normalize(next-p))
   set(id,p,q)
   return q
 }
 func bend(_ name:String,_ side:String,_ pivot:SIMD3<Float>,_ a:simd_quatf,_ b:simd_quatf) {
   for (suffix,t): (String,Float) in [("Inner",0.25),("",0.5),("Outer",0.75)] {
     set(name+suffix+side,pivot,simd_slerp(a,b,t))
   }
 }
 let rise:Float = rising ? (beat == 0 ? 0.31 : 0.71) : standing ? 1 : 0
 let yaw=Float(number%5-2)*0.095, lean=Float(number%3)*0.075+0.43*sin(.pi*rise)
 let identity=simd_quatf(angle:0,axis:[0,1,0])
 let tracking:Float = life && beat < 2 ? (beat == 0 ? -0.42 : 0.42) : 0
 let chest=simd_quatf(angle:tracking*0.23,axis:[0,1,0])*simd_quatf(angle:-lean,axis:[1,0,0])
 let head=simd_quatf(angle:yaw+tracking,axis:[0,1,0])*chest
 let wardrobe = SCNNode()
 let trousers = [0,2,4,7,8,10,12,13,14].contains(number)
 let overshirt = ![3,7,11,15].contains(number)
 let trouserColors:[NSColor] = [.init(srgbRed:0.23,green:0.32,blue:0.39,alpha:1),
   .init(srgbRed:0.54,green:0.51,blue:0.43,alpha:1),.init(srgbRed:0.29,green:0.30,blue:0.29,alpha:1)]
 let pants = solid(trouserColors[(number/2)%3])
 let hip=bind["pelvis"]!
 let hipTarget=SIMD3<Float>(0,0.46+0.48*rise,0.04-0.14*sin(.pi*rise))
 func torso(_ joint:String)->SIMD3<Float> {hipTarget+chest.act(bind[joint]!-hip)}
 for joint in ["pelvis","waist","chest","neck","clavL","clavR"] {set(joint,torso(joint),chest)}
 if overshirt {
   wardrobe.addChildNode(looseTop(hip:hipTarget,chest:chest,shoulder:bind["upperArmR"]!-hip,color:tops[number],number:number))
 }
 let headAt=torso("head")
 for joint in ["head","eyeL","eyeR","browL","browR","cheekL","cheekR","jaw","upperLip","lidTopL","lidTopR","lidBottomL","lidBottomR","tailBase","tailTip","crown","lipCornerL","lipCornerR"] { set(joint,headAt+head.act(bind[joint]!-bind["head"]!),head) }
 for side in ["L","R"]{
   let dir:Float=side=="L" ? -1:1
   let thigh=torso("thigh"+side)
   let thighLength = simd_distance(bind["thigh"+side]!,bind["shin"+side]!)
   let calfLength = simd_distance(bind["shin"+side]!,bind["foot"+side]!)
   let seatedDirection = simd_normalize(SIMD3<Float>(dir*(0.10+Float(number%3)*0.085),-0.06,-1))
   let uprightDirection = simd_normalize(SIMD3<Float>(dir*0.045,-0.99,-0.11))
   let kneeDirection = simd_normalize(seatedDirection+(uprightDirection-seatedDirection)*rise)
   var k = thigh+kneeDirection*thighLength
   let shank = simd_normalize(SIMD3<Float>(dir*0.02,-1,0.09+Float(number%3)*0.07))
   var ankle = k+shank*calfLength
   if rising {
     // As the hips rise, the feet stay beneath the body and the knees open.
     // Weight crosses the midfoot while the trunk tips over the shoes.
     let goal=SIMD3<Float>(dir*(0.14+Float(number%3)*0.012),0.077,-0.25+0.13*rise)
     let axis=simd_normalize(goal-thigh)
     let distance=min(thighLength+calfLength-0.001,simd_distance(goal,thigh))
     let along=(thighLength*thighLength-calfLength*calfLength+distance*distance)/(2*distance)
     let forward=SIMD3<Float>(dir*0.11,0,-1)
     let direction=simd_normalize(forward-axis*simd_dot(forward,axis))
     ankle=thigh+axis*distance
     k=thigh+axis*along+direction*sqrt(max(0,thighLength*thighLength-along*along))
   }
   let femur=bone("thigh"+side,"shin"+side,thigh,k)
   let tibia=bone("shin"+side,"foot"+side,k,ankle)
   set("hem"+side,thigh,femur)
   bend("hipCap",side,thigh,chest,femur)
   bend("kneeCap",side,k,femur,tibia)
   set("foot"+side,ankle,identity)
   if trousers {
     wardrobe.addChildNode(fabricLeg(thigh:thigh,knee:k,ankle:ankle,fabric:pants,cropped:number==7))
   }
   let shoulder=torso("upperArm"+side)
   let applauds = standing || (life && beat >= 2)
   let near = beat%2 == 0
   var hand = k+[0,0.075,0.055]
   if number%4==0 { hand=shoulder+[-dir*0.11,-0.26,-0.25] }
   if number%4==2 && side=="L" { hand=headAt+[-0.092,-0.075,-0.110] }
   if rising {
     // A hand leaves the thigh as the torso straightens into the first clap.
     let chestHand=shoulder+SIMD3<Float>(-dir*0.12,-0.21,-0.28)
     hand=k+SIMD3<Float>(0,0.07,0.04)
     hand+=(chestHand-hand)*rise
   }
   if applauds {
     // Different seats clap at the sternum, rib cage or shoulder. A slight
     // height offset lets the palms meet without interpenetrating.
     hand = SIMD3<Float>(dir*(near ? 0.061 : 0.19)+Float(number%3-1)*0.037,
       shoulder.y-0.24+Float(number%4)*0.042+dir*0.012,-0.31-Float(number%3)*0.023)
   }
   let upperLength = simd_distance(bind["upperArm"+side]!,bind["forearm"+side]!)
   let lowerLength = simd_distance(bind["forearm"+side]!,bind["hand"+side]!)
   let ray = simd_normalize(hand-shoulder)
   let span = min(upperLength+lowerLength-0.002,simd_distance(hand,shoulder))
   hand = shoulder+ray*span
   let along = (span*span+upperLength*upperLength-lowerLength*lowerLength)/(2*span)
   let outward = SIMD3<Float>(dir*0.60,-0.91,0.36)
   let pole = simd_normalize(outward-ray*simd_dot(outward,ray))
   let elbow = shoulder+ray*along+pole*sqrt(max(0,upperLength*upperLength-along*along))
   let upper=bone("upperArm"+side,"forearm"+side,shoulder,elbow)
   let fore=bone("forearm"+side,"hand"+side,elbow,hand)
   bend("deltoid",side,shoulder,chest,upper)
   bend("elbowCap",side,elbow,upper,fore)
   let t=simd_distance(bind["twist"+side]!,bind["forearm"+side]!)/simd_distance(bind["hand"+side]!,bind["forearm"+side]!)
   set("twist"+side,elbow+(hand-elbow)*t,simd_quatf(from:simd_normalize(bind["hand"+side]!-bind["forearm"+side]!),to:simd_normalize(hand-elbow)))
   let palm = simd_normalize(bind["palm"+side]!-bind["hand"+side]!)
   var handRotation = simd_quatf(from:palm,to:simd_normalize(hand-elbow))
   if applauds {
     let across = bind["gripAxis"+side]!-bind["palm"+side]!
     let pad = simd_normalize(simd_cross(across,palm))*dir
     let aim = simd_normalize(SIMD3<Float>(-dir*(near ? 0.28 : 0.08),0.84,-0.56))
     let face = simd_quatf(from:palm,to:aim)
     let inward = SIMD3<Float>(-dir,0,0)
     let normal = simd_normalize(inward-aim*simd_dot(inward,aim))
     let turn = atan2(simd_dot(aim,simd_cross(face.act(pad),normal)),simd_dot(face.act(pad),normal))
     handRotation = simd_quatf(angle:turn,axis:aim)*face
   }
   set("hand"+side,hand,handRotation)
 }
 let tone=CGFloat([0.82,0.60,0.95,0.72,0.52,0.93][number%6])
 body.enumerateChildNodes{n,_ in
   guard let geometry=n.geometry,let id=n.name else{return}
   let material=SCNMaterial();material.lightingModel = .lambert; material.isDoubleSided=true
   switch id {
   case "Skin","CrewSkin","TankSkin","HairRoots","Wristband":
     material.diffuse.contents=tinted("Court"+roster[number]+"Skin.jpg",NSColor(srgbRed:tone,green:tone*0.91,blue:tone*0.82,alpha:1))
     n.isHidden=(id=="TankSkin" && number%4 != 3) || (id=="CrewSkin" && number%4 == 3)
   case "GroomBase","PonyCore","GroomStrands":
     let pigment = number == 0 || number == 10 ? NSColor(white:0.56,alpha:1)
       : [7,12].contains(number) ? NSColor(srgbRed:0.44,green:0.32,blue:0.21,alpha:1)
       : NSColor(srgbRed:0.23,green:0.16,blue:0.12,alpha:1)
     material.diffuse.contents=pigment
     if id != "PonyCore" {
       material.transparent.contents=input.appendingPathComponent(id=="GroomBase" ? "GroomUndercoat.png" : "GroomFibres.png")
       material.transparencyMode = .aOne
     }
   case "Hair":
     n.isHidden = roster[number]=="Luca"
     let texture = NSImage(contentsOf:input.appendingPathComponent(hairMaps[number]))!
     if number==0 || number==10 {
       let silver=NSImage(size:texture.size,flipped:false) { rect in
         texture.draw(in:rect)
         NSColor(white:number==0 ? 0.67 : 0.48,alpha:0.71).setFill()
         rect.fill(using:.sourceAtop);return true
       }
       material.diffuse.contents=silver
     } else { material.diffuse.contents=texture }
     material.transparencyMode = .aOne
   case "Knot","PonyElastic":material.diffuse.contents=NSColor(white:0.13,alpha:1)
   case "Waves":material.diffuse.contents=input.appendingPathComponent(roster[number]=="Faye" ? "AuburnWaves.png" : "IconWaves.png");material.transparencyMode = .aOne
   case "Shirt","SidePanel","Sleeves":
     material.diffuse.contents=tinted("CourtKit.jpg",tops[number]);n.isHidden=number%4==3
   case "Tank","TankBinding":material.diffuse.contents=tops[number];n.isHidden=number%4 != 3
   case "Shorts":material.diffuse.contents=trousers ? pants.diffuse.contents : NSColor(srgbRed:0.22,green:0.24,blue:0.27,alpha:1)
   case "Eyes":material.diffuse.contents=input.appendingPathComponent("UmberEyes.jpg")
   case "SportsFrames":material.diffuse.contents=NSColor(white:0.11,alpha:1)
   case "SideSweep":
     let shade = NSImage(contentsOf:input.appendingPathComponent(roster[number]+"Sweep.jpg"))!
     if [0,10].contains(number) {
       material.diffuse.contents=NSImage(size:shade.size,flipped:false) { rect in
         shade.draw(in:rect);NSColor(white:number==0 ? 0.60 : 0.48,alpha:0.55).setFill()
         rect.fill(using:.sourceAtop);return true
       }
     } else { material.diffuse.contents=shade }
   case "FeatheredBase":material.diffuse.contents=input.appendingPathComponent("FeatheredGold.jpg")
   case "FeatheredLocks":material.diffuse.contents=input.appendingPathComponent("WheatWaves.png");material.transparencyMode = .aOne
   case "CurlUndercoat":material.diffuse.contents=input.appendingPathComponent("CroppedCoils.jpg")
   case "Braids","CroppedCurls":material.diffuse.contents=NSColor(srgbRed:0.12,green:0.09,blue:0.08,alpha:1)
   case "Shoe":material.diffuse.contents=input.appendingPathComponent("CourtShoes.jpg")
   case "Sock":material.diffuse.contents=NSColor(white:0.79,alpha:1)
   case "Collar","Placket","PoloButtons","SleeveEdge","CollarEdge","Headband":material.diffuse.contents=NSColor(white:0.83,alpha:1); n.isHidden=number%4 != 0
   case "Visor":material.diffuse.contents=palette[number%8];n.isHidden = ![0,8].contains(number)
   default:n.isHidden=true
   }
   geometry.materials=[material]
 }
 let shades = [0,3,7,10,14].contains(number)
 let cap = [0,5,8].contains(number)
 let accessories = SCNNode()
 accessories.simdPosition = headAt
 accessories.simdOrientation = head
 let eyes = (bind["eyeR"]!+bind["eyeL"]!)*0.5-bind["head"]!
 if shades {
   let lenses = solid(NSColor(srgbRed:0.12,green:0.15,blue:0.16,alpha:1))
   let rim = solid(NSColor(srgbRed:0.19,green:0.16,blue:0.13,alpha:1))
   for side:Float in [-1,1] {
     let at = eyes+SIMD3<Float>(side*0.033,0.001,-0.025)
     accessories.addChildNode(oval(at,[0.033,0.019,0.007],rim))
     accessories.addChildNode(oval(at+[0,0,-0.004],[0.029,0.015,0.006],lenses))
     accessories.addChildNode(oval(at+[side*0.027,0.003,0.036],[0.004,0.004,0.042],rim))
   }
   accessories.addChildNode(oval(eyes+[0,0.005,-0.028],[0.015,0.0035,0.004],rim))
 }
 if number==13 || number==15 {
   // A soft crown and broad brim read from the broadcast camera.
   let felt=solid(number==13 ? NSColor(srgbRed:0.72,green:0.61,blue:0.43,alpha:1) : NSColor(white:0.80,alpha:1))
   accessories.addChildNode(oval(eyes+[0,0.070,0.082],[0.142,0.011,0.154],felt))
   accessories.addChildNode(oval(eyes+[0,0.092,0.080],[0.100,0.070,0.114],felt))
 }
 if cap {
   let cloth = solid(number==5 ? NSColor(srgbRed:0.41,green:0.23,blue:0.16,alpha:1) : palette[(number+2)%palette.count])
   accessories.addChildNode(oval(eyes+[0,0.078,0.082],[0.091,0.055,0.105],cloth))
   accessories.addChildNode(oval(eyes+[0,0.052,-0.028],[0.079,0.007,0.070],cloth))
 }
 wardrobe.addChildNode(accessories)
 body.addChildNode(wardrobe)
 let build:[Float] = [1.12,0.99,0.96,1.09,1.14,1.05,0.96,1.11,0.99,1.05,1.16,0.99,1.18,1.13,1.04,1.01]
 body.simdScale=[build[number],1,0.92+0.15*build[number]]
 for (tier,pitch) in elevations.enumerated() {
 for angle in 0..<angles {
   let yaw=Float(angle)*2*Float.pi/Float(angles)
   let height: Float = uprightFrame ? 0.94 : 0.65
   eye.simdPosition=[3*cos(pitch)*sin(yaw),height+3*sin(pitch),-3*cos(pitch)*cos(yaw)]
   eye.look(at:SCNVector3(0,uprightFrame ? 0.94 : 0.65,0),
            up:SCNVector3(0,1,0),localFront:SCNVector3(0,0,-1))
   let photo=renderer.snapshot(atTime:Double(number*angles+angle),with:CGSize(width:tileW*2,height:tileH*2),antialiasingMode:.multisampling2X)
   guard let image=photo.cgImage(forProposedRect:nil,context:nil,hints:nil) else{fatalError("Missing seated figure")}
   atlas.draw(image,in:CGRect(x:(beat*people+number)*tileW,y:((elevations.count-tier)*angles-1-angle)*tileH,width:tileW,height:tileH))
 }
 }
 body.removeFromParentNode()
}
}
try NSBitmapImageRep(cgImage:atlas.makeImage()!).representation(using:.png,properties:[:])!.write(to:output)
