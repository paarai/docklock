import Foundation
import Darwin

enum DiskCleanupCategory: String { case caches, logs, development, tools, downloads }

struct DiskCleanupItem: Identifiable {
    let id: String
    let url: URL
    let category: DiskCleanupCategory
    let bytes: Int64
    let modifiedAt: Date
    let relativePath: String
    var risk: DiskCleanupRisk { DiskCleanupPolicy.risk(category: category, relativePath: relativePath) }
    fileprivate let snapshot: CleanupSnapshot?
    fileprivate let scanToken: UUID?

    // A caller-created item is never an authorized scan result.
    init(id: String, url: URL, category: DiskCleanupCategory, bytes: Int64,
         modifiedAt: Date, relativePath: String) {
        self.id = id; self.url = url; self.category = category; self.bytes = bytes
        self.modifiedAt = modifiedAt; self.relativePath = relativePath
        snapshot = nil; scanToken = nil
    }

    fileprivate init(url: URL, category: DiskCleanupCategory, relativePath: String,
                     snapshot: CleanupSnapshot, token: UUID) {
        self.id = url.path; self.url = url; self.category = category
        bytes = snapshot.file.size; modifiedAt = snapshot.file.modifiedDate
        self.relativePath = relativePath; self.snapshot = snapshot; scanToken = token
    }
}

struct DiskCleanupScan {
    let items: [DiskCleanupItem]
    let skippedCount: Int
    let truncated: Bool
    let cancelled: Bool
    var errors: [String] = []
    var permissionDeniedCount: Int = 0
    var totalBytes: Int64 { items.reduce(0) { CleanupIO.addBytes($0, $1.bytes) } }
}

struct DiskCleanupResult {
    let movedCount: Int
    let movedBytes: Int64
    let skippedCount: Int
    let batchURL: URL?
    let errors: [String]
    let cancelled: Bool
}

final class DiskCleanupCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

fileprivate struct CleanupDirectoryStamp: Equatable {
    let name: String
    let device: Int64
    let inode: UInt64
    init(name: String, info: stat) {
        self.name = name; device = Int64(info.st_dev); inode = UInt64(info.st_ino)
    }
    func matches(_ info: stat) -> Bool {
        CleanupIO.isDirectory(info) && device == Int64(info.st_dev) && inode == UInt64(info.st_ino)
    }
}

fileprivate struct CleanupFileStamp: Equatable, Codable {
    let device: Int64
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanoseconds: Int64
    let changedSeconds: Int64
    let changedNanoseconds: Int64
    let accessedSeconds: Int64
    let accessedNanoseconds: Int64
    let mode: UInt32
    let owner: UInt32
    let links: UInt64
    let flags: UInt32
    init(_ info: stat) {
        device = Int64(info.st_dev); inode = UInt64(info.st_ino); size = Int64(info.st_size)
        modifiedSeconds = Int64(info.st_mtimespec.tv_sec)
        modifiedNanoseconds = Int64(info.st_mtimespec.tv_nsec)
        changedSeconds = Int64(info.st_ctimespec.tv_sec)
        changedNanoseconds = Int64(info.st_ctimespec.tv_nsec)
        accessedSeconds = Int64(info.st_atimespec.tv_sec)
        accessedNanoseconds = Int64(info.st_atimespec.tv_nsec)
        mode = UInt32(info.st_mode); owner = info.st_uid; links = UInt64(info.st_nlink)
        flags = info.st_flags
    }
    var modifiedDate: Date {
        Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1e9)
    }
    var accessedDate: Date {
        Date(timeIntervalSince1970: Double(accessedSeconds) + Double(accessedNanoseconds) / 1e9)
    }
}

fileprivate struct CleanupSnapshot: Equatable {
    let file: CleanupFileStamp
    let parents: [CleanupDirectoryStamp]
}

fileprivate struct CleanupFailure: Error, CustomStringConvertible {
    let description: String
    var code: Int32? = nil
}

