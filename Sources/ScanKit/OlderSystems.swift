import Foundation

extension Task where Success == Never, Failure == Never {
    package static func sleep(seconds: Double) async throws { try await sleep(nanoseconds: UInt64(seconds * 1e9)) }
}

/// What the groups of a pattern found in the text, the whole match first. Swift's own patterns need macOS 13.
package func match(_ pattern: String, _ text: String) -> [String?]? {
    guard let m = try! NSRegularExpression(pattern: pattern).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
}
