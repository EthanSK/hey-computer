// Ethan's "command list" for Voice comes from one loaded snapshot. Command words are private
// data, never instructions or evidence of an effect. Only the projection owner can supply rows.
// No executable, argv, working directory, device UID or chat identity belongs here. — GPT-6.2 Astra
import Foundation
import CryptoKit

struct CommandInventory {
    enum Profile: String, CaseIterable { case local = "local-private", shareable }
    enum View: String, CaseIterable { case json, voice }
    enum Load: String, Encodable { case notLoaded, absent, loaded, invalid, unreadable
        var complete: Bool { self == .absent || self == .loaded }
    }
    struct Build: Encodable { let version, build: String }
    struct Row: Encodable {
        enum Kind: String, Encodable { case builtin, custom, independent, legacy }
        let kind: Kind
        var id: String
        var title: String
        var groupID: String?
        var scope = "ambient"
        var configuredEnabled = true
        var recognition = "active"
        var actionAvailability = "conditional"
        var operationRefs: [String] = []
        var grammar: String?
        var repeats: Repeats?
        var pluralsEnabled: Bool?
        var sentenceTiming: String?
        var sentenceTimingEffective: String?
        var sentenceTimingEnabled: Bool?
        var beforeAndAfterPhrases: [String]? // Private exceptions to the row's general timing.
        var sentenceTimingKey: String? // Private operation key; never copied into shareable rows.
        var rejectionWords: Rejections? // Private configured text; omitted in shareable rows.
        var rejectionWordsKey: String?
        var sentenceDetection: SentenceDetection?
        var phrases: [Form] = []
        var targets: [Target] = []
        var conditionalSpellings: [Conditional]?
        var active: Bool { configuredEnabled && recognition == "active" }
    }
    struct Conditional: Encodable { let text, requires: String }
    struct SentenceDetection: Encodable { let mode: String; let before, after: [String] }
    struct Rejections: Encodable { let before, after: [String] }
    struct Form: Encodable {
        let role: String
        var text: String
        var issue: String?
        var ownerSlot: String?
        var spellingSource: String?
        var configuredSpellings: [String] = []
        var effectiveSpellings: [String] = []
        var derivedPlurals: [String] = []
        var connectors: [String]?
    }
    struct Target: Encodable {
        var id: String
        var label: String?
        var names: [String]
        var effectiveNames: [String]
        var derivedPlurals: [String] = []
        var excludedNames: [String] = []
        var exclusionSource: String?
        var binding: String
        var recognition: String
        var connectedness = "unknown"
    }
    struct Repeats: Encodable { let enabled: Bool, maximum: Int, requiresTimes: Bool }

    let rows: [Row]
    let customLoadStatus: Load
    let generation: UInt64
    let similarPhrases: Bool
    let running: Build
    let installed: Build?
    let observedAt: Double
    let settingsRevision: String

    enum Failure: Error { case invalidPage, size }

    func result(profile: Profile, view: View, cursor: String?) throws -> [String: Any] {
        guard profile == .local || view == .json else { throw Failure.invalidPage }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Hash only the logical, profile-specific inventory. No time, page, alias UUID,
        // remembered thread or unrelated setting enters the command revision. — GPT-6.2 Astra
        let visible = profile == .local ? rows : rows.enumerated().map { $1.shareable(at: $0) }
        let generation = profile == .local ? self.generation : nil
        let signature = Signature(profile: profile.rawValue, running: running, generation: generation,
                                  customLoadStatus: customLoadStatus, similarPhrases: similarPhrases, commands: visible)
        let revision = SHA256.hash(data: try encoder.encode(signature)).map { String(format: "%02x", $0) }.joined()
        let selected = view == .voice ? visible.filter(\.active) : visible
        func token(_ index: Int) -> String { "1.\(profile.rawValue).\(view.rawValue).\(revision).\(index)" }
        var start = 0
        if let cursor {
            guard cursor.utf8.count <= 128, let suffix = cursor.split(separator: ".").last,
                  let index = Int(suffix), index > 0, index < selected.count, token(index) == cursor else {
                throw Failure.invalidPage
            }
            start = index
        }
        var result: [String: Any] = [
            "schemaVersion": 1, "privacyScope": profile.rawValue, "view": view.rawValue,
            "observedAt": observedAt, "running": try Self.object(running, encoder),
            "installedStatus": installed == nil ? "unknown" : "matchesRunning",
            "installed": try installed.map { try Self.object($0, encoder) } ?? NSNull(),
            "commandRevision": revision, "similarPhrases": similarPhrases,
            "customLoadStatus": customLoadStatus.rawValue, "configComplete": customLoadStatus.complete,
            "diskSyncStatus": "unknown",
            "counts": ["rows": visible.count, "active": visible.filter(\.active).count,
                       "groups": Set(visible.compactMap(\.groupID)).count,
                       "legacy": visible.filter { $0.kind == .legacy }.count,
                       "independent": visible.filter { $0.kind == .independent }.count,
                       "loadedCustom": visible.filter { $0.kind == .custom }.count],
            "variantsExpanded": false
        ]
        var omitted = ["deviceBindings", "executables", "dynamicAppCatalog", "destinationCombinations"]
        if let generation {
            result["settingsRevision"] = settingsRevision
            result["loadedGeneration"] = generation
        } else {
            omitted += ["settingsRevision", "loadedGeneration", "personalValues"]
        }
        if !customLoadStatus.complete { result["customErrorCode"] = customLoadStatus.rawValue }
        // The mailbox includes a receipt envelope. MCP may also quote the JSON as text and
        // include structuredContent. Budget the encoded bytes with room for both wrappers.
        var commands: [Any] = [], lines: [String] = [], used = 0, end = start, shortened = false
        while end < selected.count {
            let row = selected[end]
            let data = try view == .voice ? encoder.encode(row.voiceLine()) : encoder.encode(row)
            if data.count > Self.pageBudget {
                // A single definition may be larger than the entire transport. Keep an explicit
                // position/count marker so it cannot swallow later commands or loop a cursor.
                if end > start { break }
                shortened = true
                omitted.append("oversizedRow[\(end)]")
                if view == .json {
                    commands.append(["position": end, "kind": row.kind.rawValue, "oversized": true,
                                     "phraseCount": row.phrases.count, "targetCount": row.targets.count])
                }
                end += 1
                break
            }
            guard used + data.count <= Self.pageBudget else { break }
            if view == .voice { lines.append(try JSONDecoder().decode(String.self, from: data)) }
            else { commands.append(try JSONSerialization.jsonObject(with: data)) }
            used += data.count + 2
            end += 1
        }
        if view == .voice { result["text"] = lines.joined(separator: "\n") }
        else { result["commands"] = commands }
        result["nextCursor"] = end < selected.count ? token(end) as Any : NSNull()
        result["truncated"] = shortened || end < selected.count
        result["omittedFields"] = omitted
        guard try JSONSerialization.data(withJSONObject: result, options: [.withoutEscapingSlashes]).count < 112 * 1024
        else { throw Failure.size }
        return result
    }

