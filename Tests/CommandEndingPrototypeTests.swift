import Foundation

// Inert real-owner witnesses. Timed frames are synthetic, never captured from or sent to a device. — GPT-6.2 Astra
@main enum Probe {
    typealias Span = SpeechOccurrenceTimings.Span
    static var tests = 0, failures = 0
    static func check(_ ok: Bool, _ name: String) {
        tests += 1
        if !ok { print("FAIL", name); failures += 1 }
    }
    static func form(_ slot: PhraseSlot, _ text: String) -> PhrasePattern {
        .init(slot: slot, text: text, similar: false, dictionaries: .init())
    }
    static func spans(_ text: String, gapAt: Int? = nil, gap: Double = 0) -> [Span] {
        PhraseMatcher.words(text).enumerated().map {
            let start = 1 + Double($0.offset) * 0.1 + ($0.offset >= (gapAt ?? Int.max) ? gap : 0)
            return ($0.element, start, start + 0.1)
        }
    }
    static let pause = form(.pauseMusicPhrase, "Pause music")
    static let zoom = form(.zoomInPhrase, "Zoom in")
    static let volume = form(.spotifyVolumePhrase, "Spotify volume")
    static let named = PhrasePattern(text:"Switch input fixture", similar:false, targetOwner:"input:fixture")
    static let speaker = PhrasePattern(text:"Switch audio fixture", similar:false, targetOwner:"speaker:fixture")
    static let open = form(.openAppPhrase, "Open app")
    static let chat = form(.showChatPhrase, "Show chat")
    static let registry = [pause,zoom,volume,named,speaker,open,chat]
    static func sequence(_ text: String, _ clock: [Span], extra: [Range<Int>] = [], patterns: [PhrasePattern] = registry,
                         keys: Set<String> = Set(registry.map(\.endKey)), deny: Bool = false,
                         start: Int? = nil, counts: Set<String> = [zoom.endKey]) -> DirectCommandSequence {
        let args = ValueArgumentEvidence.arguments(in: text, timings: clock, patterns: patterns)
        return .init(text: text, timings: clock, patterns: patterns, arguments: args,
                     refusing: deny ? args : [], timing: keys, additional: extra, counts: counts,
                     utteranceStart: start)
    }
    struct Fixed {
        var owner = StandaloneWake()
        var pattern: PhrasePattern
        init(_ pattern: PhrasePattern = pause) { self.pattern = pattern }
        mutating func feed(_ text: String, _ clock: [Span], _ sequence: DirectCommandSequence,
                           q: Double = 0, progress: Double? = nil, now: Double = 10, first: Bool = true, final: Bool = false) -> [Range<Int>] {
            if first { owner.audio(level: 0.2, seconds: 0.1, at: clock.last?.end) }
            if q > 0 { owner.audio(level: 0, seconds: q, at: progress ?? (clock.last!.end + q)) }
            owner.update(text, at: now, timings: clock, commandSequence: sequence)
            _ = owner.poll(at: now, phrase: pattern.text, similar: false, patterns:[pattern],
                           collectOccurrences:true, utteranceEnded:final)
            return owner.occurrences.map(\.words)
        }
    }
    static func main() throws {
        let text = "conversation Pause music", a = spans(text), sequenceA = sequence(text, a)
        var literal = Fixed()
        check(literal.feed(text, a, sequence(text,a,keys:[])) == [1..<3], "literal default")
        var continuedBefore = Fixed()
        check(continuedBefore.feed(text,a,sequence(text,a,start:0),q:0.31) == [1..<3],
              "a trailing gap is enough after continuous preceding speech")
        var gappedBefore = Fixed()
        let before = spans(text,gapAt:1,gap:0.3)
        check(gappedBefore.feed(text,before,sequence(text,before,start:0),q:0.31) == [1..<3],
              "measured gaps before and after admit the complete command")
        var justBefore = Fixed()
        let shortBefore = spans(text,gapAt:1,gap:0.299)
        check(justBefore.feed(text,shortBefore,sequence(text,shortBefore,start:0),q:0.31) == [1..<3],
              "a 299ms preceding gap is irrelevant")
        let chainWithJoiner = "Pause music and Zoom in", chainClock = spans(chainWithJoiner)
        let chainSequence = sequence(chainWithJoiner,chainClock,start:0)
        var firstInChain = Fixed(), lastInChain = Fixed(zoom)
        check(firstInChain.feed(chainWithJoiner,chainClock,chainSequence) == [0..<2],
              "a complete next command ends its predecessor without an intervening pause")
        check(lastInChain.feed(chainWithJoiner,chainClock,chainSequence) == [3..<5],
              "a complete adjacent chain tail does not wait for quiet")
        check(lastInChain.feed(chainWithJoiner,chainClock,chainSequence,q:0.31,first:false).isEmpty,
              "a complete dispatched chain tail does not replay on quiet")
        let music = form(.playMusicPhrase, "Play music")
        let audioChain = "Switch audio fixture play music", audioClock = spans(audioChain)
        let audioSequence = sequence(audioChain,audioClock,patterns:[speaker,music],
                                     keys:[speaker.endKey,music.endKey],start:0)
        var audioRoute = Fixed(speaker), audioTail = Fixed(music)
        check(audioRoute.feed(audioChain,audioClock,audioSequence) == [0..<3], "complete Play music closes Switch audio")
        check(audioTail.feed(audioChain,audioClock,audioSequence) == [3..<5], "adjacent Play music runs immediately without quiet")
        let farClock = spans(audioChain,gapAt:3,gap:10)
        var distantTail = Fixed(music)
        check(distantTail.feed(audioChain,farClock,sequence(audioChain,farClock,patterns:[speaker,music],
                 keys:[speaker.endKey,music.endKey],start:0)).isEmpty, "a command ten seconds later is not part of the chain")
        let proseTail = audioChain + " trivia", proseClock = spans(proseTail)
        var completeTail = Fixed(music)
        check(completeTail.feed(proseTail,proseClock,sequence(proseTail,proseClock,patterns:[speaker,music],
                 keys:[speaker.endKey,music.endKey],start:0)) == [3..<5], "later prose cannot undo an already-complete chain")
        let soloWithProse = "Play music trivia", soloClock = spans(soloWithProse)
        var solo = Fixed(music)
        check(solo.feed(soloWithProse,soloClock,sequence(soloWithProse,soloClock,patterns:[music],
                 keys:[music.endKey],start:0)).isEmpty, "standalone speech still needs its own ending")
        let embeddedChain = "discuss " + audioChain, embeddedClock = spans(embeddedChain)
        var embeddedTail = Fixed(music)
        check(embeddedTail.feed(embeddedChain,embeddedClock,sequence(embeddedChain,embeddedClock,patterns:[speaker,music],
                 keys:[speaker.endKey,music.endKey],start:0)) == [4..<6], "a complete chain needs no leading gap")
        let falseChainClock = spans(embeddedChain,gapAt:4,gap:0.4)
        var standaloneAfterMention = Fixed(music)
        check(standaloneAfterMention.feed(embeddedChain,falseChainClock,sequence(embeddedChain,falseChainClock,
                 patterns:[speaker,music],keys:[speaker.endKey,music.endKey],start:0)) == [4..<6],
              "a complete adjacent pair remains a chain with a measured internal gap")
        let countedChain = "Zoom in three times Pause music", countedClock = spans(countedChain)
        let countedSequence = sequence(countedChain,countedClock,start:0)
        var countedTail = Fixed()
        check(countedTail.feed(countedChain,countedClock,countedSequence) == [4..<6], "valid enabled repeat words belong to the adjacent predecessor")
        let signedCount = "Zoom in -three times Pause music", signedClock = spans(signedCount)
        var unrelatedTail = Fixed()
        check(unrelatedTail.feed(signedCount,signedClock,sequence(signedCount,signedClock,start:0)).isEmpty,
              "a signed invalid repeat cannot establish chain ownership")
        var repeatDisabled = Fixed()
        check(repeatDisabled.feed(countedChain,countedClock,sequence(countedChain,countedClock,start:0,counts:[])).isEmpty,
              "disabled repetitions cannot supply a link through count words")
        let invalidNext = "Pause music Play music zero times", invalidNextClock = spans(invalidNext)
        var refusedNext = Fixed()
        check(refusedNext.feed(invalidNext,invalidNextClock,sequence(invalidNext,invalidNextClock,patterns:[pause,music],
                 keys:[pause.endKey,music.endKey],start:0,counts:[music.endKey])).isEmpty,
              "a next command refused by the repeat owner cannot end the predecessor")
        let rewind = form(.rewindVideoPhrase, "Rewind video"), playVideo = form(.playVideoPhrase, "Play video")
        let rewindChain = "Rewind video twenty Play video", rewindClock = spans(rewindChain)
        let rewindSequence = sequence(rewindChain,rewindClock,patterns:[rewind,playVideo],
                                      keys:[rewind.endKey,playVideo.endKey],start:0)
        var rewindHead = Fixed(rewind), rewindTail = Fixed(playVideo)
        check(rewindHead.feed(rewindChain,rewindClock,rewindSequence) == [0..<3], "known Play video closes the unitless twenty-second rewind")
        check(rewindTail.feed(rewindChain,rewindClock,rewindSequence) == [3..<5], "completed rewind can establish its adjacent chain tail")
        var unknownBeginning = Fixed()
        check(unknownBeginning.feed("Pause music",spans("Pause music"),
              sequence("Pause music",spans("Pause music")),q:0.31) == [0..<2],
              "only the measured ending is required after a reset")
        var independent = Fixed()
        check(independent.feed(text, a, sequence(text,a,keys:[volume.endKey])) == [1..<3], "independent option")
        var tail = Fixed()
        check(tail.feed(text, a, sequenceA, final:true).isEmpty, "genuine final alone insufficient")
        check(tail.feed(text, a, sequenceA, q:0.299, now:9999, first:false).isEmpty, "299ms even with wall jump")
        check(tail.feed(text, a, sequenceA, q:0.001, now:10000, first:false).isEmpty, "quiet with regressed decoder cannot authorize")
        check(tail.feed(text, a, sequenceA, q:0.001, progress:a.last!.end+0.300, first:false) == [1..<3], "exact three tenths")
        check(tail.feed(text, a, sequenceA, q:0.5, first:false).isEmpty,"no duplicate")
        for interval in [0.0, 0.15, 0.299, 0.3, 0.5] {
            let text = "Pause music before this ends", c = spans(text,gapAt:2,gap:interval)
            var f = Fixed()
            check(f.feed(text,c,sequence(text,c),q:0.9).count == (interval >= 0.3 ? 1 : 0),"continued or gapped conversation \(interval)")
        }
        let chain = "Pause music Spotify volume plus ten Zoom in"
        let c = spans(chain), seq = sequence(chain,c)
        var f = Fixed(), z = Fixed(zoom)
        for partial in ["Pause music Spotify", "Pause music Spotify volume", "Pause music Spotify volume plus"] {
            let p = spans(partial)
            check(f.feed(partial,p,sequence(partial,p)).isEmpty, "incomplete next \(partial)")
        }
        check(f.feed(chain,c,seq) == [0..<2], "full typed next closes fixed")
        var v = SpotifyCommandVolumePhrase()
        v.audio(level:0.2,seconds:0.1,at:c.last!.end)
        v.update(chain,at:30,timings:c,commandSequence:seq)
        check(v.poll(at:30,prefixes:[volume]).map(\.range) == [2..<6],"fixed closes full typed amount")
        check(z.feed(chain,c,seq) == [6..<8], "complete fixed tail runs immediately after the complete typed argument")
        check(z.feed(chain,c,seq,q:0.31,first:false).isEmpty,"typed-chain tail executes once")
        check(f.feed(chain,c,seq,q:0.31,first:false).isEmpty && v.poll(at:31,prefixes:[volume]).isEmpty, "chain predecessor dedup")
        for text in ["Pause music Spotify volume plus", "Pause music Spotify volume 999", "Pause music Open app", "Pause music Show chat", "Pause music you know Zoom in"] {
            var f = Fixed(); let c = spans(text)
            check(f.feed(text,c,sequence(text,c),q:1).isEmpty, "unsafe delimiter \(text)")
        }
        let pair = "Pause music Spotify volume plus ten"
        var blocked = Fixed()
        check(blocked.feed(pair,spans(pair),sequence(pair,spans(pair),deny:true)).isEmpty,"contested amount not delimiter")
        var conflict = Fixed()
        let tie = "Pause music Zoom in", tied = registry + [form(.playVideoPhrase,"Zoom in")]
        check(conflict.feed(tie,spans(tie),sequence(tie,spans(tie),patterns:tied)).isEmpty,"conflicted tie not delimiter")
        var repeated = Fixed()
        let twice = "Pause music Pause music", twiceClock = spans(twice), twiceSeq = sequence(twice,twiceClock)
        check(repeated.feed(twice,twiceClock,twiceSeq) == [0..<2, 2..<4],"adjacent equal owners stay distinct")
        check(repeated.feed(twice,twiceClock,twiceSeq,q:0.31,first:false).isEmpty,"either same-owner occurrence cannot replay")
        var counted = Fixed(zoom); let count = "Zoom in three Pause music"
        check(counted.feed(count,spans(count),sequence(count,spans(count))) == [0..<2],"percentage stays with its zoom owner")
        var percentTail = Fixed()
        check(percentTail.feed(count,spans(count),sequence(count,spans(count),start:0)) == [3..<5],
              "the following command connects across a valid percentage without treating it as a repeat")
        for command in [named, speaker] {
            let speech = "Pause music " + command.text, spans = spans(speech), seq = sequence(speech,spans)
            var prev = Fixed(), dest = Fixed(command)
            check(prev.feed(speech,spans,seq) == [0..<2], "complete destination delimits")
            check(dest.feed(speech,spans,seq) == [2..<5], "complete chain destination runs immediately")
            check(dest.feed(speech,spans,seq,q:0.31,first:false).isEmpty, "destination does not replay")
        }
        var revised = SpotifyCommandVolumePhrase()
        let plus = "Spotify volume plus ten", minus = "Spotify volume minus twenty"
        for revision in [plus, minus] {
            let r = spans(revision)
            revised.audio(level:0.1,seconds:0.1,at:r.last!.end)
            revised.update(revision, at:11, timings:r,commandSequence:sequence(revision,r))
            check(revised.poll(at:11,prefixes:[volume]).isEmpty,"pending no revision effect")
        }
        revised.endUtterance()
        revised.audio(level:0,seconds:0.31,at:spans(minus).last!.end+0.31)
        let typed = revised.poll(at:12,prefixes:[volume])
        print("actual single typed result",typed.map(\.value))
        check(typed.count == 1 && typed.first?.range == 0..<4 && !typed[0].revised, "one final corrected amount")
        check(revised.poll(at:13,prefixes:[volume]).isEmpty,"no duplicate after unchanged quiet")
        let app = AppCandidate(id:"probe",names:["Fixture"],url:nil,pid:12)
        for valid in [false,true] {
            let speech = "Pause music Open app Fixture", t = spans(speech)
            var appOwner = AppCommandDetector()
            appOwner.audio(level:0.2,seconds:0.1,at:t.last!.end)
            appOwner.update(speech,at:30,timings:t)
            let candidates = appOwner.poll(switchPrefixes:[],openPrefixes:[open],immediateSwitchNames:["Fixture"])
            let resolved = candidates.filter { AppCommandPlanner.decideRunning($0,running:valid ? [app] : []) == .activate(app) }.compactMap(\.wordRange)
            var prev = Fixed()
            check(candidates.count == 1 && resolved.count == (valid ? 1 : 0),"actual app owner and resolver")
            check(prev.feed(speech,t,sequence(speech,t,extra:resolved)).count == (valid ? 1 : 0),"only resolved app may close")
        }
        let saved = try CustomScriptPhrases(entries:[.init(name:"probe",phrases:["Fixture action"],executable:"/never-run",arguments:nil,workingDirectory:nil)])
        let raw = "Pause music Fixture action", tr = spans(raw)
        let known = saved.textOccurrences(in: .init(raw))
        check(known.map(\.wordRange) == [2..<4],"exact saved occurrence from registry")
        var prev = Fixed()
        check(prev.feed(raw,tr,sequence(raw,tr,extra:known.map(\.wordRange))) == [0..<2],"supplied exact saved occurrence")
        var custom = TimedCustomSpeech()
        let name = "Fixture action", t = spans(name)
        let matches: (String)->Bool = { saved.command(for:$0) != nil }
        custom.update(name,timings:t,matches:matches,registry:saved)
        let first = custom.completed(through:t.last!.end,quietFinals:[.init(name)],matches:matches,registry:saved)
        let second = custom.completed(through:t.last!.end+0.31,quietFinals:[],matches:matches,registry:saved)
        print("actual saved final deliveries before/after threshold",first.count,second.count)
        check(first.count == 1 && second.count == 0, "one-shot custom evidence, naive after-poll hold would lose it")
        var title = ShowChatPhrase()
        let namedChat = "Show chat Pause music", ts = spans(namedChat)
        title.audio(level:0.2,seconds:0.1,at:ts.last!.end); title.update(namedChat,at:30,patterns:[chat],timings:ts)
        check(title.poll(finalized:false,at:30,words:PhraseMatcher.words(namedChat)) == nil, "title requires genuine owner")
        let requested = title.poll(finalized:true,at:31,words:PhraseMatcher.words(namedChat))
        check(requested?.range == 0..<4 && title.poll(finalized:false,at:32,words:PhraseMatcher.words(namedChat)) == nil, "one-shot title poll")
        var heldTitle = ShowChatPhrase()
        heldTitle.audio(level:0.2,seconds:0.1,at:ts.last!.end)
        heldTitle.update(namedChat,at:30,patterns:[chat],timings:ts)
        check(heldTitle.poll(finalized:true,at:30,words:PhraseMatcher.words(namedChat),allows:{ _ in false }) == nil,
              "ending hold happens before title occurrence is consumed")
        check(heldTitle.poll(finalized:true,at:30.31,words:PhraseMatcher.words(namedChat),allows:{ $0.range == 0..<4 })?.range == 0..<4,
              "original finalized title remains eligible after its ending")
        check(heldTitle.poll(finalized:true,at:30.32,words:PhraseMatcher.words(namedChat)) == nil,
              "held title still has one admitted occurrence")
        let old = "Spotify", newer = "volume plus ten", r = spans(old), s = spans(newer)
        var view = CommandRecognitionContext()
        _ = view.update(old,timings:r,capturedAt:100,inputTime:r.last!.end)
        let forms: [CommandRecognitionContext.Form] = [.init(words:PhraseMatcher.words(volume.text),takesArgument:true)]
        let kept = view.boundary(rollover:true,quiet:nil,forms:forms)
        let joined = view.update(newer,timings:s,capturedAt:100.1 + s.last!.end - s.first!.start,inputTime:s.last!.end)
        check(kept && joined && view.text.lowercased().contains("spotify"), "physical continuation retained")
        let ss = sequence(view.text,view.spans)
        var v2 = SpotifyCommandVolumePhrase()
        let decoded = view.commandTime(s.last!.end)
        v2.audio(level:0.2,seconds:0.1,at:decoded)
        v2.update(view.text,at:101,timings:view.spans,commandSequence:ss,occurrenceTimings:view.occurrenceTimings)
        check(v2.poll(at:101,prefixes:[volume],freshWordsFrom:view.prefixCount).isEmpty, "split value holds after actual amount")
        v2.audio(level:0,seconds:0.31,at:decoded+0.31)
        let v2r = v2.poll(at:101.31,prefixes:[volume],freshWordsFrom:view.prefixCount)
        check(v2r.count == 1 && v2r.first?.range == 0..<4, "split value offers exactly one completed occurrence")
        let deadline = SpeechFrameFreshness.commandDeadline(frameDeadline:101.4,modelAge:2.0,finalizationPause:v2r.first?.finalizationWait ?? 0)
        check((deadline ?? 200) < 101.31, "no stale deadline extension from timing")
        var reset = Fixed()
        _ = reset.feed(text,a,sequenceA)
        reset.owner.reset()
        reset.owner.audio(level:0,seconds:1,at:10)
        check(!reset.owner.poll(at:10,phrase:pause.text,similar:false,patterns:[pause]), "capture reset clears pending")
        let point:[Span] = a.map { ($0.word,$0.end,$0.end) }
        let barrier = sequenceA.ending
        check(barrier.decision(pause.endKey,range:1..<3,valueCountWords:nil,clock:.init(spans:point),logical:point,progress:10,quiet:3) == .pending, "synthetic timestamps no authority")
        check(barrier.decision(pause.endKey,range:1..<3,valueCountWords:nil,clock:.init(spans:point,nativePoints:Set(point.indices)),logical:point,progress:1.61,quiet:0.31) == .quietTail, "native SDK point measured with quiet progress")
        check(barrier.decision(pause.endKey,range:1..<3,valueCountWords:nil,clock:.init(spans:a),logical:a,progress:.nan,quiet:0.5) == .pending, "broken decoder progress")
        check(barrier.decision(pause.endKey,range:1..<3,valueCountWords:nil,clock:.init(spans:a),logical:a,progress:10,quiet:0) == .pending, "ongoing acoustic activity holds delayed decoder")
        let originalScope = FinalEndingProof.Scope(capture: UUID(),document: UUID(),owner: .custom(3),settings:55)
        let clock = SpeechOccurrenceTimings(spans:t)
        let evidence = FinalEndingProof(scope:originalScope,range:first[0].wordRange,clock:clock,deadline:10.7,now:10)
        let policy = CommandEnding(enabled:["probe"],words:PhraseMatcher.words(name))
        func decision(_ elapsed:Double) -> CommandEnding.Decision {
            policy.decision("probe", range:first[0].wordRange, valueCountWords:nil,clock:clock,logical:t,progress:t.last!.end+elapsed,quiet:elapsed)
        }
        var hold = evidence
        check(FinalEndingProof.consume(&hold,scope:originalScope,clock:clock,now:10.29,owns:true,decision:decision(0.29)) == nil && hold != nil,"custom final data only pending")
        check(FinalEndingProof.consume(&hold,scope:originalScope,clock:clock,now:10.31,owns:true,decision:decision(0.31)) == first[0].wordRange && hold == nil,"original exact final proof releases once")
        check(FinalEndingProof.consume(&hold,scope:originalScope,clock:clock,now:10.32,owns:true,decision:decision(0.32)) == nil,"same frame cannot consume twice")
        for issue in ["capture","document","custom","configuration","expired","reply","correction","retimed","missing","wrongOwner"] {
            var pending = evidence, newScope = originalScope, measured = clock, current = 10.31, owns = true
            let outcome = decision(0.31)
            switch issue {
            case "capture": newScope.capture = UUID()
            case "document": newScope.document = UUID()
            case "custom": newScope.owner = .custom(4)
            case "configuration": newScope.settings = 56
            case "expired": current = 10.71
            case "reply": owns = false
            case "correction": measured.spans[1].word = "caption"
            case "retimed": measured.spans[1].end += 0.001
            case "missing": measured.spans.removeAll()
            default: newScope.owner = .title
            }
            check(FinalEndingProof.consume(&pending,scope:newScope,clock:measured,now:current,owns:owns,decision:outcome) == nil && pending == nil,"retired final \(issue)")
        }
        var playbackFinal = evidence
        check(FinalEndingProof.consume(&playbackFinal,scope:originalScope,clock:clock,now:10.31,owns:true,decision:.literal) == first[0].wordRange,
              "fresh original final also accepts an actual playback exception")
        let titleScope = FinalEndingProof.Scope(capture:UUID(),document:UUID(),owner:.title,settings:42)
        var titleEvidence = FinalEndingProof(scope:titleScope,range:requested!.range,clock:.init(spans:ts),deadline:10.7,now:10)
        let titleDecision = CommandEnding(enabled:[chat.endKey],words:PhraseMatcher.words(namedChat)).decision(chat.endKey,range:requested!.range,valueCountWords:nil,clock:.init(spans:ts),logical:ts,progress:ts.last!.end+0.31,quiet:0.31)
        check(FinalEndingProof.consume(&titleEvidence,scope:titleScope,clock:.init(spans:ts),now:10.31,owns:true,decision:titleDecision) == requested?.range, "one-shot title holds whole protected range")
        var real = Fixed(); let start = ProcessInfo.processInfo.systemUptime
        check(real.feed(text,a,sequenceA).isEmpty, "real clock initial hold")
        Thread.sleep(forTimeInterval:0.318)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        check(real.feed(text,a,sequenceA,now:start+elapsed,first:false).isEmpty, "wall alone cannot authorize")
        check(real.feed(text,a,sequenceA,q:elapsed,now:start+elapsed,first:false) == [1..<3], "real sampled threshold progress")
        print("real elapsed",elapsed,"seconds synthesized decoder/quiet progress")
        let suite = "HChat.CommandTimingTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        var settings = CommandTimingSettings(defaults:defaults)
        check(settings.loadValid && settings.mode(for:"first") == .inherited && settings.usesTiming("first"),"missing mode inherits the requested timed default without write")
        check(defaults.persistentDomain(forName:suite) == nil,"constructor creates no preferences")
        check(settings.set(.timed,for:"first") && settings.save(to:defaults),"explicit per-command timing saves")
        settings=CommandTimingSettings(defaults:defaults)
        check(settings.usesTiming("first",enabled:false) && !settings.usesTiming("second",enabled:false),"an explicit timing override remains separate from the global setting")
        check(settings.set(.literal,for:"first") && settings.save(to:defaults),"explicit literal choice saves")
        check(CommandTimingSettings(defaults:defaults).mode(for:"first") == .literal,"explicit literal stays distinct from inherited")
        check(!settings.usesTiming("first") && settings.usesTiming("second"),"an immediate override changes only its owning command")
        check(!settings.usesTiming("second",videoPlaying:true),"actual video playback bypasses inherited timing")
        var playback = CommandTimingSettings(); playback.set(.timed,for:"first")
        check(!playback.usesTiming("first",videoPlaying:true),"actual video playback also bypasses explicit timing")
        defaults.set(["first":"timed","future":"future-version-value"],forKey:CommandTimingSettings.preferenceKey)
        settings=CommandTimingSettings(defaults:defaults);settings.set(.literal,for:"second");settings.save(to:defaults)
        check(settings.overrides["future"] == "future-version-value" && settings.usesTiming("first"),"other and future entries preserved")
        settings.set(.inherited,for:"first");settings.save(to:defaults)
        check(CommandTimingSettings(defaults:defaults).mode(for:"first") == .inherited && settings.overrides["first"] == nil,"inherit removes only selected override")
        defaults.set(["first":7],forKey:CommandTimingSettings.preferenceKey)
        settings=CommandTimingSettings(defaults:defaults)
        check(!settings.loadValid && !settings.set(.timed,for:"first") && !settings.save(to:defaults),"malformed preference refuses rewrite")
        check((defaults.dictionary(forKey:CommandTimingSettings.preferenceKey)?["first"] as? Int)==7,"invalid stored bytes preserved")
        let playbackText = "discussion Pause music continues", playbackClock = spans(playbackText)
        let playbackCandidate = CommandTimingCandidate(key: pause.endKey, range: 1..<3)
        let scope = CommandPlaybackEvidence.Scope(capture: UUID(), group: UUID(), settings: 1)
        var playbackEvidence = CommandPlaybackEvidence()
        let reads = playbackEvidence.observe([playbackCandidate], scope: scope, words: PhraseMatcher.words(playbackText), clock: .init(spans: playbackClock), now: 1000)
        check(reads.count == 1, "one complete occurrence requests one playback read")
        check(playbackEvidence.observe([playbackCandidate], scope: scope, words: PhraseMatcher.words(playbackText), clock: .init(spans: playbackClock), now: 1100).isEmpty, "unchanged frames do not poll playback")
        check(playbackEvidence.complete(reads[0], playing: true, now: 1100), "real positive is scoped to this original read")
        var playbackEnding = sequence(playbackText,playbackClock,start:0).ending
        playbackEnding.playback = playbackEvidence
        check(playbackEnding.decision(pause.endKey,range:1..<3,valueCountWords:nil,clock:.init(spans:playbackClock),logical:playbackClock,progress:playbackClock.last!.end,quiet:0,checkedAt:1100) == .literal, "playing video bypasses both gaps in continuing speech")
        check(!playbackEnding.decision(pause.endKey,range:1..<3,valueCountWords:nil,clock:.init(spans:playbackClock),logical:playbackClock,progress:playbackClock.last!.end,quiet:0,checkedAt:3501).allows, "original playback proof expires without reanchoring")
        let changedClock = playbackClock.map { ($0.word,$0.start+1,$0.end+1) }
        check(!playbackEvidence.permits(pause.endKey,range:1..<3,words:PhraseMatcher.words(playbackText),clock:.init(spans:changedClock),now:1100), "another physical occurrence cannot borrow playback proof")
        var unknown = CommandPlaybackEvidence()
        let unknownRead = unknown.observe([playbackCandidate],scope:scope,words:PhraseMatcher.words(playbackText),clock:.init(spans:playbackClock),now:1000)[0]
        check(!unknown.complete(unknownRead,playing:nil,now:1100) && !unknown.permits(pause.endKey,range:1..<3,words:PhraseMatcher.words(playbackText),clock:.init(spans:playbackClock),now:1100), "unknown playback grants no exception")
        _ = playbackEvidence.observe([playbackCandidate],scope:.init(capture:UUID(),group:scope.group,settings:1),words:PhraseMatcher.words(playbackText),clock:.init(spans:playbackClock),now:1200)
        check(!playbackEvidence.complete(reads[0],playing:true,now:1200), "capture replacement discards a pending browser result")
        var longCapture = CommandPlaybackEvidence()
        for index in 0..<70 {
            let current = playbackClock.map { ($0.word,$0.start+Double(index),$0.end+Double(index)) }
            let new = longCapture.observe([playbackCandidate],scope:scope,words:PhraseMatcher.words(playbackText),clock:.init(spans:current),now:1000+index)
            check(new.count == 1, "a later measured window still gets its own read after \(index) candidates")
        }
        rolloverStartChecks()
        var beginningContext = CommandRecognitionContext()
        let completeWords = "conversation Pause music", completeClock = spans(completeWords)
        _ = beginningContext.update(completeWords,timings:completeClock,capturedAt:10,inputTime:2)
        check(beginningContext.sentenceBeginnings == [0], "first measured physical beginning is known")
        _ = beginningContext.genuineFinals([.init(completeWords,wordRange:0..<3)])
        check(beginningContext.sentenceBeginnings == [0], "finalization preserves the original physical beginning while its tail settles")
        _ = beginningContext.update("Pause music",timings:Array(completeClock.dropFirst()),capturedAt:10,inputTime:2)
        check(beginningContext.sentenceBeginnings.isEmpty, "ASR deleting earlier conversation cannot manufacture a new beginning")
        let backKey = PhraseSlot.backPhrase.rawValue
        var backTiming = CommandTimingSettings()
        check(backTiming.usesTiming(backKey, videoPlaying: true), "playing video still protects Back by default")
        check(!backTiming.usesTiming(backKey, enabled: false, videoPlaying: true), "global Off still applies")
        backTiming.set(.timed, for: backKey)
        check(backTiming.usesTiming(backKey, enabled: false, videoPlaying: true), "explicit Back timing survives playback")
        backTiming.set(.literal, for: backKey)
        check(!backTiming.usesTiming(backKey, videoPlaying: true), "explicit Back Off still applies")
        func backDuringVideo(_ text: String, playing: Bool?, gap: Double, decoded: Bool = true,
                             checkedAt: Int = 1100, timed: Bool = true, chain: Bool = false) -> CommandEnding.Decision {
            let words = PhraseMatcher.words(text)
            let base = CommandTimingCandidate(key: backKey, range: 0..<2)
            let spans = spans(text, gapAt: words.contains("times") ? 4 : 2, gap: gap)
            let clock = SpeechOccurrenceTimings(spans: spans)
            var evidence = CommandPlaybackEvidence()
            let read = evidence.observe([base], scope: scope, words: words, clock: clock, now: 1000)[0]
            evidence.complete(read, playing: playing, now: 1010)
            var ending = CommandEnding(enabled: timed ? [backKey] : [], counts: [backKey], words: words, completed: [base])
            if chain { ending.completed.append(.init(key: pause.endKey, range: 2..<4)) }
            ending.playback = evidence
            ending.hasDecodedProgress = decoded
            if let tail = ending.measuredTail(clock: clock) {
                check(ending.tailDelay(tail, clock: clock, checkedAt: checkedAt) ==
                      (playing == true && checkedAt <= 3500 ? 0.600 : 0.300), "one-shot pause includes complete count")
            }
            return ending.decision(backKey, range: base.range, valueCountWords: nil, clock: clock, logical: spans,
                progress: spans.last!.end + gap, quiet: decoded ? 0 : gap, checkedAt: checkedAt)
        }
        for playing: Bool? in [false, nil, true] {
            let limit = playing == true ? 0.600 : 0.300
            for text in ["go back to work", "go back two times to work"] {
                check(backDuringVideo(text, playing: playing, gap: limit - 0.001) == .continued, "continuation \(text) before \(limit)")
                check(backDuringVideo(text, playing: playing, gap: limit) == .measuredGap, "boundary \(text) at \(limit)")
            }
            for text in ["go back", "go back two times"] {
                for decoded in [true, false] {
                    check(backDuringVideo(text, playing: playing, gap: limit - 0.001, decoded: decoded) == .pending, "short tail \(text)")
                    check(backDuringVideo(text, playing: playing, gap: limit, decoded: decoded) == .quietTail, "complete tail \(text)")
                }
            }
        }
        check(backDuringVideo("go back to work", playing: true, gap: 0.300, checkedAt: 3501) == .measuredGap, "expired proof uses normal timing")
        check(backDuringVideo("go back to work", playing: true, gap: 0, timed: false) == .literal, "Back Off remains literal")
        check(backDuringVideo("go back pause music", playing: true, gap: 0, chain: true) == .nextCommand, "complete adjacent command still counts")
        // A gap at the end of narration is not a gap before the command.
        func sensitiveStart(_ text: String, key: String, start: Int, gap: Double = 0,
                            quiet: Double = 0.65, playing: Bool? = true, beginning: Int? = 0,
                            prior: CommandTimingCandidate? = nil) -> CommandEnding.Decision {
            let words = PhraseMatcher.words(text)
            let candidate = CommandTimingCandidate(key: key, range: start..<(start+2))
            let timedSpans = spans(text, gapAt: start, gap: gap)
            let clock = SpeechOccurrenceTimings(spans: timedSpans)
            var evidence = CommandPlaybackEvidence()
            let read = evidence.observe([candidate], scope: scope, words: words, clock: clock, now: 1000)[0]
            evidence.complete(read, playing: playing, now: 1010)
            var ending = CommandEnding(enabled: [key], bothGaps: [backKey, zoom.endKey], counts: [key],
                words: words, completed: [prior, candidate].compactMap { $0 }, utteranceStart: beginning)
            ending.playback = evidence
            return ending.decision(key, range: candidate.range, valueCountWords: nil, clock: clock, logical: timedSpans,
                progress: timedSpans.last!.end + quiet, quiet: quiet, checkedAt: 1100)
        }
        for playing: Bool? in [true, false, nil] {
            for (phrase, key) in [("go back", backKey), ("zoom in", zoom.endKey)] {
                let required = playing == true && key == backKey ? 0.600 : 0.300
                check(sensitiveStart(phrase, key: key, start: 0, quiet: required - 0.001, playing: playing) == .pending, "short after \(phrase)")
                check(sensitiveStart(phrase, key: key, start: 0, quiet: required, playing: playing) == .quietTail, "real start \(phrase)")
                check(sensitiveStart(phrase, key: key, start: 0, playing: playing, beginning: nil) == .missingStart, "lost start \(phrase)")
                check(sensitiveStart("as we " + phrase, key: key, start: 2, gap: 0.299, playing: playing) == .missingStart, "short before \(phrase)")
                check(sensitiveStart("as we " + phrase, key: key, start: 2, gap: 0.300, playing: playing) == .quietTail, "gap before \(phrase)")
                check(sensitiveStart(phrase + " and look", key: key, start: 0, playing: playing) == .continued, "speech continues \(phrase)")
            }
        }
        check(sensitiveStart("pause music go back", key: backKey, start: 2, quiet: 0,
            prior: .init(key: pause.endKey, range: 0..<2)) == .chainedTail, "intentional chain")
        check(sensitiveStart("as we zoom in go back", key: backKey, start: 4,
            prior: .init(key: zoom.endKey, range: 2..<4)) == .missingStart, "rejected start does not unlock successor")
        var modes = CommandTimingSettings()
        check(modes.usesTiming(zoom.endKey, videoPlaying: true), "Zoom in keeps both gaps during playback")
        check(modes.set(.timed, for: zoom.endKey) && !modes.usesTiming(zoom.endKey, videoPlaying: true), "explicit after only")
        check(modes.set(.both, for: pause.endKey) && modes.usesTiming(pause.endKey, enabled: false, videoPlaying: true), "explicit before and after")
        check(modes.set(.literal, for: backKey) && !modes.usesTiming(backKey), "explicit off")
        var rejects = CommandRejectionWords()
        func checkContext(_ text: String, gapAt: Int? = nil, gap: Double = 0, expected: Bool) {
            let words = PhraseMatcher.words(text)
            let clock = SpeechOccurrenceTimings(spans: spans(text, gapAt: gapAt, gap: gap))
            let range = (words.count - 2)..<words.count
            var ending = CommandEnding(words: words, rejectionWords: rejects)
            ending.sentenceBreaks = CommandEnding.sentenceBreaks(in: clock, words: words)
            let result = ending.decision(backKey, range: range, valueCountWords: nil, clock: clock, logical: nil, progress: nil, quiet: 0)
            check(result.allows == expected, "ordered Back context: \(text), gap \(gap), \(result)")
        }
        for text in ["You can go back", "you can't go back", "you can’t go back", "if you cannot go back", "you can not go back"] {
            checkContext(text, expected: false)
        }
        for text in ["go back", "can you go back", "kindly go back", "you could go back", "go back go back", "a toucan go back"] {
            checkContext(text, expected: true)
        }
        checkContext("you can go back", gapAt: 1, gap: 0.30, expected: true)
        checkContext("you can go back", gapAt: 2, gap: 0.30, expected: true)
        checkContext("you can go back", gapAt: 2, gap: 0.299, expected: false)
        check(rejects.match(backKey, words: ["you","can","go","back"], range: 2..<4, starts: [2]) == nil, "fresh utterance")
        check((try? CommandRejectionWords.SentenceRule.parse(" You can, you CAN, you can’t")) == ["you can", "you can't"], "rule normalization")
        check((try? CommandRejectionWords.SentenceRule.parse("one two three four five six seven eight nine")) == nil, "phrase limit")
        let demo = CommandRejectionWords(overrides: [backKey: .init(sentence: .init(mode: .on, after: ["to work"]))])
        let more = ["go", "back", "to"]
        check(demo.needsFollowingContext(backKey, words: more, end: 2), "ordered tail awaits its last word")
        check(!demo.needsFollowingContext(backKey, words: more, end: 2, breaks: [2]), "after list cannot connect across measured pause")
        check(demo.match(backKey, words: more + ["work"], range: 0..<2)?.sentenceMode == .on, "complete ordered tail")
        let monitor = CommandRejectionWords(overrides: [backKey: .init(sentence: .init(mode: .trial, after: ["to work"]))])
        check(!monitor.needsFollowingContext(backKey, words: more, end: 2), "trial never adds a wait")
        let timer = ContinuousClock()
        let contextElapsed = timer.measure {
            for _ in 0..<10_000 { _ = rejects.match(backKey, words: ["you","can","go","back"], range: 2..<4) }
        }
        print("10,000 local Back context checks: \(contextElapsed)")
        check(rejects.entry(for: backKey).before == ["to"], "Back ships the requested preceding to")
        check((try? CommandRejectionWords.parse(" TO, to\nnot! ")) == ["to", "not"], "individual rejection words normalize punctuation/case and duplicates")
        check((try? CommandRejectionWords.parse("go back")) == nil, "a multiword rejection is not silently split")
        check((try? CommandRejectionWords.parse("DON’T, can't, don't")) == ["don't", "can't"], "contractions stay single configured words with canonical apostrophes")
        let contracted = CommandRejectionWords(overrides: [backKey: .init(before: ["don't"], after: ["can't"])])
        check(contracted.match(backKey, words: PhraseMatcher.words("don't go back"), range: 2..<4)?.word == "don't", "a preceding contraction matches its actual recognizer tokens")
        check(contracted.match(backKey, words: PhraseMatcher.words("go back can't"), range: 0..<2)?.side == .after, "a following contraction matches both tokens")
        check(contracted.match(backKey, words: PhraseMatcher.words("don't go back"), range: 2..<4, starts: [2]) == nil, "a real utterance boundary breaks a contraction exclusion")
        check(contracted.needsFollowingContext(backKey, words: ["go", "back", "can"], end: 2), "an incomplete contraction cannot grant premature admission")

        check(rejects.match(backKey, words: PhraseMatcher.words("want TO, go back"), range: 2..<4)?.side == .before, "adjacent whole preceding word rejects")
        check(rejects.match(backKey, words: PhraseMatcher.words("today go back"), range: 1..<3) == nil, "to is not a substring rule")
        check(rejects.match(backKey, words: PhraseMatcher.words("to go back"), range: 1..<3, starts: [1]) == nil, "a real new utterance does not inherit an older rejection word")
        check(rejects.match(backKey, words: ["go", "back"], range: 0..<2) == nil, "standalone Back stays eligible")
        let rejectionSuite = "HChatRejections-" + UUID().uuidString
        let rejectionDefaults = UserDefaults(suiteName: rejectionSuite)!
        check(rejects.set(.init(), for: backKey), "explicit empty override is accepted")
        rejects.save(to: rejectionDefaults)
        check(CommandRejectionWords(defaults: rejectionDefaults).entry(for: backKey).isEmpty, "removing stock to persists across reload")
        rejectionDefaults.set([backKey: ["before": ["two words"], "after": []]], forKey: CommandRejectionWords.preferenceKey)
        let badRejection = CommandRejectionWords(defaults: rejectionDefaults)
        check(!badRejection.loadValid, "malformed saved words are not silently rewritten")
        badRejection.save(to: rejectionDefaults)
        check((rejectionDefaults.dictionary(forKey: CommandRejectionWords.preferenceKey)?[backKey] as? [String: [String]])?["before"] == ["two words"], "invalid saved bytes remain owned by their user")
        rejectionDefaults.removePersistentDomain(forName: rejectionSuite)
        rejects = .init(overrides: [pause.endKey: .init(before: ["dont"], after: ["example"])])
        let suffixText = "Pause music example", suffixWords = PhraseMatcher.words(suffixText)
        let suffixClock = SpeechOccurrenceTimings(spans: spans(suffixText))
        let suffix = CommandEnding(words: suffixWords, rejectionWords: rejects)
        check(suffix.decision(pause.endKey, range: 0..<2, valueCountWords: nil, clock: suffixClock, logical: nil, progress: nil, quiet: 0) == .rejectionWord, "following rejection word excludes complete command with timing off")
        check(suffix.decision(zoom.endKey, range: 0..<2, valueCountWords: nil, clock: suffixClock, logical: nil, progress: nil, quiet: 0).allows, "each command keeps an independent list")
        var pendingSuffix = CommandEnding(words: ["pause", "music"], rejectionWords: rejects)
        let shortClock = SpeechOccurrenceTimings(spans: spans("Pause music"))
        check(pendingSuffix.decision(pause.endKey, range: 0..<2, valueCountWords: nil, clock: shortClock, logical: nil, progress: nil, quiet: 0) == .pending, "a configured After list cannot decide before its next word or ending")
        pendingSuffix.finalized = true
        check(pendingSuffix.decision(pause.endKey, range: 0..<2, valueCountWords: nil, clock: shortClock, logical: nil, progress: nil, quiet: 0).allows, "real final resolves an absent following rejection word")
        var refusalContext = CommandRecognitionContext()
        let refusalText = "to go back", refusalTimes = spans(refusalText)
        _ = refusalContext.update(refusalText, timings: refusalTimes, capturedAt: 10, inputTime: 2)
        check(refusalContext.reject(1..<3, key: backKey), "physical rejection is recorded once")
        check(!refusalContext.reject(1..<3, key: backKey), "revised copies do not create another rejection")
        _ = refusalContext.update("go back", timings: Array(refusalTimes.dropFirst()), capturedAt: 10, inputTime: 2)
        check(refusalContext.rejected(0..<2, key: backKey), "cropping the preceding word does not authorize the same audio")
        check(!refusalContext.rejected(0..<2, key: pause.endKey), "a rejection does not claim another command owner")
        check(!refusalContext.claimedByBuiltIn(in: 0..<2), "a rejected occurrence is not a successful dispatch claim")
        let freshRefusalTimes = spans("go back").map { ($0.word, $0.start + 3, $0.end + 3) }
        _ = refusalContext.update("go back", timings: freshRefusalTimes, capturedAt: 13, inputTime: 5)
        check(!refusalContext.rejected(0..<2, key: backKey), "a new nonoverlapping standalone Back remains eligible")
        var untimedRefusal = CommandRecognitionContext()
        let longLead = "a long spoken introduction with a word to go back"
        _ = untimedRefusal.update(longLead, timings: PhraseMatcher.words(longLead).map { ($0,0,0) }, capturedAt: 10, inputTime: 2)
        let oldRange = (PhraseMatcher.words(longLead).count - 2)..<PhraseMatcher.words(longLead).count
        check(untimedRefusal.reject(oldRange, key: backKey), "a refusal can retain missing-clock negative evidence")
        _ = untimedRefusal.update("go back", timings: [("go",0,0),("back",0,0)], capturedAt: 10, inputTime: 2)
        check(untimedRefusal.rejected(0..<2, key: backKey), "cropping many untimed prefix words cannot fabricate permission")
        decodedProgressChecks()
        print("checks",tests,"failures",failures)
        if failures != 0 { exit(1) }
    }

