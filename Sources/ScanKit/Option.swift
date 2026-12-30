import Foundation

/// One setting of a driver, as `scanimage -A` prints it.
public struct Option: Sendable, Equatable, Codable {
    public enum Values: Sendable, Equatable, Codable {
        case words([String])
        case numbers([Double])
        case range(ClosedRange<Double>, step: Double)
        case flag
        case free
    }

    public let name: String  // without dashes: "resolution", "x"
    public let values: Values
    public let unit: String  // "mm", "pel", "dpi", "bit" or empty
    public let value: String?
    public let usable: Bool  // false if inactive or only a sensor of the scanner

    public var words: [String] { if case .words(let w) = values { w } else { [] } }

    /// Reads the whole list. Lines it does not understand are left out: a driver may add anything.
    public static func parse(_ text: String) -> [Option] {
        text.split(separator: "\n").compactMap { line(String($0)) }
    }

    private static func line(_ text: String) -> Option? {
        // exactly four spaces; explanations are indented by eight
        guard let m = match(#"^ {4}--?([A-Za-z][\w-]*)(.*)$"#, text), let name = m[1] else { return nil }
        var rest = m[2] ?? "", marks: [String] = []
        while let tail = match(#" \[([^\[\]]*)\]$"#, rest), let whole = tail[0], let mark = tail[1] {  // [value] and then [inactive], [advanced], [read-only] or [hardware]
            marks.insert(mark, at: 0)
            rest.removeLast(whole.count)
        }
        let states = ["inactive", "advanced", "read-only", "hardware"]
        let state = marks.last.flatMap { states.contains($0) ? $0 : nil }
        let value = marks.first.flatMap { marks.count == 1 && state != nil ? nil : $0 }
        let (values, unit) = kinds(rest)
        return Option(name: name, values: values, unit: unit, value: value, usable: state == nil || state == "advanced")
    }

    private static func kinds(_ text: String) -> (Values, String) {
        if text.hasPrefix("[=(") { return (.flag, "") }
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("auto|") { t.removeFirst(5) }
        if t.hasPrefix("|") { t.removeFirst() }  // scanimage prints one too many before a list of numbers
        if let r = match(#"^(-?[\d.e+-]+?)\.\.(-?[\d.]+(?:e[+-]?\d+)?)([A-Za-z%]*)(?:,\.\.\.)?(?: \(in steps of ([\d.e+-]+)\))?$"#, t),
           let low = r[1].flatMap(Double.init), let high = r[2].flatMap(Double.init), low <= high {
            return (.range(low...high, step: r[4].flatMap(Double.init) ?? 0), r[3] ?? "")
        }
        if let n = match(#"^((?:-?[\d.]+\|)*-?[\d.]+)([A-Za-z%]*)(?:,\.\.\.)?$"#, t), let list = n[1] {
            let numbers = list.split(separator: "|").compactMap { Double($0) }
            if !numbers.isEmpty { return (.numbers(numbers), n[2] ?? "") }
        }
        if t.isEmpty || t.hasPrefix("<") || t.hasPrefix("{") { return (.free, "") }
        return (.words(t.components(separatedBy: "|")), "")
    }
}

public extension [Option] {
    subscript(name: String) -> Option? { first { $0.name == name && $0.usable } }
}
