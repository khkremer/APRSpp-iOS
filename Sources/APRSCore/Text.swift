import Foundation

// Helpers that let the Kotlin string code port over almost line for line.
//
// APRS++ keeps an info field as a Latin-1 string: one character per byte, so a packet goes back out byte for byte.
// Here the same holds: those strings have one Unicode scalar per byte, and the helpers below index by scalar.

extension String {
    /// One character per byte (ISO 8859-1).
    public init<S: Sequence>(latin1 bytes: S) where S.Element == UInt8 {
        var v = String.UnicodeScalarView()
        for b in bytes { v.append(Unicode.Scalar(b)) }
        self = String(v)
    }

    /// The bytes of a Latin-1 string; characters beyond U+00FF become "?" (as Java's encoder does).
    public var latin1: [UInt8] { unicodeScalars.map { $0.value <= 0xFF ? UInt8($0.value) : 0x3F } }

    var scalars: [Unicode.Scalar] { Array(unicodeScalars) }

    /// Length in scalars.
    var len: Int { unicodeScalars.count }

    /// Scalar at [i].
    func at(_ i: Int) -> Unicode.Scalar { unicodeScalars[unicodeScalars.index(unicodeScalars.startIndex, offsetBy: i)] }

    /// Scalars [from, to), clamped to the string.
    func sub(_ from: Int, _ to: Int? = nil) -> String {
        let u = unicodeScalars
        let n = u.count
        let a = Swift.max(0, Swift.min(from, n)), b = Swift.max(a, Swift.min(to ?? n, n))
        return String(u[u.index(u.startIndex, offsetBy: a)..<u.index(u.startIndex, offsetBy: b)])
    }

    func take(_ n: Int) -> String { sub(0, n) }

    func padEnd(_ n: Int, _ c: Character = " ") -> String { len >= n ? self : self + String(repeating: c, count: n - len) }

    func padStart(_ n: Int, _ c: Character = " ") -> String { len >= n ? self : String(repeating: c, count: n - len) + self }

    /// Kotlin's trim(): drops whitespace as Java counts it (which includes the 0x1C–0x1F separators) from both ends.
    func ktTrim() -> String {
        let u = scalars
        var a = 0, b = u.count
        while a < b && u[a].isKtWhitespace { a += 1 }
        while b > a && u[b - 1].isKtWhitespace { b -= 1 }
        return String(String.UnicodeScalarView(u[a..<b]))
    }

    func trimEnd(_ chars: Set<Unicode.Scalar>) -> String {
        var u = scalars
        while let l = u.last, chars.contains(l) { u.removeLast() }
        return String(String.UnicodeScalarView(u))
    }

    /// Kotlin's substringBefore: everything before the first [c], or the whole string.
    func before(_ c: Unicode.Scalar) -> String {
        guard let i = scalars.firstIndex(of: c) else { return self }
        return sub(0, i)
    }

    /// Kotlin's substringAfter: everything after the first [c], or [missing].
    func after(_ c: Unicode.Scalar, missing: String) -> String {
        guard let i = scalars.firstIndex(of: c) else { return missing }
        return sub(i + 1)
    }

    var nilIfEmpty: String? { isEmpty ? nil : self }

    /// Splits keeping empty pieces, as Kotlin's split does.
    func splitAll(_ c: Character) -> [String] { split(separator: c, omittingEmptySubsequences: false).map(String.init) }
}

extension Unicode.Scalar {
    var isKtWhitespace: Bool {
        switch value {
        case 0x09...0x0D, 0x1C...0x20: return true
        default: return properties.isWhitespace
        }
    }

    var isAsciiDigit: Bool { value >= 0x30 && value <= 0x39 }

    /// The code point as an Int (Kotlin's `Char.code`).
    var code: Int { Int(value) }

    func inRange(_ a: Unicode.Scalar, _ b: Unicode.Scalar) -> Bool { value >= a.value && value <= b.value }
}

/// The character for a code 0–255.
func chr(_ v: Int) -> String { String(Character(Unicode.Scalar(UInt8(truncatingIfNeeded: v)))) }

/// Java's Math.round(double): floor(x + 0.5).
func jround(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }

/// Kotlin's "%0Nd" formatting for an Int.
func zeroPad(_ v: Int, _ width: Int) -> String {
    let s = String(abs(v))
    return (v < 0 ? "-" : "") + s.padStart(width - (v < 0 ? 1 : 0), "0")
}

/// A compiled regular expression with the Kotlin calls the port needs.
struct Rx: @unchecked Sendable {
    let re: NSRegularExpression
    /// The same pattern, required to cover the whole input (for matchEntire).
    private let whole: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        re = try! NSRegularExpression(pattern: pattern, options: options)
        whole = try! NSRegularExpression(pattern: "(?:" + pattern + ")\\z", options: options)
    }

    struct Match {
        /// The whole match.
        let value: String
        /// Groups 1…n; "" for a group that took no part (as Kotlin's groupValues).
        let groups: [String]
        subscript(i: Int) -> String { i == 0 ? value : groups[i - 1] }
    }

    /// The first match anywhere (Kotlin's find).
    func find(_ s: String) -> Match? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let groups = (1..<Swift.max(1, m.numberOfRanges)).map { i -> String in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
        return Match(value: ns.substring(with: m.range), groups: groups)
    }

    /// Kotlin's matchEntire.
    func matchEntire(_ s: String) -> Match? {
        let ns = s as NSString
        guard let m = whole.firstMatch(in: s, options: [.anchored], range: NSRange(location: 0, length: ns.length)) else { return nil }
        let groups = (1..<Swift.max(1, m.numberOfRanges)).map { i -> String in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
        return Match(value: s, groups: groups)
    }

    func matches(_ s: String) -> Bool { matchEntire(s) != nil }

    func replaceAll(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }
}
