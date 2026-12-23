import AppKit
import Foundation
import ImageIO
let root = URL(fileURLWithPath:"comparison",isDirectory:true)
let files = try FileManager.default.contentsOfDirectory(atPath:"comparison/374")
let lobby = files.sorted().first { $0.hasPrefix("lobby-") && $0.hasSuffix(".png") }!
var views = [(lobby,"Lobby"),("select-000.png","Avatar Select"),("live.png","Live forehand"),("umpire.png","Male official"),("gesture-22.png","Hand lift · 0.22 s"),("gesture-92.png","Hold · 0.92 s"),("contact.png","Contact"),("net-0.png","First net frame")]
if files.contains("landing.png") && FileManager.default.fileExists(atPath:"comparison/375/landing.png") { views.append(("landing.png","Landing")) }
let w=1560, h=120+((views.count+2)/3)*625
let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:false)
c.setFillColor(CGColor(red:0.035,green:0.10,blue:0.135,alpha:1))
c.fill(CGRect(x:0,y:0,width:w,height:h))
func label(_ title:String,_ x:Int,_ y:Int,_ size:CGFloat,_ accent:Bool=false) {
  (title as NSString).draw(at:NSPoint(x:x,y:h-y),withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:.semibold),.foregroundColor:accent ? NSColor(red:0.72,green:0.96,blue:0.42,alpha:1) : NSColor.white])
}
label("SwipeTennis    /    Match highlights",30,54,32,true)
label("Scripted RealityKit simulator captures    •    374 before on left    /    375 after on right",30,90,20)
for (i,item) in views.enumerated() {
  let x=30+505*(i%3), y=116+625*(i/3)
  label(item.1,x,y+28,22)
  for (j,b) in ["374","375"].enumerated() {
    let f=root.appendingPathComponent(b).appendingPathComponent(item.0)
    let img=CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(f as CFURL,nil)!,0,nil)!
    let xx=x+245*j
    label(b,xx,y+57,16,j==1)
    c.draw(img,in:CGRect(x:xx,y:h-y-584,width:236,height:512))
  }
}
let dest=CGImageDestinationCreateWithURL(root.appendingPathComponent("Highlights.png") as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dest,c.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dest))