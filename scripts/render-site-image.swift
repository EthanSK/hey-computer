import AppKit
import SwiftUI

// Build alongside HChatAppearance.swift. The same native voice artwork is
// rendered at web resolution, independently of the screen or system appearance.
@main @MainActor
enum SiteImages {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let font = directory.appendingPathComponent("hey-computer.otf")
        guard CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil),
              let name = CTFontManagerCreateFontDescriptorsFromURL(font as CFURL) as? [CTFontDescriptor],
              let face = name.first, let postscript = CTFontDescriptorCopyAttribute(face, kCTFontNameAttribute) as? String
        else { fatalError("Missing Hey Computer display font") }

        func write(_ name: String, _ view: some View, scale: CGFloat = 1) throws {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
            renderer.scale = scale
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { fatalError("Could not render \(name)") }
            try data.write(to: directory.appendingPathComponent(name))
        }

        try write("voice.png", VoiceWave().frame(width: 720, height: 352), scale: 2.5)
        try write("echo.png", VoiceWave(shape: .echo).frame(width: 160, height: 62), scale: 3)
        try write("og.png", card(face: postscript, slogan: CommandLine.arguments[2]))
    }

    // Keep the wordmark and the two phrases together inside the square crop.
    private static func card(face: String, slogan: String) -> some View {
        ZStack {
            LinearGradient(colors: [.white, .white, HChatInk.paper], startPoint: .topLeading, endPoint: .bottomTrailing)
            VoiceWave().frame(width: 600, height: 366).offset(x: 608, y: -102)
            VoiceWave(shape: .echo).frame(width: 454, height: 248).offset(x: -541, y: 136)
            VStack(spacing: 0) {
                Text("Hey Computer").font(.custom(face, size: 78))
                    .tracking(-1).foregroundStyle(LinearGradient(gradient: HChatInk.gradient,
                        startPoint: .top, endPoint: .bottom))
                    .lineLimit(1).minimumScaleFactor(0.82).padding(.bottom, 24)
                Text(slogan)
                    .font(.custom(face, size: 40)).tracking(-0.6)
                    .foregroundStyle(HChatInk.midnight).padding(.bottom, 32)
                Text("Control apps, calls, music and lights\nwith local voice commands.")
                    .font(.system(size: 29, weight: .medium)).foregroundStyle(HChatInk.slate)
            }
            .foregroundStyle(HChatInk.midnight).multilineTextAlignment(.center)
            .frame(width: 640).padding(.bottom, 18)
        }
        .frame(width: 1200, height: 630).clipped()
    }
}
