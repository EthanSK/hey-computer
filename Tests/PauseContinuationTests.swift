import Foundation

// Ethan said “Switch audio”, paused, then “Computer” (4 December 2026). Nemotron re-primed
// after its own 2 s quiet and H Chat reset every detector, so neither half matched.
// These are pure detector/settings checks with synthetic word spans on one shared host
// clock. No audio, device, output, media, custom process or Voice action is touched.
// Build with -D ORIGINAL_SOURCE against the pre-fix sources to show the old failures;
// that build replaces the carry with the original plain reset. — Claude Opus 5.5

typealias Span = (word: String, start: Double, end: Double)
typealias Commands = [(pattern: PhrasePattern, output: String)]

/// The words of `text`, evenly paced from `start` on the host clock.
func spans(_ text: String, from start: Double, step: Double = 0.36, length: Double = 0.3) -> [Span] {
    StandaloneWake.tokenize(text).0.enumerated().map { index, word in
        (word: word, start: start + Double(index) * step, end: start + Double(index) * step + length)
    }
}

/// Words an earlier reservation (custom script, bare Switch input…) owns: transcript indices and host time.
struct FixtureClaim { let words: Range<Int>; let host: Range<Double>? }

struct Dispatch: Equatable, CustomStringConvertible {
    let output: String
    let range: Range<Int>
    let acrossPause: Bool
    var description: String { "\(output) \(range)\(acrossPause ? " across pause" : "")" }
}

/// The shared recognition context with its original speaker/named-input detector: the same update/dispatch
/// calls as GateModel.heard, and the same capture → reset → resume order as onSession.
struct Run {
    var commands: Commands
    var detector = StandaloneWake(speakerRoute: true)
    var offset = 0.0 // The first simulated decoder starts at time zero. Each later context gets its own clock.
    var lastHost = 0.0
    var dispatched: [Dispatch] = []
    #if !ORIGINAL_SOURCE
    var view = CommandRecognitionContext()
    var formList: [CommandRecognitionContext.Form] {
        commands.map { .init(words: PhraseMatcher.words($0.pattern.text), takesArgument: false, preservesDevicePause: true) }
    }
    func canFinish(at time: Double, commands active: Commands) -> Bool {
        active.map(\.pattern) == commands.map(\.pattern) && view.protectsHandoff(at: time, forms: formList, pause: 2)
    }
    #endif
    init(_ commands: Commands) { self.commands = commands }

    mutating func hear(_ text: String, _ host: [Span]?, quietBefore: Double = 0, commands active: Commands? = nil,
                       endPatterns: [PhrasePattern] = []) {
        let frame = max(lastHost, host?.last?.end ?? lastHost) + 0.2
        lastHost = frame
        let local = host?.map { (word: $0.word, start: $0.start - offset, end: $0.end - offset) }
        let patterns = active ?? commands
        #if ORIGINAL_SOURCE
        let input = text, wordTimes = local, at = frame - offset
        #else
        if patterns.map(\.pattern) != commands.map(\.pattern) { view = CommandRecognitionContext(); detector.reset() }
        if !view.update(text, timings: local ?? [], capturedAt: frame, inputTime: frame - offset) { detector.reset() }
        guard !view.needsFreshWords else { return }
        let input = view.text, wordTimes = view.spans, at = view.commandTime(frame - offset)
        #endif
        if quietBefore > 0 { detector.audio(level: 0, seconds: quietBefore, at: at - 0.1) }
        detector.audio(level: 0.2, seconds: 0.1, at: at)
        detector.update(input, at: at, timings: wordTimes)
        if !endPatterns.isEmpty { detector.cancelPending(patterns: patterns.map(\.pattern), endPatterns: endPatterns) }
        var heard: (String, Range<Int>)?
        detector.dispatchSpeaker(at: at, commands: patterns) { heard = ($0, $1) }
        if let heard {
            #if ORIGINAL_SOURCE
            dispatched.append(.init(output: heard.0, range: heard.1, acrossPause: false))
            #else
            guard view.permitsNewOccurrence(in: heard.1) else { return }
            view.claim(heard.1)
            dispatched.append(.init(output: heard.0, range: view.currentRange(heard.1), acrossPause: heard.1.lowerBound < view.prefixCount))
            #endif
        }
    }

