import Foundation

// One owner for “light brightness plus ten” and “light colour blue”, from
// speech or agent control. The Hue helper selects the lamps and verifies them.
// Keep exact, per-lamp baselines only in memory. A different set, manual
// adjustment or failed readback must never authorize an old undo.
@MainActor final class HueLights {
    struct Result {
        let confirmed: Bool
        let attempted: Bool
        let message: String
        var count = 0

        static func refused(_ reason: String) -> Result {
            Result(confirmed: false, attempted: false, message: reason)
        }
        static let unknown = Result(confirmed: false, attempted: true,
                                    message: "Couldn’t confirm every light. Check Philips Hue.")
    }
    struct Sample: Codable, Equatable {
        let id: UUID
        let level: Double?
        let xy: [Double]?
        let mirek: Int?
    }
    typealias Snapshot = [Sample]
    struct Request: Encodable {
        let control: String
        let expires: Double
        var level: Int?
        var delta: Int?
        var xy: [Double]?
        var expected: Snapshot?
        var target: Snapshot?
    }
    struct Response: Decodable {
        let status: String
        let count: Int
        let before: Snapshot?
        let after: Snapshot?
    }

    private let send: (Request, SpokenDispatchPermission?) async throws -> Response
    private var history = AdjustmentHistory<PhraseSlot, Snapshot>()
    private var busy = false
    init(send: @escaping (Request, SpokenDispatchPermission?) async throws -> Response = { request, permission in
        guard let helper = MicLightHelper.installed() else { throw MicLightHelper.Failure.missing }
        let data = try await helper.adjustLights(JSONEncoder().encode(request), permission: permission)
        return try JSONDecoder().decode(Response.self, from: data)
    }) {
        self.send = send
    }

    func apply(_ change: HueChange, slot: PhraseSlot, expires: Double,
               permission: SpokenDispatchPermission? = nil) async -> Result {
        guard !busy, expires > Date().timeIntervalSince1970,
              HueChange.fromReceipt(change.receipt, slot: slot) == change else {
            return .refused("Light command expired or busy.")
        }
        busy = true
        defer { busy = false }
        var request = Request(control: slot == .lightBrightnessPhrase ? "brightness" : "colour", expires: expires)
        switch change {
        case .level(.absolute(let amount)): request.level = amount
        case .level(.relative(let amount)), .rotate(let amount): request.delta = amount
        case .shade(let colour): request.xy = colour.xy
        case .history(let step):
            guard let move = history.transition(step, on: slot) else {
                return .refused(AdjustmentHistoryError.empty.message)
            }
            request.expected = move.expected
            request.target = move.target
        }
        let answer = await run(request, permission: permission)
        guard case .success(let reply) = answer else { return refusal(answer) }
        guard let before = reply.before, let after = reply.after, !before.isEmpty,
              before.count == reply.count, before.map(\.id) == after.map(\.id),
              Set(before.map(\.id)).count == before.count else { return .unknown }
        if case .history(let step) = change {
            guard history.confirm(step, on: slot, from: before, to: after) else { return .unknown }
        } else {
            history.record(slot, from: before, to: after)
        }
        let count = reply.count
        return Result(confirmed: true, attempted: before != after,
                      message: "\(slot.settingsTitle) · \(count) \(count == 1 ? "light" : "lights")", count: count)
    }

    func inspect(expires: Double) async -> Result {
        let answer = await run(Request(control: "inspect", expires: expires))
        guard case .success(let reply) = answer else { return refusal(answer) }
        return Result(confirmed: true, attempted: false, message: "Hue Bridge connected.", count: reply.count)
    }

    private enum Answer { case success(Response), failure(Result) }
    private func refusal(_ answer: Answer) -> Result {
        if case .failure(let result) = answer { return result }
        return .unknown
    }
    private func run(_ request: Request, permission: SpokenDispatchPermission? = nil) async -> Answer {
        do {
            let reply = try await send(request, permission)
            switch reply.status {
            case "ok": return .success(reply)
            case "changed": return .failure(.refused("Lights changed since the last command."))
            case "empty": return .failure(.refused("No available Hue lights are on."))
            case "busy": return .failure(.refused("Pause lighting effects first."))
            case "expired": return .failure(.refused("Light command expired."))
            case "unavailable": return .failure(.refused("Check the Hue Bridge connection."))
            default: return .failure(.unknown)
            }
        } catch is CancellationError {
            return .failure(.refused("Light command expired."))
        } catch MicLightHelper.Failure.missing {
            return .failure(.refused("Set up Philips Hue in Lights Action settings in Hey Mac."))
        } catch { return .failure(.unknown) }
    }
}
