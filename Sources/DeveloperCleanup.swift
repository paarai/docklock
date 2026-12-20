import Foundation
import Darwin

/// Categories taken from the user's proven `cleanup-disk.sh --only tools,caches` workflow.
/// This allowlist intentionally excludes Trash, Archives, DeviceSupport, simulator devices,
/// Containers, Documents, Application Support, Git history and user downloads.
enum DeveloperCleanupKind: String, CaseIterable {
    case tools
    case system
    case browser
    case xcode

    var chineseTitle: String {
        switch self {
        case .tools: return "开发工具缓存"
        case .system: return "系统缓存"
        case .browser: return "浏览器缓存"
        case .xcode: return "编译缓存"
        }
    }

    var englishTitle: String {
        switch self {
        case .tools: return "Developer tool caches"
        case .system: return "System caches"
        case .browser: return "Browser caches"
        case .xcode: return "Build cache"
        }
    }
}

/// User-facing sections. The detail remains deliberately nested behind a disclosure;
/// the primary table shows broad, plain-language groups instead of every cache path.
enum DeveloperCleanupSection: String, CaseIterable {
    case ordinary
    case developerTools

    var kinds: Set<DeveloperCleanupKind> {
        switch self {
        case .ordinary: return [.system, .browser, .xcode]
        case .developerTools: return [.tools]
        }
    }
}

extension DeveloperCleanupKind {
    var section: DeveloperCleanupSection {
        switch self {
        case .tools: return .developerTools
        case .system, .browser, .xcode: return .ordinary
        }
    }
}

struct DeveloperCleanupRoot {
    let relativePath: String
    let kind: DeveloperCleanupKind
    let existsRequired: Bool
}

enum DeveloperCleanupPolicy {
    /// A strict home-relative allowlist. Never scan arbitrary user folders, symlinks or packages.
    static let roots: [DeveloperCleanupRoot] = [
        DeveloperCleanupRoot(relativePath: ".npm/_cacache", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".cache/yarn", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".cache/uv", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".cache/pip", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".cache/pypoetry", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".cache/codex-runtimes", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".cache/ms-playwright", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".m2/repository", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: ".gradle/caches", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/Homebrew", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/pip", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/org.swift.swiftpm", kind: .tools, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/GeoServices", kind: .system, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/com.apple.helpd", kind: .system, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/com.apple.appstoreagent", kind: .system, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/Google", kind: .browser, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/Firefox", kind: .browser, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/Microsoft Edge", kind: .browser, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Caches/com.microsoft.Edge", kind: .browser, existsRequired: false),
        DeveloperCleanupRoot(relativePath: "Library/Developer/Xcode/DerivedData", kind: .xcode, existsRequired: false)
    ]

    static func root(for relativePath: String) -> DeveloperCleanupRoot? {
        roots.first(where: {
            relativePath == $0.relativePath || relativePath.hasPrefix($0.relativePath + "/")
        })
    }

    static func allowed(_ relativePath: String) -> Bool {
        root(for: relativePath) != nil
    }
}

struct DeveloperCleanupItem: Identifiable, Equatable {
    let id: String
    let relativePath: String
    let url: URL
    let kind: DeveloperCleanupKind
    let bytes: Int64
    let fileCount: Int
    let isRoot: Bool
}

struct DeveloperCleanupScan {
    let items: [DeveloperCleanupItem]
    let skippedCount: Int
    let truncated: Bool
    let cancelled: Bool
    var errors: [String] = []
    var permissionDeniedCount: Int = 0
    var totalBytes: Int64 { items.reduce(0) { DeveloperCleanup.adding($0, $1.bytes) } }
}

struct DeveloperCleanupResult {
    let deletedCount: Int
    let deletedBytes: Int64
    let skippedCount: Int
    let errors: [String]
    let cancelled: Bool
}

