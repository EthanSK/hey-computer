// Only the Command microphone meter observes these publications. Actual input
// RMS/peak readings never invalidate the transcript or whole window. — GPT-6.1 Sol
import Combine
import Foundation

@MainActor final class AudioMeter: ObservableObject {
    struct Display: Equatable {
        var rmsDBFS: Double?
        var shownDBFS = MicrophoneMeterScale.minimumDBFS
        var peakDBFS: Double?
        var clipping = false
        var duringStartup = false
    }
    @Published private(set) var display = Display()
    struct Publication {
        let sequence: Int
        let capturedAt: Double
        let publishedAt: Double
        let windowStartedAt: Double
    }
    // Ethan asked to separate capture delay from display delay. Fixed-size,
    // passive counters use the existing sample clock and native display pass;
    // they never capture audio, publish UI state, schedule work or log levels. — GPT-6.1 Sol
    @MainActor final class Timing {
        struct Summary {
            private(set) var count = 0
            private(set) var total = 0.0
            private(set) var minimum = Double.infinity
            private(set) var maximum = 0.0
            mutating func add(_ seconds: Double) {
                let milliseconds = seconds * 1_000
                count += 1; total += milliseconds
                minimum = min(minimum, milliseconds); maximum = max(maximum, milliseconds)
            }
            var fields: [String: Any] {
                ["count": count, "totalMs": total,
                 "meanMs": count > 0 ? total / Double(count) as Any : NSNull(),
                 "minMs": count > 0 ? minimum as Any : NSNull(),
                 "maxMs": count > 0 ? maximum as Any : NSNull()]
            }
        }
        struct Draws {
            var publicationToDraw = Summary()
            var captureToDraw = Summary()
            var firstCallbackToDraw = Summary()
            mutating func add(_ sample: Publication, at now: Double) {
                publicationToDraw.add(now - sample.publishedAt)
                captureToDraw.add(now - sample.capturedAt)
                firstCallbackToDraw.add(now - sample.windowStartedAt)
            }
            var fields: [String: Any] {
                ["publicationToDisplayPass": publicationToDraw.fields, "readingToDisplayPass": captureToDraw.fields,
                 "firstCallbackToDisplayPass": firstCallbackToDraw.fields]
            }
        }
        private var sequence = 0
        private var drawnSequence = 0
        private(set) var captureToPublication = Summary()
        private(set) var sampleWindow = Summary()
        private(set) var lateOrRevealed = Summary()
        private(set) var foreground = Draws()
        private(set) var background = Draws()
        func published(capturedAt: Double, at now: Double, windowStartedAt: Double? = nil) -> Publication? {
            let first = windowStartedAt ?? capturedAt
            guard first.isFinite, capturedAt.isFinite, now.isFinite, first <= capturedAt, capturedAt <= now else { return nil }
            sequence += 1; captureToPublication.add(now - capturedAt)
            sampleWindow.add(capturedAt - first)
            return .init(sequence: sequence, capturedAt: capturedAt, publishedAt: now, windowStartedAt: first)
        }
        func drawn(_ sample: Publication, at now: Double, foreground isForeground: Bool) {
            guard sample.sequence > drawnSequence, sample.sequence <= sequence,
                  sample.windowStartedAt.isFinite, sample.capturedAt.isFinite, sample.publishedAt.isFinite, now.isFinite,
                  sample.windowStartedAt <= sample.capturedAt, sample.capturedAt <= sample.publishedAt, sample.publishedAt <= now else { return }
            drawnSequence = sample.sequence
            // A retained frame first painted after a hidden interval is not
            // proof of a blocked UI. Keep late/revealed observations separate,
            // rather than silently deleting them or blaming the renderer. — GPT-6.1 Sol
            if now - sample.publishedAt > MicrophoneMeterScale.maximumReadingAge {
                lateOrRevealed.add(now - sample.windowStartedAt)
                return
            }
            if isForeground { foreground.add(sample, at: now) }
            else { background.add(sample, at: now) }
        }
        var fields: [String: Any] {
            ["readingToPublication": captureToPublication.fields, "callbackSampleWindow": sampleWindow.fields,
             "visibleForegroundBar": foreground.fields, "visibleBackgroundBar": background.fields,
             "lateOrRevealedDisplay": lateOrRevealed.fields]
        }
    }
    let timing = Timing()
    private(set) var publication: Publication?
    private var previousCapture: Double?
    private var peakUntil = -Double.infinity
    private var clipUntil = -Double.infinity

    // Refactor of AudioMeter.show’s percentage easing. Rise is immediate; fall is
    // measured in dB per second. Peak/clip hold keeps the original capture clock.
    // No timer, sleep, recognition change or additional UI-task producer. — GPT-6.1 Sol
    var artworkLevel: ((VoicePowers?) -> Void)?
    var micLightLevel: ((Double) -> Void)?
    func show(_ reading: InputAudioLevel, now: Double = ProcessInfo.processInfo.systemUptime, duringStartup: Bool = false) {
        if let previousCapture, reading.capturedAt < previousCapture { return }
        guard reading.isValid, reading.capturedAt <= now,
              now - reading.capturedAt <= MicrophoneMeterScale.maximumReadingAge,
              let db = reading.rmsDBFS else { reset(); return }
        let elapsed = max(0, reading.capturedAt - (previousCapture ?? reading.capturedAt))
        previousCapture = reading.capturedAt
        if !duringStartup {
            micLightLevel?(db)
            artworkLevel?(reading.bandPower)
        }
        let target = min(0, max(MicrophoneMeterScale.minimumDBFS, db))
        var next = display
        next.duringStartup = duringStartup
        next.rmsDBFS = db
        next.shownDBFS = db.isFinite ? max(target, display.shownDBFS - MicrophoneMeterScale.releaseDBPerSecond * elapsed)
            : MicrophoneMeterScale.minimumDBFS
        let expires = reading.peakCapturedAt + MicrophoneMeterScale.peakHoldSeconds
        if let peak = reading.peakDBFS, peak.isFinite, peak >= MicrophoneMeterScale.minimumDBFS, expires > now {
            let higher = next.peakDBFS.map { peak >= $0 } ?? true
            if higher || peakUntil <= now {
                next.peakDBFS = peak; peakUntil = expires
            }
        } else if peakUntil <= now { next.peakDBFS = nil }
        if reading.peakAmplitude >= 1, expires > now { clipUntil = max(clipUntil, expires) }
        next.clipping = clipUntil > now
        if next != display {
            publication = timing.published(capturedAt: reading.capturedAt, at: now, windowStartedAt: reading.windowStartedAt)
            display = next
        }
    }
    func reset() {
        artworkLevel?(nil)
        previousCapture = nil; peakUntil = -.infinity; clipUntil = -.infinity
        publication = nil
        if display != Display() { display = Display() }
    }
}
