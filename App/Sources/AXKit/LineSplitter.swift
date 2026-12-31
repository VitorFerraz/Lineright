import Foundation
import CoreGraphics

/// Splits a character range into one sub-range per visual line.
/// Measures the first character's height H, then binary-search for the first end index where bounds(start..<i).height > H.
/// Costs O(lines * log(chars per line)) measurements; results are cached per call.
public struct LineSplitter {
    public typealias Measure = (NSRange) -> CGRect?
    public private(set) var measurements = 0
    private var cache: [NSRange: CGRect] = [:]
    private let measure: Measure

    public init(measure: @escaping Measure) { self.measure = measure }

    private mutating func m(_ r: NSRange) -> CGRect? {
        if let c = cache[r] { return c }
        measurements += 1
        let v = measure(r)
        if let v { cache[r] = v }
        return v
    }

    /// Returns sub-ranges, one per line. Tolerance absorbs sub-pixel noise.
    public mutating func split(_ range: NSRange, tolerance: CGFloat = 2) -> [NSRange] {
        guard range.length > 1 else { return [range] }
        var out: [NSRange] = []
        var start = range.location
        let end = range.location + range.length
        while start < end {
            guard let first = m(NSRange(location: start, length: 1)) else { out.append(NSRange(location: start, length: end - start)); break }
            let h = first.height
            guard let whole = m(NSRange(location: start, length: end - start)) else { out.append(NSRange(location: start, length: end - start)); break }
            if h == 0 || whole.height <= h + tolerance {
                out.append(NSRange(location: start, length: end - start))
                break
            }
            // Smallest i in (start+1 ... end) with height(start..<i) > h.
            var lo = start + 1, hi = end
            while lo < hi {
                let mid = (lo + hi) / 2
                let r = m(NSRange(location: start, length: mid - start))
                if let r, r.height > h + tolerance { hi = mid } else { lo = mid + 1 }
            }
            let lineEnd = lo - 1 // last index that still fits on one line
            let len = max(1, lineEnd - start)
            out.append(NSRange(location: start, length: len))
            start += len
        }
        return out
    }
}

/// Uses AXLineForIndex + AXRangeForLine (cheap and exact on NSTextView).
public extension AXElement {
    func splitByLineAPI(_ range: NSRange) -> [NSRange]? {
        guard let l0 = lineForIndex(range.location),
              let l1 = lineForIndex(max(range.location, range.location + range.length - 1)) else { return nil }
        var out: [NSRange] = []
        for l in l0...l1 {
            guard let lr = rangeForLine(l) else { return nil }
            let s = max(lr.location, range.location)
            let e = min(lr.location + lr.length, range.location + range.length)
            if e > s { out.append(NSRange(location: s, length: e - s)) }
        }
        return out
    }
}
