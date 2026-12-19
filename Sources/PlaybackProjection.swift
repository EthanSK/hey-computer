import Accelerate

// Estimate only the part of the microphone explained by Mac playback.
// Hey Computer makes a speech decision. Lights Action estimates a level.
// Lights Action reserves a fresh tail. The speech detector uses all samples.
enum PlaybackProjection {
  static func fit(
    _ mic: [Float], _ reference: [Float], second: [Float]?, train: Int,
    search: ClosedRange<Int>, back: Int, ahead: Int, paths: Int,
    minimum: Float, floor: Float
  ) -> (rest: [Float], index: Int)? {
    let n = mic.count
    guard train > 0, train <= n, search.lowerBound >= 0, search.upperBound <= reference.count - n,
      second == nil || second?.count == reference.count, paths > 0, back >= 0, ahead >= 0
    else { return nil }
    let oldPower = energy(mic, 0..<train)
    guard oldPower > 0 else { return nil }
    func strongest(_ signal: [Float], _ range: ClosedRange<Int>, _ power: Float) -> (
      Match, [Float]
    )? {
      let left = peak(reference, signal, train, range, power)
      if let second, let right = peak(second, signal, train, range, power),
        right.explained > (left?.explained ?? 0)
      {
        return (right, second)
      }
      return left.map { ($0, reference) }
    }
    guard let (direct, channel) = strongest(mic, search, oldPower), direct.explained > minimum
    else { return nil }
    var rest = mic
    var component = direct
    var source = channel
    // Fit reflections together. Subtracting each peak just once leaves
    // a large echo when adjacent taps describe the same vowel. Build
    // an orthogonal basis on the older sound only, then apply the same
    // weights to any held-out samples.
    let nearby = max(0, direct.index - back)...min(reference.count - n, direct.index + ahead)
    var basis = [[Float]]()
    for _ in 0..<paths {
      var tap = Array(source[component.index..<(component.index + n)])
      let initial = energy(tap, 0..<train)
      for previous in basis {
        let weight = dot(tap, previous, train)
        vDSP_vsma(previous, 1, [-weight], tap, 1, &tap, 1, vDSP_Length(n))
      }
      let norm = energy(tap, 0..<train)
      guard norm > initial * 0.005 else { break }
      vDSP_vsmul(tap, 1, [1 / sqrt(norm)], &tap, 1, vDSP_Length(n))
      let weight = dot(tap, rest, train)
      vDSP_vsma(tap, 1, [-weight], rest, 1, &rest, 1, vDSP_Length(n))
      basis.append(tap)
      let power = energy(rest, 0..<train)
      if power < oldPower * 0.003 { break }
      guard let (next, path) = strongest(rest, nearby, power), next.explained > floor else { break }
      component = next
      source = path
    }
    return (rest, direct.index)
  }
  private static func dot(_ a: [Float], _ b: [Float], _ count: Int) -> Float {
    var value: Float = 0
    vDSP_dotpr(a, 1, b, 1, &value, vDSP_Length(count))
    return value
  }
  static func energy(_ a: [Float], _ range: Range<Int>) -> Float {
    guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= a.count else { return 0 }
    var energy: Float = 0
    a.withUnsafeBufferPointer {
      vDSP_svesq($0.baseAddress! + range.lowerBound, 1, &energy, vDSP_Length(range.count))
    }
    return energy
  }
  struct Match { let index: Int, gain: Float, explained: Float }
  static func peak(
    _ ref: [Float], _ sample: [Float], _ n: Int, _ range: ClosedRange<Int>, _ power: Float
  ) -> Match? {
    guard n > 0, n <= sample.count, range.lowerBound >= 0, range.upperBound <= ref.count - n,
      power > 0
    else { return nil }
    var scores = [Float](repeating: 0, count: range.count)
    ref.withUnsafeBufferPointer {
      vDSP_conv(
        $0.baseAddress! + range.lowerBound, 1, sample, 1, &scores, 1, vDSP_Length(range.count),
        vDSP_Length(n))
    }
    var total = Double(energy(ref, range.lowerBound..<(range.lowerBound + n)))
    var best: Float = 0
    var index = 0
    var gain: Float = 0
    for i in range {
      if i > range.lowerBound {
        let add = Double(ref[i + n - 1])
        let drop = Double(ref[i - 1])
        total += add * add - drop * drop
      }
      if total < 0.00002 { continue }
      let dot = scores[i - range.lowerBound]
      let quality = dot * dot / Float(total)
      if quality > best {
        best = quality
        index = i
        gain = dot / Float(total)
      }
    }
    guard best > 0, abs(gain) < 20, best.isFinite else { return nil }
    return Match(index: index, gain: gain, explained: best / power)
  }
}
