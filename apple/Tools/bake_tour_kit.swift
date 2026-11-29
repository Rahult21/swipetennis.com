// Tileable print swatches for the tour dresses. The mesh supplies seams and a knit normal map.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
for name in ["Saltline Club", "Cay Current", "Clay Finch", "Iris Relay", "Vesper Court"] {
  let size = 512
  let ctx = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,
    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
  ctx.setFillColor(CGColor(gray:0.99,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:size,height:size))
  ctx.setStrokeColor(CGColor(gray:0.74,alpha:1))
  switch name {
  case "Saltline Club":
    // Fine paired club pinstripes.
    for x in stride(from:0,through:size,by:32) {
      for d in [0,4] { ctx.move(to:CGPoint(x:x+d,y:0)); ctx.addLine(to:CGPoint(x:x+d,y:size)) }
    }
    ctx.setLineWidth(1.2)
  case "Cay Current":
    for y in stride(from:-32,through:size+32,by:32) {
      for x in stride(from:0,through:size,by:4) {
        let point = CGPoint(x:CGFloat(x),y:CGFloat(y)+7*sin(CGFloat(x)*2 * .pi/128))
        if x == 0 { ctx.move(to:point) } else { ctx.addLine(to:point) }
      }
    }
    ctx.setLineWidth(2)
  case "Clay Finch":
    // Herringbone repeats meet at the centre of each 64-pixel chevron.
    for y in stride(from:-32,through:size,by:32) {
      ctx.move(to:CGPoint(x:0,y:y))
      for x in stride(from:32,through:size,by:32) {
        ctx.addLine(to:CGPoint(x:x,y:y+(x.isMultiple(of:64) ? 0 : 18)))
      }
    }
    ctx.setLineWidth(3)
  case "Iris Relay":
    for x in stride(from:-size,through:size,by:64) {
      ctx.move(to:CGPoint(x:x,y:0)); ctx.addLine(to:CGPoint(x:x+size,y:size))
      ctx.move(to:CGPoint(x:x+9,y:0)); ctx.addLine(to:CGPoint(x:x+size+9,y:size))
    }
    ctx.setLineWidth(4)
  default:
    for n in stride(from:0,through:size,by:64) {
      ctx.move(to:CGPoint(x:n,y:0)); ctx.addLine(to:CGPoint(x:n,y:size))
      ctx.move(to:CGPoint(x:0,y:n)); ctx.addLine(to:CGPoint(x:size,y:n))
    }
    ctx.setLineWidth(2)
  }
  ctx.strokePath()
  let output = folder.appendingPathComponent("Knit-"+name+".jpg")
  let writer = CGImageDestinationCreateWithURL(output as CFURL,UTType.jpeg.identifier as CFString,1,nil)!
  CGImageDestinationAddImage(writer,ctx.makeImage()!,[kCGImageDestinationLossyCompressionQuality:0.91] as CFDictionary)
  precondition(CGImageDestinationFinalize(writer))
}