/// All descriptors remain pinned until the operation finishes. No ancestor is resolved through a symlink.
fileprivate final class CleanupDirectoryChain {
    var descriptors: [Int32] = []
    var stamps: [CleanupDirectoryStamp] = []
    var last: Int32 { descriptors.last! }
    deinit { for fd in descriptors.reversed() { Darwin.close(fd) } }

    init(components: [String], expected: [CleanupDirectoryStamp]? = nil) throws {
        let root = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw CleanupIO.failure("open /") }
        descriptors.append(root)
        var info = stat()
        guard fstat(root, &info) == 0 else { throw CleanupIO.failure("fstat /") }
        stamps.append(CleanupDirectoryStamp(name: "/", info: info))
        if let expected, expected.count != components.count + 1 {
            throw CleanupFailure(description: "Ancestor snapshot length changed")
        }
        if let expected, !expected[0].matches(info) {
            throw CleanupFailure(description: "Root identity changed")
        }
        for (index, name) in components.enumerated() {
            guard CleanupIO.validComponent(name), !CleanupIO.packageName(name) else {
                throw CleanupFailure(description: "Unsafe/package ancestor: \(name)")
            }
            var before = stat()
            guard fstatat(last, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw CleanupIO.failure("stat directory \(name)")
            }
            guard CleanupIO.isDirectory(before) else {
                throw CleanupFailure(description: "Not a non-symlink directory: \(name)")
            }
            let fd = openat(last, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw CleanupIO.failure("open directory \(name)") }
            descriptors.append(fd)
            guard fstat(fd, &info) == 0 else { throw CleanupIO.failure("fstat directory \(name)") }
            let stamp = CleanupDirectoryStamp(name: name, info: before)
            guard stamp.matches(info), expected == nil || expected![index + 1].matches(info) else {
                throw CleanupFailure(description: "Ancestor identity changed: \(name)")
            }
            stamps.append(stamp)
        }
        guard connected() else { throw CleanupFailure(description: "Ancestor replaced during open") }
    }

    func connected() -> Bool {
        guard descriptors.count == stamps.count else { return false }
        var info = stat()
        guard fstat(descriptors[0], &info) == 0, stamps[0].matches(info) else { return false }
        for index in 1..<descriptors.count {
            guard fstatat(descriptors[index - 1], stamps[index].name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  stamps[index].matches(info) else { return false }
        }
        return true
    }
}

