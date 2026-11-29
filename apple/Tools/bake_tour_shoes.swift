// Recolour the leather, outsole and eyelet islands of the licensed shoe atlas.
// Keep its leather grain, perforations, lace highlights and tread shadows.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let source = CGImageSourceCreateWithURL(folder.appendingPathComponent("CourtShoes.jpg") as CFURL,nil)!
let original = CGImageSourceCreateImageAtIndex(source,0,nil)!
let width = original.width, height = original.height
typealias RGB = SIMD3<Double>
let designs: [(String, RGB, RGB, RGB)] = [
  ("Emberstride", [1.00,0.45,0.28], [0.39,0.13,0.10], [1.00,0.91,0.64]),
  ("Tidecourt", [0.72,0.96,0.91], [0.07,0.36,0.38], [0.98,0.47,0.21]),
  ("Lilac Sprint", [0.85,0.71,0.96], [0.30,0.19,0.40], [0.88,0.97,0.49]),
  ("Midnight Rally", [0.31,0.38,0.50], [0.13,0.16,0.21], [0.69,0.89,1.00])
]
for (name,upper,sole,accent) in designs {
  let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.draw(original,in:CGRect(x:0,y:0,width:width,height:height))
  let bytes = context.data!.assumingMemoryBound(to:UInt8.self)
  for i in 0..<(width*height) {
    let index = i*4
    let r = Double(bytes[index])/255, g = Double(bytes[index+1])/255, b = Double(bytes[index+2])/255
    let luminance = 0.299*r+0.587*g+0.114*b
    let leather = min(1,max(0,(luminance-0.18)/0.28))
    let tone = sole*(1-leather)+upper*leather
    let colored = g > r*1.14 && g > b*1.14
    let pixel = colored ? accent*(0.5+luminance) : tone*(0.26+0.86*luminance)
    for channel in 0..<3 { bytes[index+channel] = UInt8(clamping:Int((pixel[channel]*255).rounded())) }
  }
  let output = folder.appendingPathComponent("Shoe-"+name+".jpg")
  let writer = CGImageDestinationCreateWithURL(output as CFURL,UTType.jpeg.identifier as CFString,1,nil)!
  CGImageDestinationAddImage(writer,context.makeImage()!,[kCGImageDestinationLossyCompressionQuality:0.91] as CFDictionary)
  precondition(CGImageDestinationFinalize(writer))
}
