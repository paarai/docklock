import Foundation

enum DiskCleanupRisk: Int, CaseIterable {
    case routine = 1, lowRisk = 2, userApproved = 3, excluded = 4
    var localizationKey: String { "cleanup.risk.\(rawValue)" }
}

enum DiskCleanupScope: Int, CaseIterable {
    case routine = 1, lowRisk = 2, userApproved = 3
    var maximumRisk: DiskCleanupRisk { DiskCleanupRisk(rawValue: rawValue)! }
}

struct DiskCleanupRoot {
    let relativePath: String
    let category: DiskCleanupCategory
    let risk: DiskCleanupRisk
    let recursive: Bool
}

/// A home-relative allowlist, not a generic disk cleaner. Unknown locations are never eligible.
enum DiskCleanupPolicy {
    private static let allRoots: [DiskCleanupRoot] = [
        DiskCleanupRoot(relativePath: "Library/Logs", category: .logs, risk: .routine, recursive: true),
        DiskCleanupRoot(relativePath: "Library/Caches", category: .caches, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: "Library/Developer/Xcode/DerivedData", category: .development, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: "Library/Developer/CoreSimulator/Caches", category: .development, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: ".cache/uv", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: ".cache/pip", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: ".cache/yarn", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: ".cache/codex-runtimes", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: ".cache/ms-playwright", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: ".npm/_cacache", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: "Library/pnpm/store", category: .tools, risk: .lowRisk, recursive: true),
        DiskCleanupRoot(relativePath: "Downloads", category: .downloads, risk: .userApproved, recursive: false)
    ]

    static func roots(for scope: DiskCleanupScope) -> [DiskCleanupRoot] {
        allRoots.filter { $0.risk.rawValue <= scope.maximumRisk.rawValue }
    }

    static func risk(category: DiskCleanupCategory, relativePath: String) -> DiskCleanupRisk {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }),
              let root = allRoots.first(where: { $0.category == category && relativePath.hasPrefix($0.relativePath + "/") })
        else { return .excluded }
        let descendants = Array(components.dropFirst(root.relativePath.split(separator: "/").count))
        guard root.recursive || descendants.count == 1 else { return .excluded }
        let protectedNames: Set<String> = ["archives", "devicesupport", "devices", "docker", "colima", ".colima",
            "application support", "containers", "documents", "photos", "pictures", ".trash", ".ssh", ".gnupg"]
        guard !descendants.contains(where: { protectedNames.contains($0.lowercased()) }) else { return .excluded }
        let name = components.last!
        let suffix = (name as NSString).pathExtension.lowercased()
        let sensitive: Set<String> = ["pem", "key", "p8", "p12", "pfx", "db", "sqlite", "sqlite3",
            "db-shm", "db-wal", "sqlite-shm", "sqlite-wal", "sqlite3-shm", "sqlite3-wal", "keychain", "keychain-db"]
        guard !sensitive.contains(suffix), !name.lowercased().hasPrefix("id_rsa"),
              !name.lowercased().hasPrefix("id_ed25519") else { return .excluded }
        if category == .logs && !logName(name) { return .excluded }
        if category == .downloads && !["dmg", "pkg", "zip", "tar", "gz", "tgz", "7z"].contains(suffix) { return .excluded }
        return root.risk
    }

    static func acceptsFile(category: DiskCleanupCategory, relativePath: String) -> Bool {
        risk(category: category, relativePath: relativePath) != .excluded
    }

    static func isMoveAllowed(_ item: DiskCleanupItem, allowUserApproved: Bool) -> Bool {
        let risk = risk(category: item.category, relativePath: item.relativePath)
        return risk != .excluded && (risk.rawValue < DiskCleanupRisk.userApproved.rawValue || allowUserApproved)
    }

    private static func logName(_ name: String) -> Bool {
        if name.hasSuffix(".log") || name.hasSuffix(".log.gz") { return true }
        guard let range = name.range(of: ".log.", options: .backwards) else { return false }
        let suffix = name[range.upperBound...]
        return !suffix.isEmpty && suffix.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }
}