/// Deliberately separate from the recoverable file scanner. A scan returns root directories
/// with measured byte totals; an explicit confirmed `delete` permanently removes only those
/// allowlisted roots after checking path, device/inode, ownership, flags and no-symlink ancestry.
final class DeveloperCleanup {
    private let home: URL
    private let homeComponents: [String]
    private let now: () -> Date
    private let candidateLimit = 2_000
    private let enumerationLimit = 150_000
    private var allowed: [String: DeveloperCleanupItem] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: @escaping () -> Date = Date.init) {
        self.home = home
        self.homeComponents = home.path.split(separator: "/").map(String.init)
        self.now = now
    }

    static func adding(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : value
    }

    private func openHome() throws -> CleanupDirectoryChain {
        guard home.isFileURL, home.path.hasPrefix("/"), !homeComponents.isEmpty else {
            throw DeveloperCleanupFailure("Home must be a non-root absolute file directory")
        }
        let chain = try CleanupDirectoryChain(components: homeComponents)
        try CleanupIO.ownerDirectory(chain.last)
        return chain
    }

    /// Read-only. Never creates, moves or deletes anything.
    func scan(cancellation: DiskCleanupCancellation) -> DeveloperCleanupScan {
        allowed.removeAll()
        var items: [DeveloperCleanupItem] = []
        var skipped = 0, enumerated = 0, permissionDenied = 0
        var truncated = false
        var errors: [String] = []
        func report(_ message: String, code: Int32? = nil) {
            if code == EACCES || code == EPERM { permissionDenied += 1 }
            if errors.count < 100 { errors.append(message) }
        }

        func walkSource(_ fd: Int32, prefix: String, depth: Int) -> (bytes: Int64, files: Int, unsafe: Bool) {
            var bytes: Int64 = 0, files = 0
            var unsafe = false
            guard depth <= 80 else { skipped += 1; report("Depth limit: \(prefix)"); return (bytes, files, true) }
            let duplicate = dup(fd)
            guard duplicate >= 0, let stream = fdopendir(duplicate) else {
                if duplicate >= 0 { Darwin.close(duplicate) }
                skipped += 1; report("Unable to enumerate \(prefix)"); return (bytes, files, true)
            }
            defer { closedir(stream) }
            while !cancellation.isCancelled && !truncated {
                errno = 0
                guard let entry = readdir(stream) else { break }
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingCString: $0) }
                }
                guard let name, name != ".", name != "..", CleanupIO.validComponent(name) else { skipped += 1; continue }
                if enumerated >= enumerationLimit { truncated = true; break }
                enumerated += 1
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    skipped += 1; report("stat \(prefix)/\(name)", code: errno); continue
                }
                let path = prefix + "/" + name
                if CleanupIO.isDirectory(info) {
                    guard info.st_uid == getuid(), info.st_flags & CleanupIO.lockedFlags == 0 else { skipped += 1; continue }
                    guard !CleanupIO.packageName(name) else { skipped += 1; continue }
                    do {
                        let child = try CleanupIO.openChildDirectory(fd, name: name, create: false, writable: false)
                        defer { Darwin.close(child) }
                        let result = walkSource(child, prefix: path, depth: depth + 1)
                        bytes = Self.adding(bytes, result.bytes); files += result.files
                        unsafe = unsafe || result.unsafe
                    } catch { skipped += 1; report("\(path): \(error)") }
                } else if (info.st_mode & S_IFMT) == S_IFREG {
                    guard info.st_uid == getuid(), info.st_nlink == 1, info.st_flags & CleanupIO.lockedFlags == 0 else {
                        skipped += 1; continue
                    }
                    bytes = Self.adding(bytes, Int64(max(0, info.st_size))); files += 1
                } else {
                    // Symlinks, devices, sockets and FIFOs are never followed or removed.
                    skipped += 1
                    unsafe = true
                }
            }
            return (bytes, files, unsafe)
        }

        if !cancellation.isCancelled {
            do {
                let homeChain = try openHome()
                for root in DeveloperCleanupPolicy.roots {
                    if cancellation.isCancelled || truncated { break }
                    let components = homeComponents + root.relativePath.split(separator: "/").map(String.init)
                    do {
                        let chain = try CleanupDirectoryChain(components: components)
                        guard homeChain.connected() else {
                            throw DeveloperCleanupFailure("Home ancestor changed")
                        }
                        guard DiskCleanupPolicy.roots(for: .userApproved).contains(where: {
                            root.relativePath == $0.relativePath || root.relativePath.hasPrefix($0.relativePath + "/")
                        }) || root.kind == .xcode else { continue }
                        for fd in chain.descriptors.dropFirst(homeChain.descriptors.count) {
                            try CleanupIO.ownerDirectory(fd)
                        }
                        var info = stat()
                        guard fstat(chain.last, &info) == 0 else { skipped += 1; continue }
                        let measured = walkSource(chain.last, prefix: root.relativePath, depth: 0)
                        guard !measured.unsafe, measured.files > 0, measured.bytes > 0 else { continue }
                        let item = DeveloperCleanupItem(
                            id: root.relativePath,
                            relativePath: root.relativePath,
                            url: home.appendingPathComponent(root.relativePath),
                            kind: root.kind,
                            bytes: measured.bytes,
                            fileCount: measured.files,
                            isRoot: true
                        )
                        items.append(item)
                        if items.count >= candidateLimit { truncated = true }
                    } catch let error as DeveloperCleanupFailure where error.isMissing {
                        continue
                    } catch {
                        skipped += 1; report("\(root.relativePath) skipped: \(error)")
                    }
                }
            } catch { skipped += 1; report("Scan refused: \(error)") }
        }
        items.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.relativePath < $1.relativePath }
        for item in items { allowed[item.id] = item }
        return DeveloperCleanupScan(items: items, skippedCount: skipped, truncated: truncated,
                                    cancelled: cancellation.isCancelled, errors: errors,
                                    permissionDeniedCount: permissionDenied)
    }

    /// Permanently deletes only previously scanned allowlisted roots. No parent directory, file-by-file
    /// traversal race is avoided by re-opening each root through a pinned, no-symlink directory chain
    /// and refusing any path whose identity changed since the preview. The delete is explicit and
    /// irreversible; it is scoped to caches that can be rebuilt or re-downloaded.
    func delete(_ items: [DeveloperCleanupItem], cancellation: DiskCleanupCancellation) -> DeveloperCleanupResult {
        var deleted = 0, skipped = 0, bytes: Int64 = 0
        var errors: [String] = [], seen = Set<String>()
        func report(_ message: String) { if errors.count < 100 { errors.append(message) } }
        func result() -> DeveloperCleanupResult {
            DeveloperCleanupResult(deletedCount: deleted, deletedBytes: bytes, skippedCount: skipped,
                                    errors: errors, cancelled: cancellation.isCancelled)
        }
        guard !cancellation.isCancelled else { return result() }
        for item in items {
            if cancellation.isCancelled { skipped += 1; continue }
            guard seen.insert(item.id).inserted, item.isRoot,
                  let original = allowed[item.id], original == item,
                  DeveloperCleanupPolicy.allowed(item.relativePath) else {
                skipped += 1; report("Unscanned, duplicate or forged candidate rejected: \(item.id)"); continue
            }
            do {
                let components = item.relativePath.split(separator: "/").map(String.init)
                let chain = try CleanupDirectoryChain(components: homeComponents + components)
                let parent = try CleanupDirectoryChain(components: homeComponents + components.dropLast())
                for fd in parent.descriptors.dropFirst(homeComponents.count) {
                    try CleanupIO.ownerDirectory(fd, writable: true)
                }
                var info = stat()
                guard fstat(chain.last, &info) == 0, CleanupIO.isDirectory(info),
                      info.st_uid == getuid(), info.st_flags & CleanupIO.lockedFlags == 0 else {
                    throw DeveloperCleanupFailure("Unsafe or changed cache root")
                }
                guard chain.connected(), parent.connected() else {
                    throw DeveloperCleanupFailure("Cache ancestry changed")
                }
                let leaf = components.last!
                if unlinkat(parent.last, leaf, AT_REMOVEDIR) != 0 {
                    // Directories containing entries cannot be removed via rmdir. Delete only
                    // known allowlisted cache contents through the root descriptor, never by
                    // recursively following symlinks from an untrusted path.
                    try removeContents(chain.last, relative: item.relativePath, cancellation: cancellation)
                    guard unlinkat(parent.last, leaf, AT_REMOVEDIR) == 0 else {
                        throw DeveloperCleanupFailure("Unable to remove empty cache root")
                    }
                }
                guard fstatat(parent.last, leaf, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
                    throw DeveloperCleanupFailure("Root still exists after removal")
                }
                deleted += 1; bytes = Self.adding(bytes, item.bytes)
            } catch let error as DeveloperCleanupFailure where error.isMissing {
                skipped += 1; report("Already removed: \(item.relativePath)")
            } catch {
                skipped += 1; report("\(item.relativePath): \(error)")
            }
        }
        return result()
    }

    /// Removes entries inside an already-pinned allowlisted cache directory. It never follows a
    /// symlink: directory entries are opened with O_NOFOLLOW and non-regular files are skipped.
    private func removeContents(_ fd: Int32, relative: String, cancellation: DiskCleanupCancellation) throws {
        let duplicate = dup(fd)
        guard duplicate >= 0, let stream = fdopendir(duplicate) else { throw DeveloperCleanupFailure("Unable to enumerate \(relative)") }
        defer { closedir(stream) }
        while !cancellation.isCancelled {
            let entry = readdir(stream)
            guard let entry else { break }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingCString: $0) }
            }
            guard let name, name != ".", name != "..", CleanupIO.validComponent(name) else { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw DeveloperCleanupFailure("stat \(relative)/\(name)") }
            guard info.st_uid == getuid(), info.st_flags & CleanupIO.lockedFlags == 0 else {
                throw DeveloperCleanupFailure("Unsafe content in \(relative)/\(name)")
            }
            if CleanupIO.isDirectory(info) {
                let child = try CleanupIO.openChildDirectory(fd, name: name, create: false, writable: true)
                defer { Darwin.close(child) }
                try removeContents(child, relative: relative + "/" + name, cancellation: cancellation)
                guard unlinkat(fd, name, AT_REMOVEDIR) == 0 else { throw DeveloperCleanupFailure("unable to remove directory after contents") }
            } else if (info.st_mode & S_IFMT) == S_IFREG {
                guard unlinkat(fd, name, 0) == 0 else { throw DeveloperCleanupFailure("remove regular file in \(relative)") }
            } else {
                throw DeveloperCleanupFailure("Refusing to follow or remove non-regular file \(relative)/\(name)")
            }
        }
    }
}

struct DeveloperCleanupFailure: Error, CustomStringConvertible {
    let description: String
    let code: Int32?
    var isMissing: Bool { code == ENOENT || description.contains("No such file") || description.contains("errno 2") }
    init(_ description: String, code: Int32? = nil) { self.description = description; self.code = code }
}