    private struct Signature: Encodable {
        let profile: String, running: Build, generation: UInt64?, customLoadStatus: Load, similarPhrases: Bool, commands: [Row]
    }
    private static let pageBudget = 96 * 1024
    private static func object(_ build: Build, _ encoder: JSONEncoder) throws -> Any {
        try JSONSerialization.jsonObject(with: encoder.encode(build))
    }
}

private extension CommandInventory.Row {
    // Only fixed built-in IDs, titles, grammar and safe status metadata survive. Placeholders are
    // deterministic in the complete ordered snapshot, before slicing it into pages.
    func shareable(at position: Int) -> Self {
        let custom = kind == .custom
        var row = Self(kind: kind, id: custom ? "custom-\(position)" : id, title: custom ? "Custom" : title,
                       groupID: custom ? nil : groupID, scope: scope, configuredEnabled: configuredEnabled,
                       recognition: recognition, actionAvailability: actionAvailability, operationRefs: operationRefs,
                       grammar: grammar, repeats: repeats, pluralsEnabled: pluralsEnabled)
        row.sentenceTiming = sentenceTiming
        row.sentenceTimingEffective = sentenceTimingEffective
        row.sentenceTimingEnabled = sentenceTimingEnabled
        row.phrases = phrases.enumerated().map { index, form in
            .init(role: form.role, text: "phrase-\(position)-\(index)", issue: form.issue,
                  spellingSource: form.spellingSource)
        }
        row.targets = targets.enumerated().map { index, target in
            .init(id: "target-\(position)-\(index)", names: [], effectiveNames: [],
                  binding: target.binding, recognition: target.recognition)
        }
        return row
    }

    func voiceLine() throws -> String {
        // One JSON record per physical line. Phrases stay inside quoted values even when
        // user-authored strings include markup, fences or Unicode line/paragraph separators.
        let eligible = phrases.filter { $0.issue == nil }
        var fields: [String: Any] = ["scope": scope, "say": eligible.map {
            [$0.text] + $0.effectiveSpellings + $0.derivedPlurals
        }]
        if kind != .custom { fields["owner"] = id }
        if let grammar { fields["argument"] = grammar }
        if let sentenceTiming { fields["sentenceTiming"] = sentenceTiming }
        if let beforeAndAfterPhrases { fields["beforeAndAfterPhrases"] = beforeAndAfterPhrases }
        if let sentenceTimingEffective { fields["sentenceTimingEffective"] = sentenceTimingEffective }
        if let sentenceTimingEnabled { fields["sentenceTimingEnabled"] = sentenceTimingEnabled }
        if let rule = sentenceDetection, rule.mode != "off" {
            fields["sentenceDetection"] = ["mode": rule.mode, "before": rule.before, "after": rule.after] as [String: Any]
        }
        if let rejectionWords, !rejectionWords.before.isEmpty || !rejectionWords.after.isEmpty {
            fields["rejectionWords"] = ["before": rejectionWords.before, "after": rejectionWords.after]
        }
        if let conditionalSpellings {
            fields["conditional"] = conditionalSpellings.map { ["text": $0.text, "requires": $0.requires] }
        }
        let connectors = eligible.compactMap(\.connectors)
        if !connectors.isEmpty { fields["connectors"] = connectors }
        let names = targets.filter { $0.recognition == "active" }.map { $0.effectiveNames + $0.derivedPlurals }
        if !names.isEmpty { fields["names"] = names }
        if let repeats, repeats.enabled { fields["repeat"] = "1…\(repeats.maximum)" + (repeats.requiresTimes ? " times" : " [times]") }
        let bytes = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        var result = String(decoding: bytes, as: UTF8.self)
        for character in ["<", ">", "&", "`", "\u{2028}", "\u{2029}", "\u{0085}"] {
            result = result.replacingOccurrences(of: character, with: String(format: "\\u%04x", character.unicodeScalars.first!.value))
        }
        return result
    }
}
