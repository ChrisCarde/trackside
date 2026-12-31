import Foundation

/// The text of a `config.toml`, changed one value at a time.
///
/// It works on bytes and only ever replaces the value in question, so comments, order,
/// tokens and settings the app doesn't know stay exactly as they are.
public struct ConfigFile: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case integer(Int), string(String), strings([String]), boolean(Bool)
    }

    /// Where a value lives: `concurrent`, or `docker.cpus` of the runner at `runner`.
    public struct Key: Hashable, Sendable {
        public var runner: Int?
        public var name: String
        public static func global(_ name: String) -> Key { Key(runner: nil, name: name) }
        public static func runner(_ index: Int, _ name: String) -> Key { Key(runner: index, name: "runners.\(name)") }
        fileprivate var table: String { name.split(separator: ".").dropLast().joined(separator: ".") }
        fileprivate var leaf: String { String(name.split(separator: ".").last ?? "") }
    }

    public private(set) var bytes: [UInt8]
    public var text: String { String(decoding: bytes, as: UTF8.self) }

    public init(_ text: String) { bytes = Array(text.utf8) }
    public init(contentsOf url: URL) throws { bytes = Array(try Data(contentsOf: url)) }

    public var runnerCount: Int { scan().tables.count { $0.name == "runners" && $0.isRunner } }

    public func value(_ key: Key) -> Value? {
        scan().entries.last { $0.key == key }.flatMap { decode($0.value) }
    }

    /// `nil` takes the line out again.
    public mutating func set(_ key: Key, to value: Value?) {
        let layout = scan()
        guard let entry = layout.entries.last(where: { $0.key == key }) else {
            if let value { insert(key, value, layout) }
            return
        }
        switch value {
        case nil: bytes.removeSubrange(entry.lines)
        case .strings(let wanted)? where bytes[entry.value].first == UInt8(ascii: "["): edit(key, to: wanted)
        case let value?: bytes.replaceSubrange(entry.value, with: Self.encode(value).utf8)
        }
    }

    // MARK: Arrays

    /// Changes, adds or removes single elements, so an array over several lines keeps its shape and comments.
    private mutating func edit(_ key: Key, to wanted: [String]) {
        // One element at a time. The bound is for malformed files, where a change may not read back.
        for _ in 0...bytes.count {
            guard let entry = scan().entries.last(where: { $0.key == key }), let ranges = elements(entry.value) else { return }
            let current = ranges.map { string($0) }
            guard current != wanted else { return }
            let same = zip(current, wanted).prefix { $0 == $1 }.count
            if current.count == wanted.count {
                bytes.replaceSubrange(ranges[same], with: Self.encode(.string(wanted[same])).utf8)
            } else if current.count < wanted.count {
                let new = Array(Self.encode(.string(wanted[same])).utf8)
                if ranges.isEmpty {
                    bytes.insert(contentsOf: new, at: entry.value.lowerBound + 1)
                } else if same < ranges.count {
                    bytes.insert(contentsOf: new + [UInt8(ascii: ",")] + gap(before: ranges[same]), at: ranges[same].lowerBound)
                } else {
                    bytes.insert(contentsOf: [UInt8(ascii: ",")] + gap(before: ranges[same - 1]) + new, at: ranges[same - 1].upperBound)
                }
            } else {
                let range = ranges[same]
                if same + 1 < ranges.count {
                    bytes.removeSubrange(range.lowerBound..<ranges[same + 1].lowerBound)
                } else if same > 0, !bytes[ranges[same - 1].upperBound..<range.lowerBound].contains(Self.newline) {
                    bytes.removeSubrange(ranges[same - 1].upperBound..<range.upperBound)
                } else {
                    var end = range.upperBound
                    let comma = skipBlank(end)
                    if comma < bytes.count, bytes[comma] == UInt8(ascii: ",") { end = comma + 1 }
                    bytes.removeSubrange(range.lowerBound..<end)
                }
            }
        }
    }

    /// The space or line break that sets an element apart from the one before it.
    private func gap(before element: Range<Int>) -> [UInt8] {
        var start = element.lowerBound
        while start > 0, bytes[start - 1] == Self.space || bytes[start - 1] == Self.tab { start -= 1 }
        guard start > 0, bytes[start - 1] == Self.newline else { return [Self.space] }
        return [Self.newline] + bytes[start..<element.lowerBound]
    }

    // MARK: New lines

    private mutating func insert(_ key: Key, _ value: Value, _ layout: Layout) {
        let siblings = layout.entries.filter { $0.key.runner == key.runner && $0.table == key.table }
        let header = layout.tables.last { $0.runner == key.runner && $0.name == key.table }
        var line = "\(key.leaf) = \(Self.encode(value))\n", position = 0, indent: [UInt8] = []
        if let last = siblings.last {
            (position, indent) = (last.lines.upperBound, indentation(at: last.lines.lowerBound))
        } else if let header {
            (position, indent) = (header.lines.upperBound, indentation(at: header.lines.lowerBound) + [Self.space, Self.space])
        } else if key.runner != nil {
            // The runner has no such table yet: add it after everything else of that runner.
            guard let end = (layout.entries.filter { $0.key.runner == key.runner }.map(\.lines.upperBound)
                + layout.tables.filter { $0.runner == key.runner }.map(\.lines.upperBound)).max() else { return }
            position = end
            line = "  [\(key.table)]\n    " + line
        }
        var new = indent + Array(line.utf8)
        if position > 0, bytes[position - 1] != Self.newline { new.insert(Self.newline, at: 0) }
        bytes.insert(contentsOf: new, at: position)
    }

    private func indentation(at line: Int) -> [UInt8] {
        Array(bytes[line...].prefix { $0 == Self.space || $0 == Self.tab })
    }

    // MARK: Reading

    private static let newline = UInt8(ascii: "\n"), space = UInt8(ascii: " "), tab = UInt8(ascii: "\t")
    private static let carriageReturn = UInt8(ascii: "\r"), hash = UInt8(ascii: "#")

    fileprivate struct Entry { let key: Key, table: String, value: Range<Int>, lines: Range<Int> }
    fileprivate struct Table { let name: String, isRunner: Bool, runner: Int?, lines: Range<Int> }
    fileprivate struct Layout { var entries: [Entry] = [], tables: [Table] = [] }

    private func scan() -> Layout {
        var layout = Layout(), table = "", runner: Int?, runners = 0, i = 0
        while true {
            i = skipBlank(i)
            guard i < bytes.count else { return layout }
            let line = lineStart(i)
            if bytes[i] == UInt8(ascii: "[") {
                let isArray = i + 1 < bytes.count && bytes[i + 1] == UInt8(ascii: "[")
                let start = i + (isArray ? 2 : 1)
                let end = bytes[start...].firstIndex { $0 == UInt8(ascii: "]") || $0 == Self.newline } ?? bytes.count
                table = Self.path(bytes[start..<end])
                let isRunner = isArray && table == "runners"
                if isRunner { runner = runners; runners += 1 }
                else if table != "runners", !table.hasPrefix("runners.") { runner = nil }
                i = lineEnd(end)
                layout.tables.append(Table(name: table, isRunner: isRunner, runner: runner, lines: line..<i))
                continue
            }
            var equals = i
            while equals < bytes.count, bytes[equals] != UInt8(ascii: "="), bytes[equals] != Self.newline {
                equals = isQuote(equals) ? skipString(equals) : equals + 1
            }
            guard equals < bytes.count, bytes[equals] == UInt8(ascii: "=") else { i = lineEnd(equals); continue }
            var start = equals + 1
            while start < bytes.count, bytes[start] == Self.space || bytes[start] == Self.tab { start += 1 }
            let end = skipValue(start)
            let name = Self.path(bytes[i..<equals]), full = table.isEmpty ? name : "\(table).\(name)"
            i = lineEnd(end)
            let key = Key(runner: runner, name: full)
            layout.entries.append(Entry(key: key, table: table, value: start..<end, lines: line..<i))
        }
    }

    /// `runners . "docker"` is `runners.docker`.
    private static func path(_ raw: ArraySlice<UInt8>) -> String {
        String(decoding: raw.filter { ![space, tab, carriageReturn, UInt8(ascii: "\""), UInt8(ascii: "'")].contains($0) }, as: UTF8.self)
    }

    private func lineStart(_ i: Int) -> Int { (bytes[..<i].lastIndex(of: Self.newline) ?? -1) + 1 }
    /// Just past the line break.
    private func lineEnd(_ i: Int) -> Int { bytes[min(i, bytes.count)...].firstIndex(of: Self.newline).map { $0 + 1 } ?? bytes.count }

    /// Skips spaces, line breaks and comments.
    private func skipBlank(_ start: Int) -> Int {
        var i = start
        while i < bytes.count {
            if [Self.space, Self.tab, Self.newline, Self.carriageReturn].contains(bytes[i]) { i += 1 }
            else if bytes[i] == Self.hash { i = lineEnd(i) }
            else { break }
        }
        return i
    }

    private func isQuote(_ i: Int) -> Bool { bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") }

    private func isTripleQuote(_ i: Int) -> Bool {
        i + 2 < bytes.count && bytes[i + 1] == bytes[i] && bytes[i + 2] == bytes[i]
    }

    private func skipString(_ start: Int) -> Int {
        let quote = bytes[start], escapes = quote == UInt8(ascii: "\"")
        let isLong = isTripleQuote(start)
        var i = start + (isLong ? 3 : 1)
        while i < bytes.count {
            if escapes, bytes[i] == UInt8(ascii: "\\") { i += 2; continue }
            if bytes[i] == quote {
                guard isLong else { return i + 1 }
                if isTripleQuote(i) {
                    i += 3
                    // Up to two quotes may sit right before the closing three.
                    while i < bytes.count, bytes[i] == quote { i += 1 }
                    return i
                }
            } else if !isLong, bytes[i] == Self.newline { return i }
            i += 1
        }
        return bytes.count
    }

    private func skipValue(_ start: Int) -> Int {
        guard start < bytes.count else { return start }
        if isQuote(start) { return skipString(start) }
        if bytes[start] == UInt8(ascii: "[") || bytes[start] == UInt8(ascii: "{") {
            var depth = 0, i = start
            while i < bytes.count {
                switch bytes[i] {
                case UInt8(ascii: "["), UInt8(ascii: "{"): depth += 1; i += 1
                case UInt8(ascii: "]"), UInt8(ascii: "}"):
                    depth -= 1; i += 1
                    if depth == 0 { return i }
                case Self.hash: i = lineEnd(i)
                default: i = isQuote(i) ? skipString(i) : i + 1
                }
            }
            return bytes.count
        }
        let stops = [Self.hash, Self.newline, Self.carriageReturn, UInt8(ascii: ","), UInt8(ascii: "]"), UInt8(ascii: "}")]
        var end = bytes[start...].firstIndex { stops.contains($0) } ?? bytes.count
        while end > start, bytes[end - 1] == Self.space || bytes[end - 1] == Self.tab { end -= 1 }
        return end
    }

    /// The ranges of an array's strings, or nil if it holds anything else.
    private func elements(_ array: Range<Int>) -> [Range<Int>]? {
        guard bytes[array].first == UInt8(ascii: "[") else { return nil }
        var result: [Range<Int>] = [], i = skipBlank(array.lowerBound + 1)
        while i < array.upperBound - 1 {
            guard isQuote(i) else { return nil }
            let end = skipString(i)
            result.append(i..<end)
            i = skipBlank(end)
            if i < array.upperBound, bytes[i] == UInt8(ascii: ",") { i = skipBlank(i + 1) }
        }
        return result
    }

    private func decode(_ range: Range<Int>) -> Value? {
        guard let first = bytes[range].first else { return nil }
        if isQuote(range.lowerBound) { return .string(string(range)) }
        if first == UInt8(ascii: "[") { return elements(range).map { .strings($0.map { string($0) }) } }
        let raw = String(decoding: bytes[range], as: UTF8.self)
        if raw == "true" || raw == "false" { return .boolean(raw == "true") }
        return Int(raw.replacing("_", with: "")).map(Value.integer)
    }

    private func string(_ range: Range<Int>) -> String {
        let quotes = isTripleQuote(range.lowerBound) && range.count >= 6 ? 3 : 1
        guard range.count >= quotes * 2 else { return "" }
        var raw = String(decoding: bytes[(range.lowerBound + quotes)..<(range.upperBound - quotes)], as: UTF8.self)
        if quotes == 3, raw.hasPrefix("\n") { raw.removeFirst() }
        guard bytes[range.lowerBound] == UInt8(ascii: "\"") else { return raw }

        var result = "", scalars = raw.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\\" else { result.unicodeScalars.append(scalar); continue }
            switch scalars.next() {
            case "n": result += "\n"
            case "t": result += "\t"
            case "r": result += "\r"
            case "b": result += "\u{8}"
            case "f": result += "\u{C}"
            case "e": result += "\u{1B}"
            case let length? where length == "u" || length == "U":
                let digits = (0..<(length == "u" ? 4 : 8)).compactMap { _ in scalars.next() }
                if let code = UInt32(String(String.UnicodeScalarView(digits)), radix: 16), let decoded = Unicode.Scalar(code) {
                    result.unicodeScalars.append(decoded)
                }
            case let other?: result.unicodeScalars.append(other)
            case nil: break
            }
        }
        return result
    }

    static func encode(_ value: Value) -> String {
        switch value {
        case .integer(let number): return "\(number)"
        case .boolean(let flag): return "\(flag)"
        case .strings(let list): return "[" + list.map { encode(.string($0)) }.joined(separator: ", ") + "]"
        case .string(let text):
            var result = "\""
            for scalar in text.unicodeScalars {
                switch scalar {
                case "\"": result += "\\\""
                case "\\": result += "\\\\"
                case "\n": result += "\\n"
                case "\t": result += "\\t"
                case "\r": result += "\\r"
                case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                    let hex = String(scalar.value, radix: 16, uppercase: true)
                    result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                default: result.unicodeScalars.append(scalar)
                }
            }
            return result + "\""
        }
    }
}