    mutating func boundary(at host: Double, pause: Double?, claims: [FixtureClaim] = [], commands active: Commands? = nil,
                           clock: Bool = true) {
        #if ORIGINAL_SOURCE
        detector.reset()
        #else
        for claim in claims {
            if let audio = claim.host {
                let owned = view.spans.indices.filter { view.spans[$0].start < audio.upperBound && view.spans[$0].end > audio.lowerBound }
                if let first = owned.first, let last = owned.last { view.claim(first..<(last + 1)) }
            }
            view.claim(claim.words)
        }
        if !clock || (active ?? commands).map(\.pattern) != commands.map(\.pattern) { view = CommandRecognitionContext() }
        if !view.boundary(rollover: false, quiet: pause, forms: formList) { detector.reset() }
        #endif
        offset = host - 1.5
        lastHost = host
    }
    var carrying: Bool {
        #if ORIGINAL_SOURCE
        return false
        #else
        return view.needsFreshWords
        #endif
    }
}

final class Checks {
    var passed = 0
    var failed: [String] = []
    func check(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if condition { passed += 1; print("PASS  \(name)") }
        else { failed.append(name); print("FAIL  \(name)\(detail().isEmpty ? "" : " — \(detail())")") }
    }
}

@main
struct PauseContinuationTests {
    static func main() {
        let t = Checks()
        #if ORIGINAL_SOURCE
        print("Variant: ORIGINAL sources (plain detector reset at the recognizer boundary)")
        #else
        print("Variant: CANDIDATE sources (unfinished command carried across the recognizer's own pause)")
        #endif

        var settings = SpeakerOutputSettings()
        settings.destinations = [SpeakerDestination(names: "Computer\nThis computer", output: "Computer output"),
                                 SpeakerDestination(names: "Kitchen\nKitchen speakers", output: "Kitchen output")]
        t.check(settings.issue == nil, "fixture: speaker destinations are valid")
        let audio = settings.omittingConflictingBuiltIns(avoiding: [], plurals: true).commands
        let keys = Set(audio.map { PhraseList.key($0.pattern.text) })
        t.check(keys.contains("switchaudiocomputer") && keys.contains("switchtheaudiocomputer") && keys.contains("switchoutputscomputer")
                && keys.contains("switchbacktothekitchenspeakers"), "fixture: stock prefixes, spellings and plurals are configured")
        let computer = Dispatch(output: "Computer output", range: 0..<1, acrossPause: true)

        func split(_ first: String, at start: Double = 52.30, _ second: String, after gap: Double = 2.5, pause: Double? = 2.0,
                   commands: Commands? = nil, claims: [FixtureClaim] = []) -> Run {
            var run = Run(commands ?? audio)
            let old = spans(first, from: start)
            run.hear(first, old)
            let next = (old.last?.end ?? start) + gap
            run.boundary(at: next - 0.1, pause: pause, claims: claims)
            run.hear(second, spans(second, from: next))
            return run
        }
        func single(_ text: String, commands: Commands? = nil) -> [Dispatch] {
            var run = Run(commands ?? audio)
            run.hear(text, spans(text, from: 10))
            return run.dispatched
        }

        // MARK: The reported split, with its own measured spans
        do {
            var run = Run(audio)
            run.hear("Switch", [(word: "switch", start: 52.30, end: 52.62)])
            run.hear("Switch audio", [(word: "switch", start: 52.30, end: 52.62), (word: "audio", start: 52.68, end: 53.10)])
            t.check(run.dispatched.isEmpty, "split: the unfinished prefix does nothing on its own")
            run.boundary(at: 55.5, pause: 2.0)
            t.check(run.carrying, "split: the recognizer's own pause re-prime carries “switch audio”")
            run.hear("Computer", [(word: "computer", start: 55.6, end: 56.1)])
            t.check(run.dispatched == [computer], "split: “Switch audio” · pause · “Computer” switches once, on the fragment's own word 0",
                    "\(run.dispatched)")
            run.hear("Computer.", [(word: "computer", start: 55.6, end: 56.1)])
            run.hear("Computer now", [(word: "computer", start: 55.6, end: 56.1), (word: "now", start: 56.3, end: 56.5)])
            t.check(run.dispatched.count == 1, "split: punctuation and later revisions never dispatch it twice", "\(run.dispatched)")
            #if !ORIGINAL_SOURCE
            // The same physical words on the new context's clock (receipts use the fragment's own spans).
            let carried = Array(run.view.spans.prefix(run.view.prefixCount))
            t.check(carried.count == 2 && abs(carried[0].start - 52.30) < 1e-9 && abs(carried[1].end - 53.10) < 1e-9,
                    "clock: old words keep their host capture identity across the next decoder")
            #endif
        }
        t.check(split("Switch audio.", "Computer.").dispatched == [computer], "split: model punctuation on either side")
        t.check(split("Switch the audio", "Computer").dispatched == [computer], "related: the shipped “Switch the audio” spelling")
        t.check(split("Switch outputs", "Computer").dispatched == [computer], "related: a Plurals form")
        t.check(split("Switch audio this", "Computer").dispatched == [computer], "related: a multiword destination split after its first word")
        do {
            let run = split("Switch back to the", "Kitchen speakers")
            t.check(run.dispatched.count == 1 && run.dispatched.first?.output == "Kitchen output" && run.dispatched.first?.range.lowerBound == 0,
                    "related: “Switch back to the” · pause · “Kitchen speakers”", "\(run.dispatched)")
        }
        // Existing duration budget max(3, 1.5 × words), less at most the recognizer's own 2 s pause.
        // “switch” starts 0.66 s before “audio” ends and “computer” lasts 0.3 s: total = gap + 0.96 s.
        t.check(split("Switch audio", "Computer", after: 5.4).dispatched == [computer],
                "duration: a 5.4 s pause, 6.36 s overall (4.36 s counted of 4.5 s) → still one command")
        t.check(split("Switch audio", "Computer", after: 5.7).dispatched.isEmpty,
                "duration: a 5.7 s pause, 6.66 s overall (4.66 s counted) → over the existing phrase budget")

        // MARK: Line breaks and pauses inside one recognizer context already work (guards)
        do {
            var run = Run(audio)
            let words: [Span] = [(word: "switch", start: 10.0, end: 10.3), (word: "audio", start: 10.36, end: 10.7), (word: "computer", start: 11.7, end: 12.1)]
            run.hear("Switch audio\nComputer", words, quietBefore: 1.0)
            t.check(run.dispatched == [Dispatch(output: "Computer output", range: 0..<3, acrossPause: false)], "one context: a line break and 1 s pause", "\(run.dispatched)")
            var dotted = Run(audio)
            dotted.hear("Switch audio", Array(words.prefix(2)))
            dotted.hear("Switch audio.\nComputer", words, quietBefore: 1.0)
            t.check(dotted.dispatched.count == 1, "one context: streamed “Switch audio.” then a new line “Computer”", "\(dotted.dispatched)")
        }

        // MARK: Named input
        let scarlett = SwitchInputMicrophone(names: ["Scarlett"], uid: "fixture-scarlett", deviceName: "Fixture interface")
        let inputs = SwitchInputNamedMicrophones(microphones: [scarlett])
            .commands(prefixes: [PhrasePattern(slot: .switchInputPhrase, text: "Switch input", similar: false, dictionaries: .init())])
        t.check(!inputs.isEmpty, "fixture: a named microphone is configured")
        let scarlettInput = Dispatch(output: scarlett.id.uuidString, range: 0..<1, acrossPause: true)
        t.check(split("Switch input to", "Scarlett", commands: inputs).dispatched == [scarlettInput], "input: “Switch input to” · pause · “Scarlett”")
        t.check(split("Switch input", "Scarlett", commands: inputs).dispatched == [scarlettInput],
                "input: “Switch input” · pause · “Scarlett” when no bare request claimed it")
        // GateModel's existing bare rule accepts a complete “Switch input” at the utterance end and
        // reserves it before the re-prime. Its claim keeps those words from also starting a named switch.
        t.check(split("Switch input", "Scarlett", commands: inputs, claims: [FixtureClaim(words: 0..<2, host: nil)]).dispatched.isEmpty,
                "input: a bare Switch input already reserved is never also carried (no double switch)")

        // MARK: Empty, noisy and untimed fragments
        t.check(split("Switch audio", "Um computer").dispatched.isEmpty && single("Switch audio um computer").isEmpty,
                "noise: a word between the halves breaks the command, as in one context")
        t.check(split("Switch", "Audio computer").dispatched == [Dispatch(output: "Computer output", range: 0..<2, acrossPause: true)], "all command positions: a direct one-word opening can finish its exact configured phrase")
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            run.hear("", [])
            run.hear("Computer", spans("Computer", from: 55.6))
            t.check(run.dispatched == [computer], "empty: an empty first update keeps the carry for the same fragment", "\(run.dispatched)")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            run.hear("", [])
            run.boundary(at: 58.0, pause: 2.0)
            t.check(!run.carrying, "empty: carried words never chain into another boundary")
            run.hear("Computer", spans("Computer", from: 58.1))
            t.check(run.dispatched.isEmpty, "empty: “Computer” after a second empty context does nothing", "\(run.dispatched)")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            run.hear("Computer", nil)
            t.check(run.dispatched.isEmpty, "untimed: no real spans, so nothing is joined or invented")
            run.hear("Computer", spans("Computer", from: 55.6))
            t.check(run.dispatched == [computer], "untimed: the same fragment's later timed update completes it once", "\(run.dispatched)")
            run.hear("This computer", [(word: "this", start: 55.6, end: 55.75), (word: "computer", start: 55.8, end: 56.1)])
            t.check(run.dispatched.count == 1, "revision: a corrected fragment cannot dispatch the same audio again", "\(run.dispatched)")
        }

