import Foundation

/// The line format of the Satellite protocol: a command, then KEY=value parameters separated by spaces. A value may be quoted, a
/// backslash takes the next character literally, and a parameter without a value is a flag.
public struct Line: Equatable {
    public var command: String
    public var params: [String: String] = [:]
    public var flags: Set<String> = []

    public init(parsing text: some StringProtocol) {
        let bytes = Array(text.utf8)
        let end = bytes.firstIndex(of: UInt8(ascii: " ")) ?? bytes.count
        command = String(decoding: bytes[..<end], as: UTF8.self).uppercased()
        var cur: [UInt8] = []
        var quoted = false
        var i = end
        func flush(_ into: inout Line) {
            defer { cur.removeAll(keepingCapacity: true) }
            guard !cur.isEmpty else { return }
            if let eq = cur.firstIndex(of: UInt8(ascii: "=")) {
                into.params[String(decoding: cur[..<eq], as: UTF8.self)] = String(decoding: cur[(eq + 1)...], as: UTF8.self)
            } else {
                into.flags.insert(String(decoding: cur, as: UTF8.self))
            }
        }
        while i < bytes.count {
            let c = bytes[i]
            switch c {
            case UInt8(ascii: "\\"):
                i += 1
                if i < bytes.count { cur.append(bytes[i]) }
            case UInt8(ascii: "\""): quoted.toggle()
            case UInt8(ascii: " ") where !quoted: flush(&self)
            default: cur.append(c)
            }
            i += 1
        }
        flush(&self)
    }

    public func truthy(_ key: String) -> Bool {
        if flags.contains(key) { return true }
        guard let v = params[key]?.lowercased() else { return false }
        return v == "true" || v == "yes" || (Double(v) ?? 0) >= 1
    }

    /// A line to send. Values never hold a line break: one would end the line.
    public static func format(_ command: String, _ args: KeyValuePairs<String, String>) -> String {
        var s = command
        for (k, v) in args {
            let clean = v.filter { !$0.isNewline }.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            s += " \(k)=\"\(clean)\""
        }
        return s + "\n"
    }
}

/// "1.14.0" is at least "1.9".
public func apiVersion(_ v: String, atLeast want: String) -> Bool {
    let a = v.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    let b = want.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(a.count, b.count) {
        let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
        if x != y { return x > y }
    }
    return true
}
