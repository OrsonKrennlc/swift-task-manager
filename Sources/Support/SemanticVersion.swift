import Foundation

/// Minimal semantic version parser used to compare the running app with the latest GitHub release tag.
/// Accepts tags such as `v0.3.1`, `0.3.1`, `1.2` or `1.2.3-beta.1`.
public struct SemanticVersion: Equatable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        // Build metadata is ignored for precedence.
        if let plus = text.firstIndex(of: "+") {
            text = String(text[..<plus])
        }
        var prereleaseParts: [String] = []
        if let dash = text.firstIndex(of: "-") {
            let suffix = String(text[text.index(after: dash)...])
            prereleaseParts = suffix.split(separator: ".").map(String.init)
            text = String(text[..<dash])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count), let major = Int(parts[0]) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) : 0
        let patch = parts.count > 2 ? Int(parts[2]) : 0
        guard let minor, let patch else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prereleaseParts
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? core : "\(core)-\(prerelease.joined(separator: "."))"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true): return false
        case (true, false): return false // A release takes precedence over a prerelease.
        case (false, true): return true
        case (false, false):
            for (left, right) in zip(lhs.prerelease, rhs.prerelease) {
                if left == right { continue }
                switch (Int(left), Int(right)) {
                case let (left?, right?): return left < right
                case (_?, nil): return false
                case (nil, _?): return true
                default: return left < right
                }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }
}