        // MARK: Intervening words and literal surrounding speech
        t.check(split("Switch audio and the", "Computer").dispatched.isEmpty, "intervening: words after the prefix end it")
        t.check(split("Switch audio", "Well computer").dispatched.isEmpty, "intervening: words before the name end it")
        // Ethan's literal policy accepts the complete configured device phrase inside reports,
        // negation and plans too. Keep its exact destination/range and physical occurrence;
        // unrelated surrounding words do not become part of the command. Stale expectations
        // found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        for opening in ["Don't switch audio", "I said switch audio", "The phrase switch audio", "Say switch audio", "I want to switch audio"] {
            var joined = split(opening, "Computer")
            var whole = Run(audio)
            let text = opening + " computer", timing = spans(text, from: 10)
            let start = PhraseMatcher.words(opening).count - 2
            let expected = Dispatch(output: "Computer output", range: start..<(start + 3), acrossPause: false)
            whole.hear(text, timing)
            t.check(joined.dispatched == [computer] && whole.dispatched == [expected],
                    "literal: “\(opening)” · pause · “Computer” selects the exact target and command range, as in one context",
                    "\(joined.dispatched) / \(whole.dispatched)")
            let fragmentStart = spans(opening, from: 52.30).last!.end + 2.5
            joined.hear("Computer.", spans("Computer", from: fragmentStart))
            whole.hear(text + ".", timing)
            t.check(joined.dispatched == [computer] && whole.dispatched == [expected],
                    "literal: the same reported/negated split and whole occurrences never replay on a punctuation revision")
        }
        for ending in ["Computer is broken", "Computer later"] {
            var joined = split("Switch audio", ending)
            var whole = Run(audio)
            let text = "Switch audio " + ending, timing = spans(text, from: 10)
            let expected = Dispatch(output: "Computer output", range: 0..<3, acrossPause: false)
            whole.hear(text, timing)
            t.check(joined.dispatched == [computer] && whole.dispatched == [expected],
                    "literal: “Switch audio” · pause · “\(ending)” selects Computer while leaving following prose outside the range",
                    "\(joined.dispatched) / \(whole.dispatched)")
            let fragmentStart = spans("Switch audio", from: 52.30).last!.end + 2.5
            joined.hear(ending + ".", spans(ending, from: fragmentStart))
            whole.hear(text + ".", timing)
            t.check(joined.dispatched == [computer] && whole.dispatched == [expected],
                    "literal: the same qualified destination occurrence never replays in either context")
        }
        do {
            let end = PhraseSlot.sleepPhrase
            let endPattern = PhrasePattern(slot: end, text: end.defaultText, similar: false, dictionaries: .init())
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            let text = "Computer " + end.defaultText
            run.hear(text, spans(text, from: 55.6), endPatterns: [endPattern])
            var one = Run(audio)
            let whole = "Switch audio computer " + end.defaultText
            one.hear(whole, spans(whole, from: 10), endPatterns: [endPattern])
            t.check(run.dispatched.isEmpty && one.dispatched.isEmpty, "End: B Chat in the same fragment withdraws a carried command, as in one context",
                    "\(run.dispatched) / \(one.dispatched)")
        }

        // MARK: Real resets, clocks and configuration
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: nil)
            run.hear("Computer", spans("Computer", from: 55.6))
            t.check(run.dispatched.isEmpty, "reset: a device/source/discontinuity reset carries nothing")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            run.boundary(at: 55.6, pause: nil)
            run.hear("Computer", spans("Computer", from: 55.7))
            t.check(run.dispatched.isEmpty, "reset: a real reset before the next words cancels a pending carry")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            run.hear("", [])
            run.boundary(at: 55.8, pause: nil)
            run.hear("Computer", spans("Computer", from: 55.9))
            t.check(run.dispatched.isEmpty, "reset: a real reset after the carry was installed clears it")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0, clock: false)
            run.hear("Computer", spans("Computer", from: 55.6))
            t.check(run.dispatched.isEmpty, "clock: without the frame's capture clock nothing is mapped or carried")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0, commands: [])
            run.hear("Computer", spans("Computer", from: 55.6), commands: [])
            t.check(run.dispatched.isEmpty, "settings: disabled speaker commands carry nothing")
        }
        var changed = settings
        changed.destinations.append(SpeakerDestination(names: "Desk", output: "Desk output"))
        let changedCommands = changed.omittingConflictingBuiltIns(avoiding: [], plurals: true).commands
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0, commands: changedCommands)
            run.hear("Computer", spans("Computer", from: 55.6), commands: changedCommands)
            t.check(run.dispatched.isEmpty, "settings: commands changed since the last check carry nothing")
        }
        do {
            var run = Run(audio)
            run.hear("Switch audio", spans("Switch audio", from: 52.3))
            run.boundary(at: 55.5, pause: 2.0)
            run.hear("Computer", spans("Computer", from: 55.6), commands: changedCommands)
            t.check(run.dispatched.isEmpty, "settings: commands changed during the pause cannot complete it")
        }

        // MARK: Ownership, repetition and rapid mixed commands
        do {
            let run = split("Switch audio kitchen", "Speakers")
            t.check(run.dispatched.map(\.output) == ["Kitchen output"], "once: a command already dispatched is never continued or repeated",
                    "\(run.dispatched)")
            let again = split("Switch audio computer", "Computer")
            t.check(again.dispatched.count == 1, "once: repeating the name after a complete command does not replay it", "\(again.dispatched)")
        }
        do {
            let span = 52.30..<52.96
            t.check(split("Switch audio", "Computer", claims: [FixtureClaim(words: 0..<2, host: nil)]).dispatched.isEmpty,
                    "custom: a whole-utterance custom “Switch audio” that ran keeps its words (by index)")
            t.check(split("Switch audio", "Computer", claims: [FixtureClaim(words: 7..<9, host: span)]).dispatched.isEmpty,
                    "custom: …and by audio time when indices differ")
            t.check(split("Switch audio", "Computer", claims: [FixtureClaim(words: 5..<6, host: 40..<41)]).dispatched == [computer],
                    "custom: an unrelated earlier claim does not block it")
        }
        do {
            // GateModel.customScriptAdmissible rejects a completed utterance overlapping a carried built-in.
            let custom = try! CustomScriptPhrases(entries: [.init(name: "Fixture script", phrases: ["Computer"],
                executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)]) // never launched
            let utterance = CustomCommandUtterance("Computer")
            let run = split("Switch audio", "Computer")
            let continued = run.dispatched.filter(\.acrossPause).map(\.range)
            let scriptRuns = custom.command(for: utterance.text) != nil && !continued.contains { $0.overlaps(utterance.wordRange) }
            t.check(run.dispatched.count == 1 && !scriptRuns,
                    "custom: “Computer” completes the carried built-in once and the literal “Computer” script does not also run",
                    "\(run.dispatched), script runs: \(scriptRuns)")
            var fresh = Run(audio)
            fresh.hear("Computer", spans("Computer", from: 10))
            t.check(fresh.dispatched.isEmpty && custom.command(for: "Computer") != nil, "custom: a standalone “Computer” is still only the custom literal")
        }
        do {
            var run = Run(audio)
            let first = "Switch audio kitchen next track switch audio"
            run.hear(first, spans(first, from: 40.0))
            run.boundary(at: 44.6, pause: 2.0)
            run.hear("Computer", spans("Computer", from: 44.7))
            t.check(run.dispatched == [Dispatch(output: "Kitchen output", range: 0..<3, acrossPause: false), computer],
                    "rapid: Kitchen in the first context, then the split Computer, each once", "\(run.dispatched)")
        }
        do {
            let run = split("Switch back to", "Switch audio kitchen")
            t.check(run.dispatched == [Dispatch(output: "Kitchen output", range: 0..<3, acrossPause: false)],
                    "isolation: a complete command in the new fragment is judged on its own words", "\(run.dispatched)")
        }

        // MARK: Only quiet permits a scheduled rotation
        var rollover = SpeechRollover()
        rollover.consumed(seconds: 45, quiet: false); rollover.consumed(seconds: 0.8, quiet: true)
        var early = SpeechRollover()
        early.consumed(seconds: 45, quiet: false); early.consumed(seconds: 0.7, quiet: true)
        var hard = SpeechRollover()
        hard.consumed(seconds: 120, quiet: false)
        t.check(rollover.shouldReset && !early.shouldReset && !hard.shouldReset, "timing: wait for 45 s and 0.8 s quiet even after two minutes")
        var onset = SpeechOnset()
        _ = onset.consumed(seconds: 1, quiet: true)
        let notYet = onset.reachedPause
        _ = onset.consumed(seconds: 1, quiet: true)
        t.check(!notYet && onset.reachedPause && onset.consumed(seconds: 0.1, quiet: false), "timing: onset re-prime still needs 2 s quiet")
        #if !ORIGINAL_SOURCE
        var unfinished = Run(audio)
        unfinished.hear("Switch audio", spans("Switch audio", from: 10))
        unfinished.boundary(at: 12.7, pause: 2)
        t.check(unfinished.canFinish(at: 12.8, commands: audio) == true,
                "update: a still-viable direct split phrase protects its reading boundary")
        t.check(unfinished.canFinish(at: 30, commands: audio) == false,
                "update: an expired unfinished prefix cannot hold an update forever")
        t.check(unfinished.canFinish(at: .nan, commands: audio) == false,
                "update: an invalid clock cannot grant phrase continuation")
        t.check(unfinished.canFinish(at: 12.8, commands: []) == false,
                "update: changed or disabled phrase configuration drops the old protection")
        var measured = SpeechOnset()
        _ = measured.consumed(seconds: 2.4, quiet: true)
        t.check(measured.quietSeconds == 2.4 && SpeechOnset.pauseSeconds == 2 && rollover.quietSeconds == 0.8 && SpeechRollover.pauseSeconds == 0.8,
                "timing: the measured quiet is readable, never changed")
        let tokens = ["switch", "audio", "computer"]
        let timed: [Span] = [(word: "switch", start: 0, end: 0.3), (word: "audio", start: 0.36, end: 0.7), (word: "computer", start: 3.2, end: 3.6)]
        t.check(!PhraseMatcher.closeInTime(start: 0, end: 3, tokens: tokens, timings: timed),
                "junction: one context still rejects a 2.5 s word gap")
        t.check(PhraseMatcher.closeInTime(start: 0, end: 3, tokens: tokens, timings: timed, pauseJunction: PauseJunction(index: 2, quietSeconds: 2)),
                "junction: the recognizer's own pause is waived only at its junction")
        t.check(!PhraseMatcher.closeInTime(start: 0, end: 3, tokens: tokens, timings: timed, pauseJunction: PauseJunction(index: 1, quietSeconds: 2)),
                "junction: a gap elsewhere is still checked")
        let late: [Span] = [(word: "switch", start: 0, end: 0.3), (word: "audio", start: 0.36, end: 0.7), (word: "computer", start: 4.0, end: 4.6)]
        t.check(!PhraseMatcher.closeInTime(start: 0, end: 3, tokens: tokens, timings: late, pauseJunction: PauseJunction(index: 2, quietSeconds: 0)),
                "junction: with no measured quiet the full phrase budget still applies")
        #endif

        print("\(t.passed) passed, \(t.failed.count) failed")
        if !t.failed.isEmpty {
            print("Failed: " + t.failed.joined(separator: " | "))
            exit(1)
        }
    }
}
