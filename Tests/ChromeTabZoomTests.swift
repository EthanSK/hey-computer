// Check proportional versus absolute Chrome zoom arithmetic; all values are in memory.
import Foundation

@main enum ChromeTabZoomTests {
    @MainActor static func main() {
        var checks = 0, failures = 0
        func check(_ condition: Bool, _ label: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL: \(label)") }
        }
        func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }

        // MARK: Chrome's arithmetic (Chromium page_zoom.cc presets and step rule).
        check(near(ChromeZoomMath.step(from: 1, .zoomIn, default: 1), 1.1), "100% steps in to 110%")
        check(near(ChromeZoomMath.step(from: 1, .zoomOut, default: 1), 0.9), "100% steps out to 90%")
        check(near(ChromeZoomMath.step(from: 1.03, .zoomIn, default: 1), 1.1), "an off-ladder factor steps to the next preset")
        check(near(ChromeZoomMath.step(from: 1.03, .zoomOut, default: 1), 1), "and back to the previous preset")
        check(near(ChromeZoomMath.step(from: 1.0999, .zoomIn, default: 1), 1.25), "within Chrome's level epsilon counts as on the preset")
        check(ChromeZoomMath.step(from: 5, .zoomIn, default: 1) == nil, "no step beyond 500%")
        check(ChromeZoomMath.step(from: 0.25, .zoomOut, default: 1) == nil, "no step below 25%")
        check(near(ChromeZoomMath.step(from: 1.1, .zoomIn, default: 1.2), 1.2), "a custom default joins the ladder")
        typealias Target = ChromeZoomMath.Target
        // Ethan's example: from 125%, “Zoom in 20” is 150%, “Set zoom 20” is 20% (refused here).
        check(ChromeZoomMath.target(.percent(.zoomIn, 20), original: 1.25, default: 1) == .factor(1.5), "125% + 20% = 150%")
        check(ChromeZoomMath.target(.absolute(20), original: 1.25, default: 1) == .outOfRange(20), "absolute 20% refused, not clamped")
        check(ChromeZoomMath.target(.percent(.zoomOut, 20), original: 1.25, default: 1) == .factor(1), "125% − 20% = 100%")
        check(ChromeZoomMath.target(.absolute(150), original: 1.25, default: 1) == .factor(1.5), "absolute 150%")
        check(ChromeZoomMath.target(.absolute(25), original: 1, default: 1) == .factor(0.25), "25% boundary included")
        check(ChromeZoomMath.target(.absolute(500), original: 1, default: 1) == .factor(5), "500% boundary included")
        check(ChromeZoomMath.target(.absolute(24), original: 1, default: 1) == .outOfRange(24), "24% refused")
        check(ChromeZoomMath.target(.absolute(501), original: 1, default: 1) == .outOfRange(501), "501% refused")
        check(ChromeZoomMath.target(.percent(.zoomOut, 100), original: 1, default: 1) == .outOfRange(0), "zoom out 100% is 0%, refused")
        check(ChromeZoomMath.target(.percent(.zoomIn, 400), original: 1.25, default: 1) == .outOfRange(625), "625% refused with the real number")
        check(ChromeZoomMath.target(.percent(.zoomIn, 10), original: 1.1, default: 1) == .factor(1.21), "percentages are proportional")
        check(ChromeZoomMath.target(.steps(.zoomIn, 3), original: 1.25, default: 1) == .factor(2), "three steps from 125% is 200%")
        check(ChromeZoomMath.target(.steps(.zoomIn, 1), original: 5, default: 1) == .atLimit(.zoomIn), "a step at 500% is at the limit")
        check(ChromeZoomMath.target(.steps(.zoomOut, 1), original: 0.25, default: 1) == .atLimit(.zoomOut), "a step at 25% is at the limit")
        check(ChromeZoomMath.target(.steps(.zoomIn, 3), original: 4, default: 1) == .factor(5), "steps stop at the end like Chrome's own")

        check(ChromeZoomMath.target(.steps(.zoomIn, 1), original: 1.25, default: nil) == .defaultUnavailable, "never invent missing default zoom")
        check(ChromeZoomMath.target(.percent(.zoomIn, 20), original: 1.25, default: nil) == .factor(1.5), "exact percentage does not need a default")
        check(ChromeZoomMath.target(.percent(.zoomIn, Int.max), original: 5, default: nil) == .outOfRange(5 * (1 + Double(Int.max) / 100) * 100), "huge amount refuses without integer overflow")
        check(ChromeZoomMath.target(.percent(.zoomIn, 3), original: 1.25, default: nil) == .factor(1.2875), "125% plus three percent is128.75%, not three steps")
        check(ChromeZoomWording.confirmed(1.2875, changed: true) == "Chrome zoom is now 128.75%", "feedback retains the verified fractional result")
        let domain = "hchat-zoom-defaults-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        PhraseList.seedDefaults(in: defaults)
        let aliases = defaults.dictionary(forKey: PhraseList.defaultsKey) as? [String: [String]] ?? [:]
        check(aliases[PhraseSlot.setZoomPhrase.rawValue]?.contains("Zoom") == true, "absolute Zoom is an editable row, not an optional spelling")
        var removed = aliases; removed[PhraseSlot.setZoomPhrase.rawValue] = []
        defaults.set(removed, forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: defaults)
        check((defaults.dictionary(forKey: PhraseList.defaultsKey) as? [String: [String]])?[PhraseSlot.setZoomPhrase.rawValue] == [], "deleted Zoom row stays deleted")
        let literal = PhrasePattern(slot: .setZoomPhrase, text: "Zoom", similar: false, dictionaries: .init())
        check(!literal.matches(in: ["zoom", "150"]).isEmpty, "absolute Zoom works with spellings off")
        let reserved = literal.reservingCustomValuePhrases(["Zoom 150 demo", "Please zoom 200"])
        check(reserved.matches(in: ["zoom", "150", "demo"]).isEmpty, "complete saved script retains ownership")
        check(reserved.awaitsCustomArgumentContinuation(["zoom", "150"]), "unfinished saved script retains ownership")
        check(!reserved.matches(in: ["zoom", "175"]).isEmpty, "independent new amount remains available")
        guard failures == 0 else { exit(1) }
        print("Chrome zoom math: \(checks) checks passed")
    }
}
