// Actual spoken parsers and serial volume owners with inert player/hardware access. — GPT-6.1 Sol
import Foundation
import CoreAudio
@main enum RelativeVolumeTests {
    static func main() throws {
        var checks = 0
        func check(_ value: Bool, _ name: String) { precondition(value, name); checks += 1 }
        for amount in -100...100 {
            check(VolumeAdjustment.receipt(VolumeAdjustment.relative(amount).receiptTarget) == .relative(amount), "Relative receipt roundtrip")
        }
        for invalid in ["relative:+10", "relative:101", "relative:-101", "relative:ten", "010", "-1"] {
            check(VolumeAdjustment.receipt(invalid) == nil, "Noncanonical/out-of-range receipt rejected")
        }
        for current in 0...100 {
            for delta in -100...100 {
                check(VolumeAdjustment.relative(delta).target(from: current) == min(100,max(0,current+delta)), "Percentage points clamp at output bounds")
            }
            check(VolumeAdjustment.absolute(40).target(from: current) == 40, "Absolute remains exactly40")
        }
        for invalid in [-101,101,Int.max,Int.min] { check(VolumeAdjustment.relative(invalid).target(from:50)==nil,"Invalid delta refuses") }
        let config=PhraseConfiguration(rows:[.outputVolumePhrase:["Set volume"],.spotifyVolumePhrase:["Spotify volume"]])
        let dict=PhraseDictionaries(savedByTrigger:[:],active:config)
        let output=PhrasePattern(slot:.outputVolumePhrase,text:"Set volume",similar:true,dictionaries:dict)
        let spotify=PhrasePattern(slot:.spotifyVolumePhrase,text:"Spotify volume",similar:true,dictionaries:dict)
        func mac(_ text:String)->[VolumeAdjustment] {
            var p=OutputCommandVolumePhrase();p.audio(level:0.2,seconds:0.1,at:0);p.update(text,at:1,timings:nil)
            return p.poll(at:1,prefixes:[output]).map(\.value)
        }
        func player(_ text:String)->[SpotifyVolumeChoice] {
            var p=SpotifyCommandVolumePhrase();p.audio(level:0.2,seconds:0.1,at:0);p.update(text,at:1,timings:nil)
            return p.poll(at:1,prefixes:[spotify]).map(\.value)
        }
        for (word,sign) in [("plus",1),("minus",-1)] {
            for amount in 0...100 {
                check(mac("Set volume \(word) \(amount) percent")==[.relative(sign*amount)],"Mac relative route")
                check(mac("Set volume to \(word) \(amount)")==[.relative(sign*amount)],"Optional to before relative operator")
                check(player("Spotify volume \(word) \(amount)")==[.relative(sign*amount)],"Spotify relative route")
            }
        }
        check(mac("Set volume plus ten")==[.relative(10)],"Spoken relative ten")
        check(player("Set Spotify volume minus ten")==[.relative(-10)],"Configured Spotify prefix")
        check(mac("Set volume to forty")==[.absolute(40)],"Mac absolute unchanged")
        check(player("Set Spotify volume to forty")==[.percent(40)],"Spotify absolute unchanged")
        check(player("Spotify volume normal")==[.preset(.normal)],"Normal preset unchanged")
        for tail in ["plus 101","plus one hundred five","minus one hundred and twenty","one hundred and one","plus a hundred and fifty","minus thirty point five","plus -10","minus minus ten","plus ten decibels"] {
            check(mac("Set volume "+tail).isEmpty,"Reject invalid Mac amount, sign or unit: "+tail)
            check(player("Spotify volume "+tail).isEmpty,"Reject invalid Spotify amount, sign or unit: "+tail)
        }
        // Ethan's literal policy keeps complete signed amounts in plans, reports and negation;
        // their sign, target and same-occurrence ownership stay exact. Stale expectations
        // found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        for (text,amount) in [("Don't set volume plus ten",10),("I said set volume minus ten",-10),
                              ("The phrase set volume plus ten",10),("Add set volume plus ten",10),("Set volume plus ten tomorrow",10)] {
            var literal=OutputCommandVolumePhrase();literal.audio(level:0.2,seconds:0.1,at:0);literal.update(text,at:1,timings:nil)
            check(literal.poll(at:1,prefixes:[output]).map(\.value)==[.relative(amount)],"The complete literal Mac change retains its sign: "+text)
            check(literal.poll(at:2,prefixes:[output]).isEmpty,"The same literal relative amount never replays")
        }
        check(player("Spotify volume plus ten tomorrow")==[.relative(10)],"Surrounding plan words do not veto a complete Spotify delta")
        check(mac("Spotify volume plus ten").isEmpty && player("Set volume plus ten").isEmpty,"Routes do not steal each other")
        var revised=OutputCommandVolumePhrase();revised.audio(level:0.2,seconds:0.1,at:0)
        revised.update("Set volume plus ten",at:1,timings:nil);let first=revised.poll(at:1,prefixes:[output])
        check(revised.poll(at:2,prefixes:[output]).isEmpty,"Unchanged recognition cannot replay")
        revised.update("Set volume plus twenty",at:3,timings:nil);let next=revised.poll(at:3,prefixes:[output])
        check(next.first?.id==first.first?.id && next.first?.revised==true && next.first?.value == .relative(20),"Changed amount stays on same occurrence for controller retirement")

