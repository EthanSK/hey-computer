// H Chat's menu label uses the app-icon H; build.sh derives both status masks from AppIcon.svg. — GPT-6.1 Sol
import AppKit
import SwiftUI

// Native template rendering supplies white or dark ink without changing the user's appearance. — GPT-6.1 Sol
struct MenuBarIcon: View {
    let enabled: Bool
    var bundle: Bundle = .main

    var body: some View {
        Image(nsImage: image)
            .renderingMode(.template)
            .accessibilityLabel("Hey Mac")
    }

    private var image: NSImage {
        if bundle.bundleURL == Bundle.main.bundleURL {
            return enabled ? Self.enabledImage : Self.disabledImage
        }
        return Self.loadImage(enabled: enabled, bundle: bundle)
    }

    private static let enabledImage = loadImage(enabled: true, bundle: .main)
    private static let disabledImage = loadImage(enabled: false, bundle: .main)

    // Load generated PNGs explicitly and cache both resolutions instead of reloading on transcription updates. — GPT-6.1 Sol
    private static func loadImage(enabled: Bool, bundle: Bundle) -> NSImage {
        let name = enabled ? "MenuBarEnabled" : "MenuBarDisabled"
        let image: NSImage
        if let url = bundle.url(forResource: name, withExtension: "png"), let artwork = NSImage(contentsOf: url) {
            if let retinaURL = bundle.url(forResource: name + "@2x", withExtension: "png"),
               let data = try? Data(contentsOf: retinaURL),
               let retina = NSBitmapImageRep(data: data) {
                retina.size = NSSize(width: 18, height: 18)
                artwork.addRepresentation(retina)
            }
            image = artwork
        } else {
            NSLog("Hey Mac menu artwork missing: %@", name)
            image = NSImage(systemSymbolName: enabled ? "waveform.circle.fill" : "waveform.circle",
                            accessibilityDescription: "Hey Mac") ?? NSImage(size: NSSize(width: 18, height: 18))
        }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }
}
