import Foundation

// “Volume undo” and “volume redo” walk the confirmed settings of one
// control on one target. Nothing goes to the front app's undo manager.
enum AdjustmentStep: String, Equatable {
    case undo, redo
}

struct AdjustmentHistory<Key: Equatable, Value: Equatable> {
    private struct Change {
        let before: Value
        var after: Value
        let occurrence: UUID?
    }
    private struct Track {
        let key: Key
        var changes: [Change] = []
        var cursor = 0
    }
    private var tracks: [Track] = []

    mutating func record(_ key: Key, from before: Value, to after: Value, occurrence: UUID? = nil) {
        guard before != after else { return }
        var track = tracks.firstIndex { $0.key == key }.map { tracks.remove(at: $0) } ?? Track(key: key)
        // A manual change begins a new, disconnected sequence. Undo must
        // never jump over it to a value we set several commands earlier.
        if track.cursor > 0, track.changes[track.cursor - 1].after != before { track = Track(key: key) }
        track.changes.removeSubrange(track.cursor...)
        if let occurrence, track.changes.last?.occurrence == occurrence {
            let first = track.changes.removeLast()
            if first.before != after {
                track.changes.append(Change(before: first.before, after: after, occurrence: occurrence))
            }
        } else {
            track.changes.append(Change(before: before, after: after, occurrence: occurrence))
        }
        if track.changes.count > 32 { track.changes.removeFirst() }
        track.cursor = track.changes.count
        tracks.append(track)
        if tracks.count > 32 { tracks.removeFirst() }
    }

    func transition(_ step: AdjustmentStep, on key: Key) -> (expected: Value, target: Value)? {
        guard let track = tracks.first(where: { $0.key == key }) else { return nil }
        let index = step == .undo ? track.cursor - 1 : track.cursor
        guard track.changes.indices.contains(index) else { return nil }
        let change = track.changes[index]
        return step == .undo ? (change.after, change.before) : (change.before, change.after)
    }

    // A peek consumes nothing. Advance once after a guarded write with
    // verified before and after values. Failure keeps the step available.
    @discardableResult
    mutating func confirm(_ step: AdjustmentStep, on key: Key, from before: Value, to after: Value) -> Bool {
        guard let move = transition(step, on: key), move.expected == before, move.target == after,
              let index = tracks.firstIndex(where: { $0.key == key }) else { return false }
        tracks[index].cursor += step == .undo ? -1 : 1
        return true
    }
}

enum AdjustmentHistoryError: Error {
    case empty, changed
    var message: String {
        self == .empty ? "No saved change for this command." : "The value changed outside Hey Mac."
    }
}

// Shared percentage-point arithmetic for Spotify, current Mac output and YouTube/Video volume.
// This has no device, player, persistence or command authority. — GPT-6.1 Sol
// The two ranges are the single source used by the spoken grammar and every target. — Claude Opus 5.5
enum VolumeAdjustment: Equatable {
    case absolute(Int), relative(Int)
    static let percentRange = 0...100
    static let relativeRange = -100...100

    var amount: Int {
        switch self { case .absolute(let value), .relative(let value): return value }
    }
    var isRelative: Bool { if case .relative = self { return true }; return false }
    var isValid: Bool { isRelative ? Self.relativeRange.contains(amount) : Self.percentRange.contains(amount) }
    var receiptTarget: String { isRelative ? "relative:\(amount)" : String(amount) }

    static func receipt(_ text: String) -> Self? {
        let relative = text.hasPrefix("relative:")
        let number = relative ? String(text.dropFirst(9)) : text
        guard let amount = Int(number), String(amount) == number else { return nil }
        let value: Self = relative ? .relative(amount) : .absolute(amount)
        return value.isValid ? value : nil
    }

    // A revised relative amount must never add another delta to a prior effect, so the
    // controller retires that receipt. Absolute-to-absolute stays an idempotent correction.
    // Shared by Spotify, Output and YouTube/Video volume. — Claude Opus 5.5
    static func revisionRetires(previousRelative: Bool, nextRelative: Bool, changed: Bool) -> Bool {
        changed && (previousRelative || nextRelative)
    }
    static func revisionRetires(_ previous: Self, _ next: Self) -> Bool {
        revisionRetires(previousRelative: previous.isRelative, nextRelative: next.isRelative, changed: previous != next)
    }

    // Ethan's “plus ten” adds ten percentage points, rather than ten percent
    // of the current value. A speaker already at95 therefore becomes100.
    func target(from current: Int) -> Int? {
        guard isValid, Self.percentRange.contains(current) else { return nil }
        return isRelative ? min(Self.percentRange.upperBound, max(Self.percentRange.lowerBound, current + amount)) : amount
    }
}