    // The 10 December 22:41 shape with synthetic clocks only: a lone complete final command,
    // then a room whose level never falls below 0.02. The decoder's own progress measures the
    // trailing speech gap; the leading gap, continued speech and Apple-style progress keep
    // their existing refusals, and each held gate reports its own reason. — Claude Opus 5.5
    static func rolloverStartChecks() {
        let forms: [CommandRecognitionContext.Form] = [.init(words: ["turn", "around"], takesArgument: false)]
        func rotated(twice: Bool = false) -> CommandRecognitionContext {
            var view = CommandRecognitionContext()
            _ = view.update("turn", timings: [("turn", 19.7, 20)], capturedAt: 100, inputTime: 20)
            check(view.boundary(rollover: true, quiet: nil, forms: forms), "freeze measured incomplete phrase")
            if twice { check(view.boundary(rollover: true, quiet: nil, forms: forms), "keep one physical endpoint before fresh words") }
            return view
        }
        func admits(_ start: Double, duration: Double = 0.1, native: Bool = false, late: Double = 0) -> Bool {
            var view = rotated()
            let end = start + duration
            _ = view.update("speak", timings: [("speak", start, end)], capturedAt: 100 + end + late, inputTime: end,
                            nativePoints: native)
            return view.sentenceBeginnings.contains(0)
        }
        check(!admits(0.299) && admits(0.300), "refused join respects the same measured start threshold")
        check(!admits(0.1, late: 10), "late delivery cannot turn a clipped start into a gap")
        check(!admits(11, duration: 0) && admits(11, duration: 0, native: true), "native points only, never arrival fallback")
        var view = rotated(twice: true)
        check(!view.update("open", timings: [("open", 11, 11.2)], capturedAt: 111.2, inputTime: 11.2),
              "long gap retires the unfinished command")
        check(view.sentenceBeginnings == [0] && view.sentenceBeginning == nil, "sentence timing recovered without a synthetic native start")
        _ = view.update("open player", timings: [("open", 11, 11.2), ("player", 11.2, 11.4)], capturedAt: 111.4, inputTime: 11.4)
        check(view.sentenceBeginnings == [0], "an appended suffix keeps the same start")
        _ = view.update("player", timings: [("player", 11.2, 11.4)], capturedAt: 111.4, inputTime: 11.4)
        check(view.sentenceBeginnings.isEmpty, "renumbered word cannot inherit the first start")
        view = rotated()
        _ = view.update("we speak", timings: [("we", 11, 11.1), ("speak", 11.1, 11.2)], capturedAt: 111.2, inputTime: 11.2)
        _ = view.update("speak", timings: [("speak", 11.1, 11.2)], capturedAt: 111.2, inputTime: 11.2)
        check(view.sentenceBeginnings.isEmpty, "a disappearing lead-in does not become fresh speech")
        view = rotated()
        _ = view.update("we speak", timings: [], capturedAt: 100.5, inputTime: 0.5)
        _ = view.update("speak", timings: [("speak", 0.5, 0.6)], capturedAt: 100.6, inputTime: 0.6)
        check(view.sentenceBeginnings.isEmpty, "an untimed lead-in cannot prove a new start when cropped")
        view = rotated()
        _ = view.update("speak", timings: [("speak", 8, 9)], capturedAt: 100.2, inputTime: 0.2)
        check(view.sentenceBeginnings.isEmpty, "future words beyond captured samples cannot prove a gap")
        view = rotated().discardedBoundaryContext(forms: forms, continuous: false, quiet: nil)
        view.lostUtteranceStart()
        _ = view.update("speak", timings: [("speak", 11, 11.2)], capturedAt: 111.2, inputTime: 11.2)
        check(view.sentenceBeginnings.isEmpty, "lost input cannot inherit timing proof")
    }

