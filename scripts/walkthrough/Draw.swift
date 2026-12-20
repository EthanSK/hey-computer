// Offscreen video compositor. The screenshots are produced by the same AppKit
// and SwiftUI views the app uses, with sample data and no live commands.
import AppKit
import Foundation

struct Scene: Decodable {
    let section, title, first, second, example, note: String
    let frames: Int
}

let args = CommandLine.arguments
let directory = URL(fileURLWithPath: args[1])
let scenes = try JSONDecoder().decode([Scene].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
let levels = try JSONDecoder().decode([Double].self, from: Data(contentsOf:
    URL(fileURLWithPath:args[3]).deletingLastPathComponent().appendingPathComponent("levels.json")))
let width = 1600, height = 900
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4,
                    space: space, bitmapInfo: bitmap)!
let buffer = Data(bytesNoCopy: ctx.data!, count: width*height*4, deallocator: .none)
func colour(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255)/255, green: Double(hex >> 8 & 255)/255,
            blue: Double(hex & 255)/255, alpha: alpha)
}
let ink = colour(0x0c1951), blue = colour(0x2544de), muted = colour(0x415283)
func gradient(_ a: NSColor, _ b: NSColor) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [a.cgColor,b.cgColor] as CFArray, locations: [0,1])!
}
let background = gradient(colour(0xfdfdff),colour(0xe4ecff))
let ribbon = gradient(colour(0x1425ac),colour(0x7994ff))
let spotlight = gradient(colour(0x94aaff,0.46),colour(0xa1c3ff,0))
func smooth(_ x: Double) -> Double {
    let t = min(1,max(0,x)); return t*t*(3-2*t)
}
func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double) -> CGRect {
    CGRect(x:x,y:900-y-h,width:w,height:h)
}
func shape(_ box: CGRect,_ radius:Double) -> CGPath {
    CGPath(roundedRect:box,cornerWidth:radius,cornerHeight:radius,transform:nil)
}
func fill(_ box:CGRect,_ radius:Double,_ c:NSColor) {
    ctx.addPath(shape(box,radius));ctx.setFillColor(c.cgColor);ctx.fillPath()
}