fileprivate enum CleanupIO {
    static let lockedFlags = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND)
    static func isDirectory(_ info: stat) -> Bool { (info.st_mode & S_IFMT) == S_IFDIR }
    static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
    static func packageName(_ name: String) -> Bool {
        let suffix = (name as NSString).pathExtension.lowercased()
        return ["app", "bundle", "framework", "plugin", "kext", "pkg", "mpkg", "rtfd",
                "photoslibrary", "photolibrary", "xcodeproj", "xcworkspace", "playground"].contains(suffix)
    }
    static func failure(_ operation: String) -> CleanupFailure {
        let code = errno
        return CleanupFailure(description: "\(operation): \(String(cString: strerror(code))) (errno \(code))", code: code)
    }
    static func addBytes(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : value
    }
    static func descriptorPath(_ fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let result = buffer.withUnsafeMutableBufferPointer { fcntl(fd, F_GETPATH, $0.baseAddress!) }
        guard result == 0 else { return nil }
        return buffer.withUnsafeBufferPointer { String(validatingCString: $0.baseAddress!) }
    }
    static func ownerDirectory(_ fd: Int32, writable: Bool = false) throws {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw failure("fstat owned directory") }
        guard isDirectory(info), info.st_uid == getuid(), info.st_flags & lockedFlags == 0 else {
            throw CleanupFailure(description: "Directory is not unlocked/current-user owned")
        }
        let permissions = writable ? W_OK | X_OK : R_OK | X_OK
        guard faccessat(fd, ".", permissions, 0) == 0 else { throw failure("directory permissions") }
    }
    static func openChildDirectory(_ parent: Int32, name: String, create: Bool,
                                   writable: Bool = true) throws -> Int32 {
        guard validComponent(name), !packageName(name) else {
            throw CleanupFailure(description: "Unsafe destination component")
        }
        if create && mkdirat(parent, name, 0o700) != 0 && errno != EEXIST {
            throw failure("create directory \(name)")
        }
        var before = stat()
        guard fstatat(parent, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw failure("stat destination directory \(name)")
        }
        guard isDirectory(before), before.st_uid == getuid() else {
            throw CleanupFailure(description: "Unsafe/non-owned directory: \(name)")
        }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure("open destination directory \(name)") }
        do {
            var after = stat()
            guard fstat(fd, &after) == 0, CleanupDirectoryStamp(name: name, info: before).matches(after) else {
                throw CleanupFailure(description: "Destination directory changed: \(name)")
            }
            try ownerDirectory(fd, writable: writable)
            return fd
        } catch { Darwin.close(fd); throw error }
    }

    // Write planned recovery information durably before any source rename. Temporary files are retained on failure.
    static func writeManifest(_ manifest: CleanupManifest, directory: Int32) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        let temporary = ".manifest-\(UUID().uuidString).json"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw failure("create recovery manifest") }
        defer { Darwin.close(fd) }
        try data.withUnsafeBytes { raw in
            var written = 0
            while written < raw.count {
                let count = Darwin.write(fd, raw.baseAddress!.advanced(by: written), raw.count - written)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw failure("write recovery manifest") }
                written += count
            }
        }
        guard fsync(fd) == 0 else { throw failure("sync recovery manifest") }
        guard renameat(directory, temporary, directory, "manifest.json") == 0 else {
            throw failure("publish recovery manifest")
        }
        // Directory fsync is not supported on every filesystem; syncing the file above is mandatory.
        if fsync(directory) != 0 && errno != EINVAL && errno != ENOTSUP {
            throw failure("sync recovery directory")
        }
    }
}

fileprivate struct CleanupManifest: Encodable {
    struct Entry: Encodable {
        let sourcePath: String
        let relativePath: String
        let destinationRelativePath: String
        let category: String
        let risk: Int
        let metadata: CleanupFileStamp
        var status: String
        var error: String?
        var observedAfterMove: CleanupFileStamp?
        var observedDestinationPath: String?
    }
    let version = 1
    let batchID: String
    let createdAt: Date
    let homePath: String
    let recoveryInstructions = "Files were moved, not permanently deleted. Restore manually using sourcePath and destinationRelativePath. Empty Trash manually to actually release storage; Finder Put Back is not required or guaranteed."
    var state: String
    var entries: [Entry]
}