    static func decodedProgressChecks() {
        func decoded(_ sequence: DirectCommandSequence, _ on: Bool) -> DirectCommandSequence {
            var copy = sequence, ending = copy.ending
            ending.hasDecodedProgress = on
            copy.setEnding(ending)
            return copy
        }
        func run(_ text: String, decodedOn: Bool, past: Double, roomLevel: Double = 0.05) -> (admitted: [Range<Int>], reasons: [String]) {
            let clock = spans(text), end = clock.last!.end
            var owner = StandaloneWake(), admitted: [Range<Int>] = [], reasons: [String] = []
            owner.audio(level: 0.2, seconds: 0.1, at: end)
            owner.update(text, at: 10, timings: clock,
                         commandSequence: decoded(sequence(text, clock, start: 0), decodedOn))
            _ = owner.poll(at: 10, phrase: pause.text, similar: false, patterns: [pause], collectOccurrences: true,
                           onDecision: { reason, _, _ in reasons.append(reason) })
            admitted += owner.occurrences.map(\.words)
            // Later frames: decoded progress advances with no new word while the room stays at roomLevel.
            owner.audio(level: roomLevel, seconds: 0.4, at: end + past)
            _ = owner.poll(at: 10.4, phrase: pause.text, similar: false, patterns: [pause], collectOccurrences: true,
                           onDecision: { reason, _, _ in reasons.append(reason) })
            admitted += owner.occurrences.map(\.words)
            return (admitted, reasons)
        }
        let noisy = run("Pause music", decodedOn: true, past: 0.31)
        check(noisy.admitted == [0..<2], "decoded progress closes a final command's trailing gap in continuing room noise")
        check(noisy.reasons == ["waiting_for_ending", "accepted_without_pause"], "the held ending reports its own gate, then admission")
        check(run("Pause music", decodedOn: false, past: 0.31).admitted.isEmpty,
              "progress merely fed to an asynchronous recognizer still needs measured quiet")
        check(run("Pause music", decodedOn: false, past: 0.31, roomLevel: 0).admitted == [0..<2],
              "measured quiet still closes the ending without a decoder clock")
        check(run("Pause music", decodedOn: true, past: 0.29).admitted.isEmpty, "290 ms of decoded progress is not the 300 ms boundary")
        let leading = run("conversation Pause music", decodedOn: true, past: 0.5)
        check(leading.admitted == [1..<3], "decoded progress closes a mid-sentence command")
        check(leading.reasons.first == "waiting_for_ending", "only the trailing boundary is pending")
        let trailing = run("Pause music conversation", decodedOn: true, past: 0.5)
        check(trailing.admitted.isEmpty, "a measured following word with no gap still continues the sentence")
        check(trailing.reasons.first == "waiting_for_trailing_gap", "continued speech is named")
        check(StandaloneWake.waitReason(.rejectionWord) == "held_by_rejection_word", "a rejection hold is named")
        var after = CommandEnding(words: ["pause", "music"],
                                  rejectionWords: .init(overrides: [pause.endKey: .init(before: [], after: ["example"])]))
        let afterClock = SpeechOccurrenceTimings(spans: spans("Pause music"))
        check(after.decision(pause.endKey, range: 0..<2, valueCountWords: nil, clock: afterClock, logical: afterClock.spans,
                             progress: 1.51, quiet: 0) == .pending, "an After list keeps needing measured quiet without a decoder clock")
        after.hasDecodedProgress = true
        check(after.decision(pause.endKey, range: 0..<2, valueCountWords: nil, clock: afterClock, logical: afterClock.spans,
                             progress: 1.51, quiet: 0).allows, "decoded progress shows no following rejection word arrived")
        check(after.decision(pause.endKey, range: 0..<2, valueCountWords: nil, clock: afterClock, logical: afterClock.spans,
                             progress: 1.49, quiet: 0) == .pending, "an After list still waits for 300 ms of decoded progress")
    }
}