        // A new short alias must not take a saved script's complete words or its
        // still-unfinished numeric prefix. Existing Set volume keeps precedence.
        let scripts = ["Video volume fifty", "Video volume forty and save", "Please video volume twenty and save", "Volume plus ten and save", "Set volume thirty"]
        let guardedOutput = [output, PhrasePattern(slot: .outputVolumePhrase, text: "Volume", similar: false, dictionaries: dict)]
            .map { $0.reservingCustomVolumePhrases(scripts) }
        func guardedMac(_ text: String) -> [VolumeAdjustment] {
            var parser = OutputCommandVolumePhrase()
            parser.audio(level: 0.2, seconds: 0.1, at: 0); parser.update(text, at: 1, timings: nil)
            return parser.poll(at: 1, prefixes: guardedOutput).map(\.value)
        }
        for text in ["Video volume fifty", "Video volume forty", "Video volume forty and save", "Please video volume twenty", "Please video volume twenty and save", "Volume plus ten", "Volume plus ten and save"] {
            check(guardedMac(text).isEmpty, "Saved script keeps its complete or unfinished argument: " + text)
        }
        check(guardedMac("Volume seventy") == [.absolute(70)], "Unrelated new short amount stays available")
        check(guardedMac("Set volume thirty") == [.absolute(30)], "Pre-existing Set volume precedence is unchanged")

