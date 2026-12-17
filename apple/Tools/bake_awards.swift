// Run from apple/ after swift test. Render the actual championship meshes once for list rows.
// swiftc -O -I .build/debug -L .build/debug -lTennisCore Tools/bake_awards.swift -o /tmp/awards && /tmp/awards
import AppKit
import simd
@testable import TennisCore

typealias V = SIMD3<Float>
func render(_ design: AwardDesign, _ size: Int) -> CGImage {
  let width = size*3, height = width
  let pixels = width*height
  var buffer = [UInt8](repeating:0,count:4*pixels)
  var depth = [Float](repeating:.infinity,count:pixels)
  let camera = simd_quatf(angle:0.13,axis:[1,0,0])*simd_quatf(angle:0.22,axis:[0,1,0])
  let light = simd_normalize(V(0.52,0.78,-0.53))
  let fill = simd_normalize(V(-0.74,0.15,-0.66))
  func screen(_ p: V) -> V {
    let q = camera.act(p-V(0,0.52,0))
    return V(0.5-q.x*0.844,0.5-q.y*0.844,q.z)*Float(width)
  }
  func cross2(_ a: V,_ b: V) -> Float { a.x*b.y-a.y*b.x }
  for mesh in design.sculpture() {
    let p = mesh.vertices.map(screen)
    let normal = mesh.normals.map { camera.act($0) }
    let tint = mesh.tint
    for j in stride(from:0,to:mesh.indices.count,by:3) {
      let a = Int(mesh.indices[j]), b = Int(mesh.indices[j+1]), c = Int(mesh.indices[j+2])
      let u = p[b]-p[a], v = p[c]-p[a], det = cross2(u,v)
      if abs(det) < 0.0001 { continue }
      let lo = simd_min(p[a],simd_min(p[b],p[c]))
      let hi = simd_max(p[a],simd_max(p[b],p[c]))
      for y in max(0,Int(lo.y))..<min(height,Int(hi.y)+1) {
        for x in max(0,Int(lo.x))..<min(width,Int(hi.x)+1) {
          let d = V(Float(x)+0.5,Float(y)+0.5,0)-p[a]
          let i = cross2(d,v)/det, k = cross2(u,d)/det
          if i < 0 || k < 0 || i+k > 1 { continue }
          let z = p[a].z + u.z*i + v.z*k, index = y*width+x
          if z >= depth[index] { continue }
          depth[index] = z
          var n = simd_normalize(normal[a]*(1-i-k)+normal[b]*i+normal[c]*k)
          if n.z > 0 { n = -n }
          let reflected = simd_reflect(V(0,0,1),n)
          let key = max(0,simd_dot(n,light))
          let side = max(0,simd_dot(n,fill))
          let rim = pow(1+n.z,3)
          let stripe = exp(-95*pow(reflected.x-0.46,2)) + 0.8*exp(-55*pow(reflected.x+0.74,2))
          let glow = 0.32+0.54*key+0.32*side+0.24*max(0,reflected.y)
          let spec = pow(max(0,simd_dot(reflected,light)),21)+0.48*pow(max(0,simd_dot(reflected,fill)),14)
          let color = tint*(glow+stripe*mesh.metallic*0.45)+V(repeating:spec*0.72+0.12*stripe+rim*0.44)
          for channel in 0..<3 { buffer[4*index+channel] = UInt8(clamping:Int(color[channel]*255)) }
          buffer[4*index+3] = 255
        }
      }
    }
  }
  return CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:4*width,
    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
    provider:CGDataProvider(data:Data(buffer) as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
}

let size = 192
let designs = AwardDesign.allCases
let rows = (designs.count+3)/4
let canvas = CGContext(data:nil,width:size*4,height:size*rows,bitsPerComponent:8,bytesPerRow:0,
  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
canvas.interpolationQuality = .high
for (i,design) in designs.enumerated() {
  canvas.draw(render(design,size),in:CGRect(x:i%4*size,y:(rows-1-i/4)*size,width:size,height:size))
}
let output = URL(fileURLWithPath:"SwipeTennis/Assets.xcassets/AwardAtlas.imageset/awards.png")
try NSBitmapImageRep(cgImage:canvas.makeImage()!).representation(using:.png,properties:[:])!.write(to:output)