/// Call scan and moveToTrash on the same serial background queue. Only cancellation is shared across threads.
/// This engine never clears Trash, removes directories, copies across volumes, or asks for elevated access.
final class DiskCleanup {
    private let home: URL
    private let homeComponents: [String]
    private let minimumAge: TimeInterval
    private let now: () -> Date
    private var allowed: [String: DiskCleanupItem] = [:]
    private let enumerationLimit = 50_000
    private let candidateLimit = 10_000

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         minimumAge: TimeInterval = 30 * 24 * 60 * 60, now: @escaping () -> Date = Date.init) {
        // Foundation standardizedFileURL can rewrite /private/var to the symlink /var on macOS.
        // Preserve the caller's literal absolute path; the descriptor walk validates every component.
        self.home = home
        homeComponents = self.home.path.split(separator: "/").map(String.init)
        self.minimumAge = minimumAge.isFinite ? max(0, minimumAge) : 30 * 24 * 60 * 60
        self.now = now
    }

    private func openHome() throws -> CleanupDirectoryChain {
        guard home.isFileURL, home.path.hasPrefix("/"), !homeComponents.isEmpty else {
            throw CleanupFailure(description: "Home must be a non-root absolute file directory")
        }
        let chain = try CleanupDirectoryChain(components: homeComponents)
        try CleanupIO.ownerDirectory(chain.last)
        return chain
    }

    private func eligible(_ info: stat, parent: Int32, name: String, category: DiskCleanupCategory, relativePath: String,
                          reference: Date) -> Bool {
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_size > 0, info.st_flags & CleanupIO.lockedFlags == 0 else { return false }
        let metadata = CleanupFileStamp(info)
        let cutoff = reference.addingTimeInterval(-minimumAge)
        guard cutoff.timeIntervalSince1970.isFinite, metadata.modifiedDate <= cutoff,
              metadata.accessedDate <= cutoff else { return false }
        guard DiskCleanupPolicy.acceptsFile(category: category, relativePath: relativePath) else { return false }
        return faccessat(parent, name, R_OK, 0) == 0
    }

    func scan(cancellation: DiskCleanupCancellation, scope: DiskCleanupScope = .lowRisk) -> DiskCleanupScan {
        allowed.removeAll()
        var items: [DiskCleanupItem] = []
        var skipped = 0, enumerated = 0
        var truncated = false
        var errors: [String] = []
        var permissionDenied = 0
        let token = UUID(), reference = now()
        func report(_ message: String, code: Int32? = nil) {
            if code == EACCES || code == EPERM { permissionDenied += 1 }
            if errors.count < 100 { errors.append(message) }
        }
        func walk(_ fd: Int32, relative: String, category: DiskCleanupCategory,
                  parents: [CleanupDirectoryStamp], depth: Int, recursive: Bool) {
            guard !cancellation.isCancelled && !truncated else { return }
            guard depth <= 128 else { skipped += 1; report("Depth limit skipped: \(relative)"); return }
            let duplicate = dup(fd)
            guard duplicate >= 0 else {
                let error = CleanupIO.failure("dup \(relative)")
                skipped += 1; report(error.description, code: error.code); return
            }
            guard let stream = fdopendir(duplicate) else {
                let error = CleanupIO.failure("enumerate \(relative)")
                Darwin.close(duplicate); skipped += 1; report(error.description, code: error.code); return
            }
            defer { closedir(stream) }
            while !cancellation.isCancelled && !truncated {
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 {
                        let error = CleanupIO.failure("read directory \(relative)")
                        skipped += 1; report(error.description, code: error.code)
                    }
                    break
                }
                let decodedName = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingCString: $0) }
                }
                if decodedName == "." || decodedName == ".." { continue }
                if enumerated >= enumerationLimit { truncated = true; break }
                enumerated += 1
                guard let name = decodedName else { skipped += 1; report("Non-UTF8 filename skipped: \(relative)"); continue }
                guard CleanupIO.validComponent(name) else { skipped += 1; continue }
                let path = relative + "/" + name
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    let error = CleanupIO.failure("stat \(path)")
                    skipped += 1; report(error.description, code: error.code); continue
                }
                if CleanupIO.isDirectory(info) {
                    guard recursive, DiskCleanupPolicy.acceptsFile(category: category, relativePath: path + "/probe.log") else {
                        skipped += 1; continue
                    }
                    let url = home.appendingPathComponent(path)
                    let package = CleanupIO.packageName(name) || ((try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true)
                    guard !package, info.st_uid == getuid(), info.st_flags & CleanupIO.lockedFlags == 0 else {
                        skipped += 1; continue
                    }
                    do {
                        let child = try CleanupIO.openChildDirectory(fd, name: name, create: false, writable: false)
                        defer { Darwin.close(child) }
                        var current = stat()
                        guard fstat(child, &current) == 0, CleanupDirectoryStamp(name: name, info: info).matches(current) else {
                            skipped += 1; report("Directory changed: \(path)"); continue
                        }
                        walk(child, relative: path, category: category,
                             parents: parents + [CleanupDirectoryStamp(name: name, info: current)], depth: depth + 1, recursive: recursive)
                    } catch { skipped += 1; report("\(path): \(error)", code: (error as? CleanupFailure)?.code) }
                } else {
                    errno = 0
                    if eligible(info, parent: fd, name: name, category: category, relativePath: path, reference: reference) {
                        let snapshot = CleanupSnapshot(file: CleanupFileStamp(info), parents: parents)
                        let item = DiskCleanupItem(url: home.appendingPathComponent(path), category: category,
                                                   relativePath: path, snapshot: snapshot, token: token)
                        items.append(item)
                        if items.count >= candidateLimit { truncated = true }
                    } else {
                        skipped += 1
                        if errno == EACCES || errno == EPERM { report("Permission skipped: \(path)", code: errno) }
                    }
                }
            }
        }
        if !cancellation.isCancelled {
            do {
                let homeChain = try openHome()
                for policyRoot in DiskCleanupPolicy.roots(for: scope) {
                    if cancellation.isCancelled || truncated { break }
                    let relative = policyRoot.relativePath
                    do {
                        let root = try CleanupDirectoryChain(components: homeComponents + relative.split(separator: "/").map(String.init))
                        guard Array(root.stamps.prefix(homeChain.stamps.count)) == homeChain.stamps else {
                            throw CleanupFailure(description: "Home ancestor changed")
                        }
                        // Validate every directory below home, not just the final two components.
                        for fd in root.descriptors.dropFirst(homeChain.descriptors.count) { try CleanupIO.ownerDirectory(fd) }
                        walk(root.last, relative: relative, category: policyRoot.category, parents: root.stamps, depth: 0,
                             recursive: policyRoot.recursive)
                    } catch let error as CleanupFailure where error.code == ENOENT {
                        // Optional roots are commonly absent; absence is not a scan error.
                        continue
                    } catch { skipped += 1; report("\(relative) skipped: \(error)", code: (error as? CleanupFailure)?.code) }
                }
            } catch { skipped += 1; report("Scan refused: \(error)", code: (error as? CleanupFailure)?.code) }
        }
        items.sort { $0.relativePath < $1.relativePath }
        for item in items { allowed[item.id] = item }
        return DiskCleanupScan(items: items, skippedCount: skipped, truncated: truncated,
                               cancelled: cancellation.isCancelled, errors: errors, permissionDeniedCount: permissionDenied)
    }

    func moveToTrash(_ items: [DiskCleanupItem], cancellation: DiskCleanupCancellation,
                     allowUserApproved: Bool = false) -> DiskCleanupResult {
        var moved = 0, bytes: Int64 = 0, skipped = 0
        var errors: [String] = [], selected: [DiskCleanupItem] = []
        var batchURL: URL?
        var seen = Set<String>()
        func report(_ message: String) { if errors.count < 100 { errors.append(message) } }
        func result() -> DiskCleanupResult {
            DiskCleanupResult(movedCount: moved, movedBytes: bytes, skippedCount: skipped,
                              batchURL: batchURL, errors: errors, cancelled: cancellation.isCancelled)
        }
        guard !cancellation.isCancelled else { return result() }
        for item in items {
            guard seen.insert(item.id).inserted, let original = allowed[item.id],
                  item.scanToken != nil, item.scanToken == original.scanToken,
                  item.snapshot == original.snapshot, item.url == original.url,
                  item.relativePath == original.relativePath, item.category == original.category,
                  item.bytes == original.bytes, item.modifiedAt == original.modifiedAt else {
                skipped += 1; report("Unscanned, duplicate or forged candidate rejected: \(item.id)"); continue
            }
            guard DiskCleanupPolicy.isMoveAllowed(original, allowUserApproved: allowUserApproved) else {
                skipped += 1; report("Risk policy/explicit approval rejected: \(item.relativePath)"); continue
            }
            selected.append(original)
        }
        guard !selected.isEmpty, !cancellation.isCancelled else { return result() }
        do {
            let homeChain = try openHome()
            let trash = try CleanupIO.openChildDirectory(homeChain.last, name: ".Trash", create: true)
            defer { Darwin.close(trash) }
            var trashInfo = stat()
            guard fstat(trash, &trashInfo) == 0 else { throw CleanupIO.failure("stat Trash") }
            let trashStamp = CleanupDirectoryStamp(name: ".Trash", info: trashInfo)
            let batchID = "DockLock-" + UUID().uuidString
            guard mkdirat(trash, batchID, 0o700) == 0 else { throw CleanupIO.failure("create Trash batch") }
            let batch = try CleanupIO.openChildDirectory(trash, name: batchID, create: false)
            defer { Darwin.close(batch) }
            var batchInfo = stat()
            guard fstat(batch, &batchInfo) == 0 else { throw CleanupIO.failure("stat batch") }
            let batchStamp = CleanupDirectoryStamp(name: batchID, info: batchInfo)
            batchURL = home.appendingPathComponent(".Trash").appendingPathComponent(batchID)
            func destinationConnected() -> Bool {
                var info = stat()
                return homeChain.connected()
                    && fstatat(homeChain.last, ".Trash", &info, AT_SYMLINK_NOFOLLOW) == 0 && trashStamp.matches(info)
                    && fstatat(trash, batchID, &info, AT_SYMLINK_NOFOLLOW) == 0 && batchStamp.matches(info)
            }
            var manifest = CleanupManifest(batchID: batchID, createdAt: now(), homePath: home.path,
                state: "planned", entries: selected.map {
                    CleanupManifest.Entry(sourcePath: $0.url.path, relativePath: $0.relativePath,
                        destinationRelativePath: $0.relativePath, category: $0.category.rawValue,
                        risk: $0.risk.rawValue,
                        metadata: $0.snapshot!.file, status: "planned", error: nil,
                        observedAfterMove: nil, observedDestinationPath: nil)
                })
            guard destinationConnected() else { throw CleanupFailure(description: "Trash ancestor changed") }
            try CleanupIO.writeManifest(manifest, directory: batch)
            var stopForManifestFailure = false
            for (index, item) in selected.enumerated() {
                if cancellation.isCancelled || stopForManifestFailure {
                    skipped += 1
                    manifest.entries[index].status = cancellation.isCancelled ? "cancelled" : "skipped"
                    manifest.entries[index].error = cancellation.isCancelled ? "Cancelled before move" : "Manifest update failed; remaining moves stopped"
                    continue
                }
                do {
                    let components = item.relativePath.split(separator: "/").map(String.init)
                    guard DiskCleanupPolicy.isMoveAllowed(item, allowUserApproved: allowUserApproved),
                           components.allSatisfy(CleanupIO.validComponent) else {
                        throw CleanupFailure(description: "Invalid scanned relative path")
                    }
                    let source = try CleanupDirectoryChain(components: homeComponents + components.dropLast(),
                                                           expected: item.snapshot!.parents)
                    for fd in source.descriptors.dropFirst(homeComponents.count) {
                        try CleanupIO.ownerDirectory(fd)
                    }
                    try CleanupIO.ownerDirectory(source.last, writable: true)
                    var info = stat()
                    let leaf = components.last!
                    guard fstatat(source.last, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                        throw CleanupIO.failure("revalidate \(item.relativePath)")
                    }
                    guard CleanupFileStamp(info) == item.snapshot!.file,
                          eligible(info, parent: source.last, name: leaf, category: item.category, relativePath: item.relativePath, reference: now()) else {
                        throw CleanupFailure(description: "File metadata/age/permissions changed")
                    }
                    var destinationFDs: [Int32] = []
                    var destinationStamps: [CleanupDirectoryStamp] = []
                    defer { for fd in destinationFDs.reversed() { Darwin.close(fd) } }
                    var destinationParent = batch
                    for name in components.dropLast() {
                        let fd = try CleanupIO.openChildDirectory(destinationParent, name: name, create: true)
                        destinationFDs.append(fd)
                        var directoryInfo = stat()
                        guard fstat(fd, &directoryInfo) == 0 else { throw CleanupIO.failure("stat recovery directory") }
                        destinationStamps.append(CleanupDirectoryStamp(name: name, info: directoryInfo))
                        destinationParent = fd
                    }
                    func recoveryConnected() -> Bool {
                        guard destinationConnected() else { return false }
                        var parent = batch, directoryInfo = stat()
                        for (position, stamp) in destinationStamps.enumerated() {
                            guard fstatat(parent, stamp.name, &directoryInfo, AT_SYMLINK_NOFOLLOW) == 0,
                                  stamp.matches(directoryInfo) else { return false }
                            parent = destinationFDs[position]
                        }
                        return true
                    }
                    guard recoveryConnected(), source.connected() else {
                        throw CleanupFailure(description: "Source or recovery ancestor replaced")
                    }
                    // Recheck the leaf immediately before the atomic, non-overwriting rename.
                    guard !cancellation.isCancelled else { throw CleanupFailure(description: "Cancelled before rename") }
                    guard fstatat(source.last, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0,
                          CleanupFileStamp(info) == item.snapshot!.file,
                          eligible(info, parent: source.last, name: leaf, category: item.category, relativePath: item.relativePath, reference: now()) else {
                        throw CleanupFailure(description: "Leaf changed immediately before rename")
                    }
                    guard renameatx_np(source.last, leaf, destinationParent, leaf, UInt32(RENAME_EXCL)) == 0 else {
                        throw CleanupIO.failure("move \(item.relativePath)")
                    }
                    // POSIX provides no atomic metadata-compare-and-rename. Detect a raced leaf after rename,
                    // and restore only with RENAME_EXCL (never overwrite a newly created source file).
                    var afterMove = stat()
                    let inspected = fstatat(destinationParent, leaf, &afterMove, AT_SYMLINK_NOFOLLOW) == 0
                    let expected = item.snapshot!.file
                    let observed = inspected ? CleanupFileStamp(afterMove) : nil
                    let verified = (observed.map {
                        $0.device == expected.device && $0.inode == expected.inode && $0.size == expected.size
                            && $0.mode == expected.mode && $0.owner == expected.owner && $0.links == expected.links
                            && $0.flags == expected.flags && $0.modifiedSeconds == expected.modifiedSeconds
                            && $0.modifiedNanoseconds == expected.modifiedNanoseconds
                    } ?? false) && source.connected() && recoveryConnected()
                    if !verified {
                        manifest.entries[index].observedAfterMove = observed
                        manifest.entries[index].observedDestinationPath = CleanupIO.descriptorPath(destinationParent)
                            .map { $0 + "/" + leaf }
                        var beforeRestore = stat()
                        let canRestore = inspected && source.connected() && recoveryConnected()
                            && fstatat(destinationParent, leaf, &beforeRestore, AT_SYMLINK_NOFOLLOW) == 0
                            && CleanupFileStamp(beforeRestore) == observed!
                        let restored = canRestore
                            && renameatx_np(destinationParent, leaf, source.last, leaf, UInt32(RENAME_EXCL)) == 0
                        manifest.entries[index].status = restored ? "restored_after_mismatch" : "retained_unverified"
                        let message = restored ? "Post-rename file/ancestor mismatch; returned without overwriting source"
                            : "Post-rename file/ancestor mismatch; safe return failed. File may be relocated; use observedDestinationPath in manifest (location unknown if absent)"
                        manifest.entries[index].error = message
                        skipped += 1; report("\(item.relativePath): \(message)")
                    } else {
                        moved += 1; bytes = CleanupIO.addBytes(bytes, item.bytes)
                        allowed.removeValue(forKey: item.id)
                        manifest.entries[index].status = "moved"
                    }
                } catch {
                    skipped += 1; report("\(item.relativePath): \(error)")
                    manifest.entries[index].status = cancellation.isCancelled ? "cancelled" : "skipped"
                    manifest.entries[index].error = String(describing: error)
                }
                do { try CleanupIO.writeManifest(manifest, directory: batch) }
                catch { report("Recovery manifest update failed: \(error)"); stopForManifestFailure = true }
            }
            manifest.state = stopForManifestFailure ? "manifest_update_failed"
                : (cancellation.isCancelled ? "cancelled" : (skipped == 0 ? "completed" : "partial"))
            do { try CleanupIO.writeManifest(manifest, directory: batch) }
            catch { report("Final recovery manifest update failed; use planned source paths: \(error)") }
        } catch {
            skipped += selected.count - moved
            report("Trash batch refused; no further files moved: \(error)")
        }
        return result()
    }
}