        // The short row is a new name for the existing system command, not another volume
        // controller. Exercise actual seeded rows, typed ownership and both spelling modes.
        func withDefaults(_ body: (UserDefaults) -> Void) {
            let suite = "HelloChat-ShortOutputVolume-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            body(defaults)
        }
        withDefaults { defaults in
            defaults.set(["outputVolumePhrase": ["Loudness"], "futurePhrase": ["Keep"]], forKey: PhraseList.defaultsKey)
            PhraseList.seedDefaults(in: defaults)
            let aliases = PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))
            check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Volume", "Volume is the stock primary")
            check(aliases[.outputVolumePhrase] == ["Loudness", "Set volume"], "Existing aliases retain order; former stock wording remains editable")
            check((defaults.dictionary(forKey: PhraseList.defaultsKey)?["futurePhrase"] as? [String]) == ["Keep"], "Unknown settings survive")
            let rows = PhraseConfiguration(rows: Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map {
                ($0, [$0.savedValue(in: defaults)] + (aliases[$0] ?? []))
            }))
            for similar in [false, true] {
                let dictionaries = PhraseDictionaries(savedByTrigger: [:], active: rows)
                let slots: [PhraseSlot] = [.outputVolumePhrase, .spotifyVolumePhrase, .youtubeVolumePhrase]
                let patterns = slots.flatMap { slot in rows.phrases(for: slot).map {
                    PhrasePattern(slot: slot, text: $0, similar: similar, dictionaries: dictionaries)
                } }
                for ordered in [patterns, Array(patterns.reversed())] {
                    @MainActor func frame(_ text: String) -> [String] {
                        let sequence = DirectCommandSequence(text: text, patterns: ordered,
                            arguments: ValueArgumentEvidence.arguments(in: text, patterns: ordered))
                        var output = OutputCommandVolumePhrase(), spotify = SpotifyCommandVolumePhrase(), video = VolumeCommandPhrase()
                        output.audio(level: 0.2, seconds: 0.1, at: 0); spotify.audio(level: 0.2, seconds: 0.1, at: 0); video.audio(level: 0.2, seconds: 0.1, at: 0)
                        output.update(text, at: 1, timings: nil, commandSequence: sequence)
                        spotify.update(text, at: 1, timings: nil, commandSequence: sequence)
                        video.update(text, at: 1, timings: nil, commandSequence: sequence)
                        func owned(_ slot: PhraseSlot) -> [PhrasePattern] { ordered.filter { $0.registeredSlot == slot } }
                        let result = output.poll(at: 1, prefixes: owned(.outputVolumePhrase)).map { "output:" + $0.value.receiptTarget }
                            + spotify.poll(at: 1, prefixes: owned(.spotifyVolumePhrase)).map { "spotify:" + $0.value.receiptTarget }
                            + video.poll(at: 1, prefixes: owned(.youtubeVolumePhrase)).map { "video:" + $0.value.receiptTarget }
                        check(output.poll(at: 2, prefixes: owned(.outputVolumePhrase)).isEmpty
                            && spotify.poll(at: 2, prefixes: owned(.spotifyVolumePhrase)).isEmpty
                            && video.poll(at: 2, prefixes: owned(.youtubeVolumePhrase)).isEmpty, "Unchanged short-prefix recognition never replays")
                        return result
                    }
                    for (text, target) in [("Volume ten", "10"), ("Volume plus ten", "relative:10"), ("Volume minus ten", "relative:-10"),
                        ("Volume +10", "relative:10"), ("Volume − 10", "relative:-10"), ("Volume fifty percent", "50"),
                        ("Volume zero", "0"), ("Volume one hundred", "100"), ("Set volume ten", "10")] {
                        check(frame(text) == ["output:" + target], "One existing system owner accepts " + text)
                    }
                    for (text, target) in [("Spotify volume ten", "spotify:10"), ("Set Spotify volume plus ten", "spotify:relative:10"),
                        ("YouTube volume minus ten", "video:relative:-10"), ("Video volume fifty", "video:50")] {
                        check(frame(text) == [target], "Longer explicit target owns its embedded Volume in either pattern order")
                    }
                    if similar {
                        for (text, target) in [("Spot a five volume plus ten", "spotify:relative:10"),
                            ("Support five volume minus ten", "spotify:relative:-10"), ("You tube volume fifty", "video:50")] {
                            check(frame(text) == [target], "A longer explicit target spelling still owns the exact short Volume row")
                        }
                    }
                    for text in ["Volume", "Volume plus", "Volume 101", "Volume --10", "Volume plus -10", "Volume ten decibels", "Volume thirty point five",
                        "Spotify volume plus", "YouTube volume 101", "Video volume --10"] {
                        check(frame(text).isEmpty, "Incomplete or malformed short argument never dispatches")
                    }
                    let text = "Volume plus ten"
                    let arguments = OutputCommandVolumePhrase().presentedArguments(in: text, prefixes: ordered.filter { $0.registeredSlot == .outputVolumePhrase })
                    check(arguments.count == 1 && arguments.first?.argument == 1..<3, "The existing argument owner presents the full plus-ten span")
                    let signed = OutputCommandVolumePhrase().presentedArguments(in: "Volume − 10", prefixes: ordered.filter { $0.registeredSlot == .outputVolumePhrase })
                    check(signed.count == 1 && signed.first?.argument == 1..<2 && signed.first?.signUTF16 == 7, "Written-minus highlighting retains the validated sign")
                }
            }
            defaults.set(["outputVolumePhrase": ["Loudness"]], forKey: PhraseList.defaultsKey)
            PhraseList.seedDefaults(in: defaults)
            check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["Loudness"], "Later explicit alias deletion stays effective")
        }
        for customized in ["Level", ""] {
            withDefaults { defaults in
                defaults.set(customized, forKey: PhraseSlot.outputVolumePhrase.rawValue)
                PhraseList.seedDefaults(in: defaults)
                check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == nil, "Custom or empty primary is preserved")
            }
        }
        withDefaults { defaults in
            defaults.set("Volume", forKey: PhraseSlot.spotifyVolumePhrase.rawValue)
            PhraseList.seedDefaults(in: defaults)
            check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == nil, "An existing exact target owns Volume")
        }
        withDefaults { defaults in
            PhraseList.seedDefaults(in: defaults, customPhrases: ["Volume"])
            check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == nil, "A custom script keeps its exact Volume phrase")
        }
        withDefaults { defaults in
            PhraseList.seedDefaults(in: defaults, customPhrases: nil)
            check(!defaults.bool(forKey: PhraseList.outputVolumeShortPhraseDefaultsKey), "Unreadable custom configuration defers the new batch")
            PhraseList.seedDefaults(in: defaults, customPhrases: [])
            check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Volume"
                && PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["Set volume"], "Recovered configuration promotes Volume and retains old wording")
        }

        for primary in [nil, "Set volume", "set volume"] as [String?] {
            withDefaults { defaults in
                if let primary { defaults.set(primary, forKey: PhraseSlot.outputVolumePhrase.rawValue) }
                PhraseList.seedDefaults(in: defaults)
                check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Volume", "Only absent/old stock primary is promoted")
                check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["Set volume"], "Old stock wording is retained exactly once")
                PhraseList.seedDefaults(in: defaults)
                check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["Set volume"], "Primary migration is idempotent")
            }
        }
        for primary in ["Loudness", "", "Volume"] {
            withDefaults { defaults in
                defaults.set(primary, forKey: PhraseSlot.outputVolumePhrase.rawValue)
                defaults.set(["outputVolumePhrase": ["My old row"]], forKey: PhraseList.defaultsKey)
                PhraseList.seedDefaults(in: defaults)
                check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == primary, "Explicit custom/empty/already Volume primary stays unchanged")
                check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["My old row"], "Explicit primary retains its exact alias choices")
            }
        }
        withDefaults { defaults in
            defaults.set("Set volume", forKey: PhraseSlot.outputVolumePhrase.rawValue)
            defaults.set(true, forKey: PhraseList.outputVolumeShortPhraseDefaultsKey)
            defaults.set(["outputVolumePhrase": ["Loudness"]], forKey: PhraseList.defaultsKey)
            PhraseList.seedDefaults(in: defaults)
            check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Set volume", "Deleted short row never becomes a primary by fallback")
            check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["Loudness"], "Deleted short row is not re-added")
        }
        withDefaults { defaults in
            defaults.set("Set volume", forKey: PhraseSlot.outputVolumePhrase.rawValue)
            defaults.set(true, forKey: PhraseList.outputVolumeShortPhraseDefaultsKey)
            defaults.set(["outputVolumePhrase": ["Loudness", "Volume", "Keep"]], forKey: PhraseList.defaultsKey)
            defaults.set(["outputVolumePhrase": ["Old level"], "outputVolumePhrase:volume": [], "future-key": ["Retain"]], forKey: "phraseDictionaries")
            PhraseList.seedDefaults(in: defaults)
            let saved = defaults.dictionary(forKey: "phraseDictionaries") as! [String: [String]]
            check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Volume", "Existing short row becomes primary")
            check(PhraseList.decode(defaults.object(forKey: PhraseList.defaultsKey))[.outputVolumePhrase] == ["Loudness", "Keep", "Set volume"], "Promotion removes only the duplicate short row")
            check(saved["outputVolumePhrase:setvolume"] == ["Old level"] && saved["outputVolumePhrase"] == [], "Each spelling override follows its own old row, including explicit empty lists")
            check(saved["outputVolumePhrase:volume"] == nil && saved["future-key"] == ["Retain"], "Only the migrated spelling key moves; future data stays")
        }
        withDefaults { defaults in
            defaults.set(["showVoicePhrase": ["Volume"]], forKey: "phraseDictionaries")
            PhraseList.seedDefaults(in: defaults)
            check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Set volume", "An existing other-action spelling keeps Volume")
        }
        withDefaults { defaults in
            PhraseList.seedDefaults(in: defaults, conflictsWithSpeaker: { PhraseList.key($0.text) == "volume" })
            check(PhraseSlot.outputVolumePhrase.savedValue(in: defaults) == "Set volume", "An existing speaker owner keeps Volume")
        }

        final class Player {
            var level:Int?=40;var saved:SpotifyVolumeLease?;var writes:[Int]=[]
            func session()->SpotifyVolumeSession { .init(access:.init(read:{self.level},write:{value,expected,_ in
                guard self.level==expected else { throw SpotifyControlError.volumeChanged };self.writes.append(value);self.level=value;return value
            },load:{self.saved},save:{self.saved=$0})) }
        }
        let f=Player(),session=f.session()
        check(try session.adjustVolume(10,preservingForCall:false,callIdentifier:nil)==50,"Relative reads current40")
        f.level=70
        check(try session.adjustVolume(-10,preservingForCall:false,callIdentifier:nil)==60,"Fresh independent change reads current70")
        check(try session.adjustVolume(100,preservingForCall:false,callIdentifier:nil)==100,"Spotify upper clamp")
        check(try session.adjustVolume(-100,preservingForCall:false,callIdentifier:nil)==0,"Spotify lower clamp")
        f.level=nil;let prior=f.writes.count
        do { _=try session.adjustVolume(10,preservingForCall:false,callIdentifier:nil);preconditionFailure() }
        catch let error as SpotifyVolumeOperationFailure { check(error.beforeDispatch && f.writes.count==prior,"Unreadable Spotify never writes") }
        let manual=Player();manual.level=60;let lease=manual.session()
        _=try lease.reconcile(.active,callIdentifier:"call",limit:30)
        check(try lease.adjustVolume(10,preservingForCall:true,callIdentifier:"call")==40,"Relative uses actually lowered level")
        _=try lease.reconcile(.inactive)
        check(manual.level==40 && manual.saved==nil,"Call End preserves explicit relative manual choice")

        final class Hardware {
            let device=SystemOutputVolume.Device(id:10,uid:"owned",name:"Fixture")
            var changed=false;var values:[Float]=[0.2,0.1];var writes=0;var unsupported=false
            func control()->SystemOutputVolume { .init(hardware:.init(current:{self.changed ? .init(id:11,uid:"other",name:"Other") : self.device},controls:{_ in
                self.unsupported ? [] : self.values.enumerated().map { .init(selector:kAudioDevicePropertyVolumeScalar,element:UInt32($0.offset+1),value:$0.element) }
            },muted:{_ in true},write:{device,control,value in
                precondition(device==self.device && control.selector==kAudioDevicePropertyVolumeScalar)
                self.values[Int(control.element)-1]=value;self.writes+=1
            })) }
        }
        let h=Hardware(),control=h.control()
        let snapshot=try control.set(.relative(10),on:h.device)
        check(snapshot.percent==30 && snapshot.muted==true && abs(h.values[1]-0.15)<0.0001,"Mac adjusts peak and preserves stereo balance/mute")
        check(try control.set(.relative(100),on:h.device).percent==100,"Mac upper clamp")
        check(try control.set(.relative(-100),on:h.device).percent==0,"Mac lower clamp")
        h.unsupported=true;let before=h.writes
        do { _=try control.set(.relative(10),on:h.device);preconditionFailure() }
        catch let error as SystemOutputVolume.OperationFailure { check(error.beforeDispatch && h.writes==before,"Unsupported output truthfully refuses") }
        h.unsupported=false;h.changed=true
        do { _=try control.set(.relative(10),on:h.device);preconditionFailure() }
        catch let error as SystemOutputVolume.OperationFailure { check(error.beforeDispatch && h.writes==before,"Changed output cannot receive queued volume") }
        print("Relative volume: \(checks) parser/arithmetic/player/hardware checks passed; no real audio or device write.")
    }
}
