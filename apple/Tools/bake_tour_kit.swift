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
    // Fine paired club pinstripes with a low contrast on white cloth.
    ctx.setStrokeColor(CGColor(gray:0.91,alpha:1))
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

// Neutral woven fabric for the default tops, bands and visor. The small
// cross-knit breaks up highlights without putting garment-atlas shadows
// across unrelated UVs.
do {
  let size = 512
  var pixels = [UInt8](repeating:0,count:size*size)
  for row in 0..<size {
    for col in 0..<size {
      let x = 2 * Double.pi * Double(col) / Double(size)
      let y = 2 * Double.pi * Double(row) / Double(size)
      let knit = 3.2*cos(92*x+0.65*sin(84*y)) + 2.4*cos(84*y) + 1.3*sin(31*x+17*y)
      pixels[row*size+col] = UInt8((242+knit).rounded())
    }
  }
  let data = Data(pixels) as CFData
  let image = CGImage(width:size,height:size,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:size,
    space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),provider:CGDataProvider(data:data)!,
    decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
  let output = folder.appendingPathComponent("TourWeave.jpg")
  let writer = CGImageDestinationCreateWithURL(output as CFURL,UTType.jpeg.identifier as CFString,1,nil)!
  CGImageDestinationAddImage(writer,image,[kCGImageDestinationLossyCompressionQuality:0.93] as CFDictionary)
  precondition(CGImageDestinationFinalize(writer))
}