func line(_ text:String, _ x:Double, _ y:Double, _ size:Double, _ weight:NSFont.Weight,
          _ c:NSColor, maxWidth:Double = 680, kern:Double = 0) {
    let base = NSFont.systemFont(ofSize:size,weight:weight)
    let font = NSFont(descriptor:base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor,size:size)!
    let attrs:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:c,.kern:kern]
    let label = text as NSString
    let w = label.size(withAttributes:attrs).width
    let scale = min(1,maxWidth/max(w,1))
    ctx.saveGState()
    ctx.translateBy(x:x,y:900-y-font.ascender*scale-5)
    ctx.scaleBy(x:scale,y:scale)
    label.draw(at:NSPoint(x:0,y:font.descender),withAttributes:attrs)
    ctx.restoreGState()
}
func read(_ url:URL) -> CGImage {
    let source = CGImageSourceCreateWithURL(url as CFURL,nil)!
    return CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)!
}
let logo = read(URL(fileURLWithPath:args[2]))
let art = Dictionary(uniqueKeysWithValues: Set(scenes.flatMap { [$0.first,$0.second] }).map {
    ($0,read(directory.appendingPathComponent($0+".png")))
})
let heights:[Double] = [9,14,25,41,61,78,64,47,28,18,26,33,52,73,86,80,62,44,29,19,14,9,7]
func wave(_ x: Double,_ y: Double,_ t:Double,_ magnitude:Double) {
    for (i,h) in heights.enumerated() {
        let u=Double(i), lift=(sin(u*0.58-t*3)+sin(t*2.1+u*1.3))/2
        let length = max(5,h*magnitude*(1+0.28*lift))
        ctx.saveGState()
        let b=rect(x+u*15,y-length/2,10,length)
        ctx.addPath(shape(b,5));ctx.clip()
        ctx.drawLinearGradient(ribbon,start:CGPoint(x:x,y:b.minY),end:CGPoint(x:x,y:b.maxY),options:[])
        ctx.restoreGState()
    }
}
func card(_ name:String,_ amount:Double,_ t:Double,_ px:Double,_ py:Double) {
    if amount<=0 { return }
    let source = art[name]!
    // Frame just the rows in this chapter. Keep the actual controls intact.
    let regions: [String:(Double, Double)] = [
        "identity-light-defaults":(0.02,0.87), "identity-dark-defaults":(0.02,0.87),
        "model-home-fresh":(0.04,0.42), "model-narrow-downloaded-hints":(0.03,0.63),
        "groups-replies":(0.04,0.72), "groups-dictation":(0.08,0.50),
        "groups-bridge":(0.16,0.84), "groups-light-commands":(0.04,0.64),
        "groups-flash":(0.04,0.58), "identity-dark-settings-recording":(0.45,0.48),
        "identity-light-commands":(0,0.68), "identity-light-commands-middle":(0.15,0.51),
        "identity-light-commands-end":(0.32,0.68), "identity-dark-settings-end":(0.23,0.77)
    ]
    let roi = regions[name] ?? (0,1)
    let portion = (name=="voice-command-order" && t>0.1) ? smooth((t-0.2)/0.7) : 0
    let image=source.cropping(to: CGRect(x:0,y:(roi.0+portion*0.27)*Double(source.height),
        width:Double(source.width),height:roi.1*(name=="voice-command-order" ? 0.73 : 1)*Double(source.height)))!
    let w=Double(image.width),h=Double(image.height)
    let zoom=min(760/w,680/h)*(0.96+0.04*smooth(t))
    let rect=rect(px-w*zoom*0.5,py-h*zoom*0.5+28*(1-amount),w*zoom,h*zoom)
    ctx.saveGState()
    ctx.setAlpha(amount)
    let path=shape(rect,26)
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-15),blur:46,color:colour(0x172998,0.23).cgColor)
    ctx.addPath(path);ctx.setFillColor(colour(0xebefff).cgColor);ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path);ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(image,in:rect)
    ctx.restoreGState()
}
func frame(_ index:Int,_ n:Int,_ time:Double) {
    let scene = scenes[index]
    let f=Double(n)/Double(scene.frames), t=Double(n)/24
    let cross=smooth((f-0.46)*10)
    let rise=smooth(t*2.0)
    let fade = rise*smooth(Double(scene.frames-n)/9)
    ctx.drawLinearGradient(background,start:CGPoint(x:0,y:900),end:CGPoint(x:1560,y:0),options:[.drawsAfterEndLocation,.drawsBeforeStartLocation])
    let centre=CGPoint(x:1190+70*sin(time*0.3),y:480+48*cos(time*0.4))
    ctx.drawRadialGradient(spotlight,startCenter:centre,startRadius:30,endCenter:centre,endRadius:640,options:[])
    for i in 0..<2 {
        ctx.saveGState()
        if i==1 {ctx.translateBy(x:1600,y:900);ctx.rotate(by:.pi)}
        let base=135+sin(time*0.6+Double(i)*3)*53
        ctx.move(to:CGPoint(x:0,y:base))
        ctx.addCurve(to:CGPoint(x:0,y:base+606),control1:CGPoint(x:68,y:base+148),control2:CGPoint(x:39,y:base+518))
        ctx.closePath();ctx.clip()
        ctx.drawLinearGradient(ribbon,start:CGPoint(x:0,y:base),end:CGPoint(x:0,y:base+606),options:[])
        ctx.restoreGState()
    }
    ctx.draw(logo,in:rect(91,62,87,87))
    line("Hey Mac",189,82,37,.bold,ink,kern:-0.7)
    wave(95,724,time,0.48 + 0.65*levels[Int((time*24).rounded())])
    ctx.saveGState()
    ctx.setAlpha(fade)
    let dx=92-28*(1-rise)
    line(String(format:"%02d",index+1)+"    /    "+scene.section.uppercased(),dx,222,21,.bold,blue,kern:2.4)
    let title=scene.title.split(separator:" ")
    // Break at the most balanced gap, keeping the chapter readable at mobile size.
    let split=(1..<title.count).min { a,b in
        abs(title[..<a].joined(separator:" ").count-title[a...].joined(separator:" ").count) <
        abs(title[..<b].joined(separator:" ").count-title[b...].joined(separator:" ").count)
    } ?? title.count
    for (i,part) in [title[..<split],title[split...]].enumerated() {
        line(part.joined(separator:" "),dx,270+Double(i)*78,73,.bold,ink,maxWidth:630,kern:-2)
    }
    ctx.setAlpha(fade*smooth((t-0.45)*1.9))
    fill(rect(dx,500,5,89),2.5,blue)
    line(scene.example,dx+23,501,36,.semibold,blue,maxWidth:610,kern:-0.5)
    line(scene.note,dx+23,558,25,.medium,muted,maxWidth:610)
    ctx.restoreGState()
    let y=427-9*sin(time*0.55)
    if scene.first==scene.second {
        card(scene.first,fade,f,1138,y)
    } else {
        card(scene.first,fade*(1-cross),min(1,2*f),1138,y)
        card(scene.second,fade*cross,max(0,2*f-1),1138,y)
    }
    let length=1416.0/Double(scenes.count)
    for i in scenes.indices {
        let x=92+Double(i)*length
        fill(rect(x,831,length-6,5),2.5,colour(0xc6d0f4))
        let amount=i<index ? 1 : (i==index ? f : 0)
        if amount>0 {fill(rect(x,831,(length-6)*amount,5),2.5,blue)}
    }
    FileHandle.standardOutput.write(buffer)
}
NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
var offset=0
for (index,scene) in scenes.enumerated() {
    let frames:[Int]
    switch args.last {
    case "preview": frames=[scene.frames/4,scene.frames*3/4]
    case "poster": frames=index==0 ? [43] : []
    default: frames=Array(0..<scene.frames)
    }
    for n in frames { autoreleasepool { frame(index,n,Double(offset+n)/24) } }
    offset+=scene.frames
}
