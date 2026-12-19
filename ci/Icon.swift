// Draw the Shiyue logo in an opaque sRGB bitmap on macOS. No external assets.
import AppKit
import CoreGraphics

let width = 1024
let colorSpace = CGColorSpace(name:CGColorSpace.sRGB)!
let c = CGContext(data:nil,width:width,height:width,bitsPerComponent:8,bytesPerRow:width * 4,
                  space:colorSpace,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
c.translateBy(x:0,y:1024)
c.scaleBy(x:1,y:-1)
func color(_ rgb:Int) -> CGColor {
    CGColor(red:CGFloat((rgb >> 16) & 255)/255,green:CGFloat((rgb >> 8) & 255)/255,
            blue:CGFloat(rgb & 255)/255,alpha:1)
}
func gradient(_ a:Int,_ b:Int,_ start:CGPoint,_ end:CGPoint) {
    let g = CGGradient(colorsSpace:colorSpace,colors:[color(a),color(b)] as CFArray,locations:nil)!
    c.drawLinearGradient(g,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
}
gradient(0x329184,0x094a47,.zero,CGPoint(x:768,y:1024))
c.setFillColor(color(0xffcf88))
c.fillEllipse(in:CGRect(x:592,y:199,width:134,height:134))
c.saveGState()
c.move(to:CGPoint(x:178,y:309))
c.addQuadCurve(to:CGPoint(x:209,y:283),control:CGPoint(x:178,y:279))
c.addQuadCurve(to:CGPoint(x:489,y:397),control:CGPoint(x:366,y:297))
c.addLine(to:CGPoint(x:489,y:772))
c.addQuadCurve(to:CGPoint(x:207,y:662),control:CGPoint(x:366,y:675))
c.addQuadCurve(to:CGPoint(x:178,y:628),control:CGPoint(x:178,y:659))
c.closePath()
c.clip()
gradient(0xfffef6,0xd8efe1,CGPoint(x:178,y:283),CGPoint(x:427,y:723))
c.restoreGState()
c.setFillColor(color(0xfffff5))
c.move(to:CGPoint(x:538,y:501))
c.addQuadCurve(to:CGPoint(x:819,y:351),control:CGPoint(x:647,y:382))
c.addQuadCurve(to:CGPoint(x:847,y:377),control:CGPoint(x:847,y:348))
c.addLine(to:CGPoint(x:847,y:635))
c.addQuadCurve(to:CGPoint(x:818,y:664),control:CGPoint(x:847,y:661))
c.addQuadCurve(to:CGPoint(x:538,y:774),control:CGPoint(x:651,y:683))
c.closePath()
c.fillPath()
c.setStrokeColor(color(0x93cdb8))
c.setLineWidth(26)
c.setLineCap(.round)
c.move(to:CGPoint(x:210,y:719))
c.addQuadCurve(to:CGPoint(x:444,y:803),control:CGPoint(x:337,y:729))
c.move(to:CGPoint(x:808,y:719))
c.addQuadCurve(to:CGPoint(x:582,y:803),control:CGPoint(x:686,y:733))
c.strokePath()
let png = NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!
try png.write(to:URL(fileURLWithPath:"Shiyue/Resources/Assets.xcassets/AppIcon.appiconset/Icon.png"),options:.atomic)
