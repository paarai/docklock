import Foundation
import Darwin

private struct FixtureFailure: Error, CustomStringConvertible { let description: String }

@main
struct DiskCleanupTests {
    static let fm = FileManager.default
    static let reference = Date(timeIntervalSince1970: 2_000_000_000)
    static let day: TimeInterval = 86_400
    static var root: URL!
    static var failures = 0
    static var passed = 0

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw FixtureFailure(description: message) }
    }

    static func run(_ name: String, _ body: () throws -> Void) {
        do { try body(); passed += 1; print("PASS: \(name)") }
        catch { failures += 1; print("FAIL: \(name): \(error)") }
    }

    static func fixture(_ name: String) throws -> URL {
        let home = root.appendingPathComponent("fixtures/" + name)
        for path in ["Library/Caches", "Library/Logs", ".Trash"] {
            try fm.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        return home
    }

    static func setTimes(_ url: URL, modified: TimeInterval? = nil, accessed: TimeInterval? = nil) throws {
        let old = reference.timeIntervalSince1970 - 31 * day
        var times = [timespec(tv_sec: Int(modified ?? old), tv_nsec: 0),
                     timespec(tv_sec: Int(accessed ?? old), tv_nsec: 0)]
        // utimensat expects access time first, modification time second.
        times.swapAt(0, 1)
        try require(utimensat(AT_FDCWD, url.path, &times, AT_SYMLINK_NOFOLLOW) == 0,
                    "fixture timestamps: \(String(cString: strerror(errno)))")
    }

    @discardableResult
    static func file(_ home: URL, _ path: String, text: String = "fixture-only data",
                     modified: TimeInterval? = nil, accessed: TimeInterval? = nil) throws -> URL {
        let url = home.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try setTimes(url, modified: modified, accessed: accessed)
        return url
    }

    static func engine(_ home: URL) -> DiskCleanup { DiskCleanup(home: home, now: { reference }) }
    static func scan(_ cleanup: DiskCleanup) -> DiskCleanupScan { cleanup.scan(cancellation: DiskCleanupCancellation()) }

    static func json(_ url: URL) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw FixtureFailure(description: "Invalid manifest JSON")
        }
        return object
    }

    static func main() throws {
        setbuf(stdout, nil)
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--fixture-root" else {
            throw FixtureFailure(description: "Tests require an explicit mktemp fixture root")
        }
        let requested = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        guard let resolved = realpath(requested.path, nil) else {
            throw FixtureFailure(description: "Cannot resolve fixture root")
        }
        let physicalPath = String(cString: resolved)
        free(resolved)
        guard requested.path == physicalPath,
              requested.lastPathComponent.hasPrefix("docklock-disk-tests."),
              fm.fileExists(atPath: requested.appendingPathComponent("fixture-only.marker").path),
              requested.path != fm.homeDirectoryForCurrentUser.path else {
            throw FixtureFailure(description: "Refuse non-canonical/unmarked fixture root")
        }
        root = requested
        print("Fixture-only evidence: \(requested.path)")
        print("Current UID: \(getuid()); no real cache/Trash access; fixtures are retained")

        run("age: both mtime and atime >=30 days, inclusive boundary, zero-byte exclusion") {
            let home = try fixture("age")
            try file(home, "Library/Caches/old")
            try file(home, "Library/Caches/boundary", modified: reference.timeIntervalSince1970 - 30 * day,
                     accessed: reference.timeIntervalSince1970 - 30 * day)
            try file(home, "Library/Caches/recent-mtime", modified: reference.timeIntervalSince1970 - day)
            try file(home, "Library/Caches/recent-atime", accessed: reference.timeIntervalSince1970 - day)
            try file(home, "Library/Caches/future", modified: reference.timeIntervalSince1970 + day)
            try file(home, "Library/Caches/empty", text: "")
            let result = scan(engine(home))
            try require(result.items.map { $0.url.lastPathComponent } == ["boundary", "old"], "Age candidates differ")
            try require(result.totalBytes == 2 * Int64("fixture-only data".utf8.count), "Byte sum")
            try require(result.skippedCount >= 4 && !result.truncated && !result.cancelled, "Scan accounting")
        }

        run("logs: only .log, .log.<ASCII digits>, .log.gz; scope excludes user documents and apps") {
            let home = try fixture("scope")
            let accepted = ["a.log", "b.log.1", "c.log.004", "d.log.gz"]
            for name in accepted + ["e.txt", "f.log.zip", "g.log.abc", "h.log.1.gz", "i.LOG", "j.log."] {
                try file(home, "Library/Logs/" + name)
            }
            for path in ["Documents/document.log", "Downloads/download.log", "Library/Application Support/state.log",
                         "Applications/Test.app/data", "Library/Caches/Test.app/inside", "Library/Logs/A.bundle/inside.log"] {
                try file(home, path)
            }
            let result = scan(engine(home))
            try require(result.items.map { $0.url.lastPathComponent } == accepted, "Conservative log/package scope")
            try require(result.items.allSatisfy { $0.category == .logs }, "Wrong category")
        }

        run("symlink file/directory/root and home-ancestor escapes are refused") {
            let home = try fixture("symlinks")
            let outside = try file(home, "outside/secret.log")
            try fm.createSymbolicLink(atPath: home.appendingPathComponent("Library/Caches/leaf").path,
                                      withDestinationPath: outside.path)
            try fm.createSymbolicLink(atPath: home.appendingPathComponent("Library/Caches/escape").path,
                                      withDestinationPath: outside.deletingLastPathComponent().path)
            try fm.moveItem(at: home.appendingPathComponent("Library/Logs"), to: home.appendingPathComponent("logs-original"))
            try fm.createSymbolicLink(atPath: home.appendingPathComponent("Library/Logs").path,
                                      withDestinationPath: outside.deletingLastPathComponent().path)
            let result = scan(engine(home))
            try require(result.items.isEmpty && result.skippedCount >= 3 && !result.errors.isEmpty, "Symlink roots should be reported")
            let alias = root.appendingPathComponent("home-alias")
            try fm.createSymbolicLink(atPath: alias.path, withDestinationPath: home.path)
            let aliasScan = scan(engine(alias))
            try require(aliasScan.items.isEmpty && !aliasScan.errors.isEmpty, "Symlink home ancestor followed")
            try require(fm.fileExists(atPath: outside.path), "Outside file must remain")
        }

        run("hardlinks, FIFO, directories and scan roots never become candidates") {
            let home = try fixture("types")
            let original = try file(home, "Library/Caches/hardlink-one")
            try require(link(original.path, home.appendingPathComponent("Library/Caches/hardlink-two").path) == 0, "Fixture link")
            try require(mkfifo(home.appendingPathComponent("Library/Caches/fifo").path, 0o600) == 0, "Fixture FIFO")
            try fm.createDirectory(at: home.appendingPathComponent("Library/Caches/empty-directory"), withIntermediateDirectories: false)
            let result = scan(engine(home))
            try require(result.items.isEmpty, "Nonregular/hardlinked candidate")
            // An explicit root home must fail before trying /Library.
            let rootScan = scan(engine(URL(fileURLWithPath: "/")))
            try require(rootScan.items.isEmpty && !rootScan.errors.isEmpty, "Root home must be refused")
        }

        run("locked and non-current-UID files excluded (ownership branch only if permitted)") {
            let home = try fixture("flags-owner")
            let locked = try file(home, "Library/Caches/locked")
            try require(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0, "Set fixture lock")
            defer { _ = chflags(locked.path, 0) }
            let foreign = try file(home, "Library/Caches/foreign")
            let ownerChanged = chown(foreign.path, getuid() == 0 ? 501 : 0, UInt32.max) == 0
            defer { if ownerChanged { _ = chown(foreign.path, getuid(), UInt32.max) } }
            let result = scan(engine(home))
            try require(!result.items.contains { $0.url == locked }, "Locked candidate")
            if ownerChanged { try require(!result.items.contains { $0.url == foreign }, "Foreign UID candidate") }
            else { print("SKIP detail: cannot chown fixture to foreign UID without privilege; no sudo requested") }
        }

        run("actual fixture move preserves home-relative tree and planned/result JSON recovery manifest") {
            let home = try fixture("move")
            let source = try file(home, "Library/Caches/vendor/deep/cache", text: "restore me")
            try file(home, "Library/Logs/vendor/a.log", text: "old log")
            let cleanup = engine(home), preview = scan(cleanup)
            try require(preview.items.count == 2, "Preview only")
            try require(fm.fileExists(atPath: source.path), "Scan changed source")
            let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(result.movedCount == 2 && result.movedBytes == preview.totalBytes && result.skippedCount == 0,
                        "Move failed: \(result.errors)")
            try require(result.errors.isEmpty && !result.cancelled, "Unexpected move error")
            guard let batch = result.batchURL else { throw FixtureFailure(description: "Missing batch") }
            try require(batch.deletingLastPathComponent().path == home.appendingPathComponent(".Trash").path, "Wrong Trash")
            try require(!fm.fileExists(atPath: source.path), "Source not moved")
            try require(fm.fileExists(atPath: source.deletingLastPathComponent().path), "Parent deleted")
            let destination = batch.appendingPathComponent("Library/Caches/vendor/deep/cache")
            let contents = try String(contentsOf: destination, encoding: .utf8)
            try require(contents == "restore me", "Moved payload differs")
            let manifest = try json(batch.appendingPathComponent("manifest.json"))
            try require(manifest["version"] as? Int == 1 && manifest["state"] as? String == "completed", "Manifest header")
            guard let entries = manifest["entries"] as? [[String: Any]] else { throw FixtureFailure(description: "Missing entries") }
            try require(entries.count == 2 && entries.allSatisfy { $0["status"] as? String == "moved" }, "Manifest result")
            try require(entries.allSatisfy { ($0["sourcePath"] as? String)?.hasPrefix(home.path + "/Library/") == true
                && $0["relativePath"] as? String == $0["destinationRelativePath"] as? String }, "Recovery source paths")
            try require((manifest["recoveryInstructions"] as? String)?.contains("Empty Trash manually") == true, "No false space-release promise")
            let replay = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(replay.movedCount == 0 && replay.skippedCount == 2 && replay.batchURL == nil, "Replay allowed")
        }

        run("modified and inode-rebuilt files rejected even if same size and old timestamps") {
            let home = try fixture("changed")
            let modified = try file(home, "Library/Caches/modified", text: "original")
            let rebuilt = try file(home, "Library/Caches/rebuilt", text: "original")
            let cleanup = engine(home), preview = scan(cleanup)
            try Data("modified".utf8).write(to: modified)
            try fm.moveItem(at: rebuilt, to: home.appendingPathComponent("rebuilt-original"))
            try file(home, "Library/Caches/rebuilt", text: "original")
            let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(result.movedCount == 0 && result.skippedCount == 2 && result.errors.count == 2, "Changed snapshots moved")
            try require(fm.fileExists(atPath: modified.path) && fm.fileExists(atPath: rebuilt.path), "Changed originals lost")
        }

        run("scan-to-move ancestor symlink and same-owner directory replacements rejected") {
            for symlinkReplacement in [true, false] {
                let home = try fixture(symlinkReplacement ? "ancestor-symlink" : "ancestor-directory")
                let original = try file(home, "Library/Caches/vendor/old", text: "original")
                let outside = try file(home, "outside/old", text: "outside!")
                let cleanup = engine(home), preview = scan(cleanup)
                let vendor = original.deletingLastPathComponent()
                try fm.moveItem(at: vendor, to: home.appendingPathComponent("vendor-original"))
                if symlinkReplacement {
                    try fm.createSymbolicLink(atPath: vendor.path, withDestinationPath: outside.deletingLastPathComponent().path)
                } else { try file(home, "Library/Caches/vendor/old", text: "unrelated") }
                let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
                try require(result.movedCount == 0 && result.skippedCount == 1 && !result.errors.isEmpty, "Ancestor replacement accepted")
                let text = try String(contentsOf: outside, encoding: .utf8)
                try require(text == "outside!" && fm.fileExists(atPath: home.appendingPathComponent("vendor-original/old").path), "Unrelated/original file lost")
            }
        }

        run("duplicate, forged, unscanned and previous-scan candidates rejected") {
            let home = try fixture("authorization")
            try file(home, "Library/Caches/old")
            let cleanup = engine(home)
            let previousScan = scan(cleanup)
            guard let previous = previousScan.items.first else {
                throw FixtureFailure(description: "Missing previous preview: \(previousScan.errors)")
            }
            let currentScan = scan(cleanup)
            guard let item = currentScan.items.first else {
                throw FixtureFailure(description: "Missing current preview: \(currentScan.errors)")
            }
            let forged = DiskCleanupItem(id: item.id, url: item.url, category: item.category, bytes: item.bytes,
                                         modifiedAt: item.modifiedAt, relativePath: item.relativePath)
            let refused = cleanup.moveToTrash([forged, previous], cancellation: DiskCleanupCancellation())
            try require(refused.movedCount == 0 && refused.skippedCount == 2 && refused.batchURL == nil, "Forged/expired authorization")
            let result = cleanup.moveToTrash([item, item], cancellation: DiskCleanupCancellation())
            try require(result.movedCount == 1 && result.skippedCount == 1 && !result.errors.isEmpty, "Duplicate moved twice")
        }

        run("post-rename ancestor race retains file with observed recovery path, never reports verified move") {
            let home = try fixture("postrename-chain")
            let source = try file(home, "Library/Caches/vendor/old", text: "recover raced fixture")
            let relocated = home.appendingPathComponent("relocated-destination")
            var calls = 0, relocatedDirectory = false, batch: URL?
            let cleanup = DiskCleanup(home: home, now: {
                calls += 1
                if calls == 4 {
                    batch = (try? fm.contentsOfDirectory(at: home.appendingPathComponent(".Trash"),
                                                        includingPropertiesForKeys: nil))?.first
                    if let batch {
                        let destination = batch.appendingPathComponent("Library/Caches/vendor")
                        relocatedDirectory = rename(destination.path, relocated.path) == 0
                    }
                }
                return reference
            })
            let preview = scan(cleanup)
            let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(relocatedDirectory, "Fixture did not trigger final-check-to-rename race")
            try require(result.movedCount == 0 && result.skippedCount == 1
                && result.errors.contains { $0.contains("File may be relocated") }, "Race reported as verified move")
            let retained = relocated.appendingPathComponent("old")
            let payload = try String(contentsOf: retained, encoding: .utf8)
            try require(payload == "recover raced fixture" && !fm.fileExists(atPath: source.path), "Raced file lost")
            guard let batch else { throw FixtureFailure(description: "Race batch missing") }
            let manifest = try json(batch.appendingPathComponent("manifest.json"))
            let entries = manifest["entries"] as! [[String: Any]]
            try require(entries.count == 1 && entries[0]["status"] as? String == "retained_unverified", "Race manifest status")
            try require(entries[0]["sourcePath"] as? String == source.path, "Planned original recovery source lost")
            try require(entries[0]["observedDestinationPath"] as? String == retained.path, "Observed descriptor recovery path missing")
            try require(entries[0]["observedAfterMove"] as? [String: Any] != nil, "Observed retained metadata missing")
        }

        run("cancellation is thread-safe and pre-cancelled scan/move do no work") {
            let home = try fixture("cancel")
            let source = try file(home, "Library/Caches/old")
            let cleanup = engine(home), preview = scan(cleanup)
            let cancellation = DiskCleanupCancellation()
            DispatchQueue.concurrentPerform(iterations: 100) { _ in cancellation.cancel(); _ = cancellation.isCancelled }
            try require(cancellation.isCancelled, "Cancel flag lost")
            let result = cleanup.moveToTrash(preview.items, cancellation: cancellation)
            try require(result.cancelled && result.movedCount == 0 && result.batchURL == nil, "Cancelled move worked")
            let empty = cleanup.scan(cancellation: cancellation)
            try require(empty.cancelled && empty.items.isEmpty, "Cancelled scan worked")
            try require(fm.fileExists(atPath: source.path), "Cancelled file lost")
            // Cancellation from the supplied clock occurs before traversal, still without touching source files.
            let fromClock = DiskCleanupCancellation()
            let clockEngine = DiskCleanup(home: home, now: { fromClock.cancel(); return reference })
            try require(clockEngine.scan(cancellation: fromClock).cancelled, "Clock cancellation ignored")
        }

        run("planned manifest exists before rename; mid-move cancellation stops remaining candidates") {
            let home = try fixture("planned-cancel")
            for name in ["a", "b", "c"] { try file(home, "Library/Caches/" + name) }
            let cancellation = DiskCleanupCancellation()
            var calls = 0, sawPlanned = false
            let cleanup = DiskCleanup(home: home, now: {
                calls += 1
                if calls == 3 {
                    if let batches = try? fm.contentsOfDirectory(at: home.appendingPathComponent(".Trash"),
                                                               includingPropertiesForKeys: nil),
                       let batch = batches.first,
                       let manifest = try? json(batch.appendingPathComponent("manifest.json")),
                       let entries = manifest["entries"] as? [[String: Any]] {
                        sawPlanned = manifest["state"] as? String == "planned" && entries.count == 3
                            && entries.allSatisfy { $0["status"] as? String == "planned" }
                            && fm.fileExists(atPath: home.appendingPathComponent("Library/Caches/a").path)
                    }
                }
                if calls == 5 { cancellation.cancel() }
                return reference
            })
            let preview = scan(cleanup)
            let result = cleanup.moveToTrash(preview.items, cancellation: cancellation)
            try require(sawPlanned, "No recovery plan before first rename")
            try require(result.cancelled && result.movedCount == 1 && result.skippedCount == 2, "Mid-loop cancellation accounting")
            try require(fm.fileExists(atPath: home.appendingPathComponent("Library/Caches/b").path)
                && fm.fileExists(atPath: home.appendingPathComponent("Library/Caches/c").path), "Cancellation moved remaining files")
            guard let batch = result.batchURL else { throw FixtureFailure(description: "Cancelled batch missing") }
            let manifest = try json(batch.appendingPathComponent("manifest.json"))
            try require(manifest["state"] as? String == "cancelled", "Cancelled manifest state")
        }

        run("manifest update failure stops subsequent moves and retains planned recovery sources") {
            let home = try fixture("manifest-failure")
            for name in ["a", "b", "c"] { try file(home, "Library/Caches/" + name) }
            var calls = 0, batch: URL?
            let cleanup = DiskCleanup(home: home, now: {
                calls += 1
                if calls == 5 {
                    batch = (try? fm.contentsOfDirectory(at: home.appendingPathComponent(".Trash"),
                                                        includingPropertiesForKeys: nil))?.first
                    if let batch { _ = chmod(batch.path, 0o500) }
                }
                return reference
            })
            defer { if let batch { _ = chmod(batch.path, 0o700) } }
            let preview = scan(cleanup)
            let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            if getuid() != 0 {
                try require(result.errors.contains { $0.contains("manifest update failed") }, "Manifest write failure not reported")
                try require(fm.fileExists(atPath: home.appendingPathComponent("Library/Caches/c").path), "Moves continued without updated manifest")
                guard let batch else { throw FixtureFailure(description: "No failed manifest batch") }
                let manifest = try json(batch.appendingPathComponent("manifest.json"))
                try require(manifest["state"] as? String != "completed", "Failed manifest claims completion")
                try require((manifest["entries"] as? [[String: Any]])?.count == 3, "Planned recovery sources missing")
            } else { print("SKIP detail: UID 0 bypasses fixture manifest DAC failure") }
        }

        run("partial move reports changed/permission failure, keeps successful manifest and parents") {
            let home = try fixture("partial")
            let good = try file(home, "Library/Caches/a-good")
            let blocked = try file(home, "Library/Caches/blocked/old")
            let cleanup = engine(home), preview = scan(cleanup)
            let parent = blocked.deletingLastPathComponent()
            try require(chmod(parent.path, 0o500) == 0, "Fixture permissions")
            defer { _ = chmod(parent.path, 0o700) }
            if getuid() == 0 { try require(chflags(blocked.path, UInt32(UF_IMMUTABLE)) == 0, "Root fixture lock") }
            defer { if getuid() == 0 { _ = chflags(blocked.path, 0) } }
            let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(result.movedCount == 1 && result.skippedCount == 1 && !result.errors.isEmpty, "Partial failure accounting: \(result.errors)")
            try require(!fm.fileExists(atPath: good.path) && fm.fileExists(atPath: blocked.path), "Partial move changed wrong file")
            guard let batch = result.batchURL else { throw FixtureFailure(description: "Partial batch missing") }
            let manifest = try json(batch.appendingPathComponent("manifest.json"))
            try require(manifest["state"] as? String == "partial", "Partial state missing")
            let entries = manifest["entries"] as! [[String: Any]]
            try require(Set(entries.compactMap { $0["status"] as? String }) == ["moved", "skipped"], "Partial statuses")
        }

        run("unsafe .Trash symlink/non-directory and inaccessible scan roots explicitly reported") {
            for symlinkTrash in [true, false] {
                let home = try fixture(symlinkTrash ? "trash-symlink" : "trash-file")
                let source = try file(home, "Library/Caches/old")
                let cleanup = engine(home), preview = scan(cleanup)
                try fm.moveItem(at: home.appendingPathComponent(".Trash"), to: home.appendingPathComponent("trash-original"))
                if symlinkTrash {
                    try fm.createSymbolicLink(atPath: home.appendingPathComponent(".Trash").path,
                                              withDestinationPath: home.appendingPathComponent("trash-original").path)
                } else { try file(home, ".Trash") }
                let result = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
                try require(result.movedCount == 0 && result.skippedCount == 1 && !result.errors.isEmpty && result.batchURL == nil, "Unsafe Trash accepted")
                try require(fm.fileExists(atPath: source.path), "Unsafe Trash source moved")
            }
            let home = try fixture("scan-permission")
            try file(home, "Library/Caches/blocked/old")
            let blocked = home.appendingPathComponent("Library/Caches/blocked")
            try require(chmod(blocked.path, 0) == 0, "Block fixture directory")
            defer { _ = chmod(blocked.path, 0o700) }
            let result = scan(engine(home))
            if getuid() != 0 { try require(result.items.isEmpty && result.skippedCount > 0 && !result.errors.isEmpty && result.permissionDeniedCount == 1, "Permission silently ignored or miscounted") }
            else { print("SKIP detail: UID 0 bypasses DAC permissions; immutable partial-failure test above covers refusal") }
        }

        run("non-UTF8 entries count as skipped items when filesystem permits; valid entries still scan") {
            let home = try fixture("non-utf8")
            try file(home, "Library/Caches/valid")
            let parent = open(home.appendingPathComponent("Library/Caches").path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            try require(parent >= 0, "Open fixture non-UTF8 parent")
            defer { close(parent) }
            let name: [CChar] = [CChar(bitPattern: 0xff), 0]
            let leaf = name.withUnsafeBufferPointer {
                openat(parent, $0.baseAddress!, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            }
            if leaf < 0 && (errno == EILSEQ || errno == EINVAL) {
                print("SKIP detail: filesystem rejects non-UTF8 filename: \(String(cString: strerror(errno))) (errno \(errno)); counting order verified in engine source")
                let result = scan(engine(home))
                try require(result.items.map { $0.url.lastPathComponent } == ["valid"], "Valid entry must still scan")
                return
            }
            try require(leaf >= 0, "Create fixture non-UTF8 leaf: \(String(cString: strerror(errno))) (errno \(errno))")
            defer { close(leaf) }
            var byte: UInt8 = 120
            try require(write(leaf, &byte, 1) == 1, "Write fixture non-UTF8 leaf")
            let old = Int(reference.timeIntervalSince1970 - 31 * day)
            var times = [timespec(tv_sec: old, tv_nsec: 0), timespec(tv_sec: old, tv_nsec: 0)]
            try require(futimens(leaf, &times) == 0, "Age fixture non-UTF8 leaf")
            let result = scan(engine(home))
            try require(result.items.map { $0.url.lastPathComponent } == ["valid"], "Valid entry lost after non-UTF8 entry")
            try require(result.skippedCount == 1 && result.errors.contains { $0.contains("Non-UTF8") }
                && !result.truncated, "Invalid entry not counted/reported")
        }

        run("candidate limit truncates at 10000 and enumeration limit at 50000") {
            let candidateHome = try fixture("candidate-limit")
            for index in 0..<10_001 { try file(candidateHome, "Library/Caches/f\(index)", text: "x") }
            let candidates = scan(engine(candidateHome))
            try require(candidates.items.count == 10_000 && candidates.truncated && !candidates.cancelled, "Candidate cap")
            let enumerationHome = try fixture("enumeration-limit")
            for index in 0..<50_001 { try file(enumerationHome, "Library/Caches/f\(index)", text: "") }
            let enumerated = scan(engine(enumerationHome))
            try require(enumerated.items.isEmpty && enumerated.truncated && enumerated.skippedCount == 50_000, "Enumeration cap: \(enumerated.skippedCount)")
        }

        run("four risk tiers and exact protected/sensitive path exclusion") {
            try require(DiskCleanupRisk.allCases.map { $0.rawValue } == [1, 2, 3, 4], "Risk raw values")
            try require(DiskCleanupRisk.allCases.map { $0.localizationKey } == ["cleanup.risk.1", "cleanup.risk.2", "cleanup.risk.3", "cleanup.risk.4"], "Risk localization")
            for scope in DiskCleanupScope.allCases {
                try require(scope.maximumRisk.rawValue == scope.rawValue, "Scope risk")
                try require(DiskCleanupPolicy.roots(for: scope).allSatisfy { $0.risk.rawValue <= scope.rawValue }, "Scope overflow")
            }
            try require(DiskCleanupPolicy.roots(for: .routine).map { $0.relativePath } == ["Library/Logs"], "Routine roots")
            try require(!DiskCleanupPolicy.roots(for: .lowRisk).contains { $0.category == .downloads }, "Default Downloads")
            let denied: [(DiskCleanupCategory, String)] = [
                (.development, "Library/Developer/Xcode/Archives/a.zip"),
                (.development, "Library/Developer/Xcode/DeviceSupport/a"),
                (.development, "Library/Developer/CoreSimulator/Devices/a"),
                (.tools, ".colima/default/diff"), (.tools, ".m2/repository/a.jar"),
                (.tools, ".gradle/caches/a.jar"), (.tools, ".cache/unknown/a"),
                (.caches, "Library/Containers/a"), (.caches, "Library/Application Support/a"),
                (.caches, "Documents/a"), (.caches, "Pictures/a"), (.caches, ".Trash/a"),
                (.caches, "/Library/Caches/a"), (.caches, "Library/Caches/../a"),
                (.caches, "Library/Caches//a"), (.caches, "Library/Caches/Docker/data"),
                (.caches, "Library/Caches/state.sqlite-wal"), (.caches, "Library/Caches/id_rsa"),
                (.downloads, "Downloads/nested/a.zip"), (.downloads, "Downloads/report.pdf")]
            for (category, path) in denied {
                try require(DiskCleanupPolicy.risk(category: category, relativePath: path) == .excluded, "Protected path: \(path)")
            }
            for ext in ["pem", "KEY", "p8", "p12", "pfx", "db", "sqlite", "sqlite3", "keychain-db"] {
                try require(!DiskCleanupPolicy.acceptsFile(category: .caches, relativePath: "Library/Caches/secret." + ext), "Sensitive extension")
            }
            let unknown = DiskCleanupItem(id: "unknown", url: URL(fileURLWithPath: "/unknown"), category: .caches,
                                          bytes: 1, modifiedAt: reference, relativePath: "Documents/a")
            try require(unknown.risk == .excluded && !DiskCleanupPolicy.isMoveAllowed(unknown, allowUserApproved: true), "Tier4 bypass")
        }

        run("routine only logs, default excludes Downloads, scope changes invalidate authorization") {
            let home = try fixture("tier-scopes")
            try file(home, "Library/Logs/old.log")
            try file(home, "Library/Caches/cache")
            try file(home, "Downloads/old.zip")
            let cleanup = engine(home), normal = scan(cleanup)
            try require(normal.items.count == 2 && !normal.items.contains { $0.category == .downloads }, "Default scope")
            let routine = cleanup.scan(cancellation: DiskCleanupCancellation(), scope: .routine)
            try require(routine.items.count == 1 && routine.items[0].risk == .routine, "Routine caches")
            let stale = cleanup.moveToTrash(normal.items, cancellation: DiskCleanupCancellation())
            try require(stale.movedCount == 0 && stale.skippedCount == 2 && stale.batchURL == nil, "Stale scope authorization")
            let broad = cleanup.scan(cancellation: DiskCleanupCancellation(), scope: .userApproved)
            try require(broad.items.count == 3 && Set(broad.items.map { $0.risk.rawValue }) == [1, 2, 3], "Broad tiers")
        }

        run("tier3 top-level old installers/archives require consent and preserve risk manifest") {
            let home = try fixture("tier-downloads")
            let accepted = ["a.dmg", "b.pkg", "c.zip", "d.tar", "e.gz", "f.tgz", "g.7z", "h.ZIP"]
            for name in accepted { try file(home, "Downloads/" + name) }
            for path in ["Downloads/folder/nested.zip", "Downloads/document.pdf", "Downloads/photo.jpg",
                         "Downloads/key.pem", "Downloads/installer.app/data.zip"] { try file(home, path) }
            try file(home, "Downloads/recent.zip", modified: reference.timeIntervalSince1970 - day)
            let cleanup = engine(home)
            let preview = cleanup.scan(cancellation: DiskCleanupCancellation(), scope: .userApproved)
            try require(preview.items.map { $0.url.lastPathComponent } == accepted, "Download filtering")
            try require(preview.items.allSatisfy { $0.risk == .userApproved }, "Download risk")
            let denied = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(denied.movedCount == 0 && denied.skippedCount == accepted.count && denied.batchURL == nil, "No approval")
            let moved = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation(), allowUserApproved: true)
            try require(moved.movedCount == accepted.count && moved.errors.isEmpty, "Approved move: \(moved.errors)")
            guard let batch = moved.batchURL else { throw FixtureFailure(description: "Download batch missing") }
            let manifest = try json(batch.appendingPathComponent("manifest.json"))
            try require((manifest["entries"] as! [[String: Any]]).allSatisfy { $0["risk"] as? Int == 3 }, "Tier3 manifest risk")
            try require(fm.fileExists(atPath: batch.appendingPathComponent("Downloads/a.dmg").path), "Download hierarchy")
            try require(fm.fileExists(atPath: home.appendingPathComponent("Downloads/folder/nested.zip").path), "Nested Downloads touched")
        }

        run("all development/tool roots actually move with complete home-relative hierarchy") {
            let home = try fixture("tier-tools")
            let roots = DiskCleanupPolicy.roots(for: .lowRisk).filter { $0.category == .development || $0.category == .tools }
            for root in roots { try file(home, root.relativePath + "/vendor/deep/payload") }
            for path in ["Library/Developer/Xcode/Archives/archive.zip", "Library/Developer/Xcode/DeviceSupport/data",
                         "Library/Developer/CoreSimulator/Devices/data", ".colima/data", ".m2/repository/offline.jar",
                         ".gradle/caches/offline.jar", "Library/Caches/secret.pem", ".cache/uv/state.db"] { try file(home, path) }
            let cleanup = engine(home), preview = scan(cleanup)
            try require(preview.items.count == roots.count && preview.items.allSatisfy { $0.risk == .lowRisk }, "Tool scan")
            let moved = cleanup.moveToTrash(preview.items, cancellation: DiskCleanupCancellation())
            try require(moved.movedCount == roots.count && moved.errors.isEmpty, "Tool move: \(moved.errors)")
            guard let batch = moved.batchURL else { throw FixtureFailure(description: "Tool batch missing") }
            for root in roots {
                try require(fm.fileExists(atPath: batch.appendingPathComponent(root.relativePath + "/vendor/deep/payload").path), "Tool hierarchy")
                try require(fm.fileExists(atPath: home.appendingPathComponent(root.relativePath + "/vendor/deep").path), "Tool parent deleted")
            }
            let manifest = try json(batch.appendingPathComponent("manifest.json"))
            try require((manifest["entries"] as! [[String: Any]]).allSatisfy { $0["risk"] as? Int == 2 }, "Tool manifest risk")
            try require(fm.fileExists(atPath: home.appendingPathComponent(".cache/uv/state.db").path), "Sensitive database moved")
        }

        run("missing optional roots silent; intermediate tool ancestors ownership/readability validated") {
            let home = try fixture("tier-missing")
            try fm.moveItem(at: home.appendingPathComponent("Library/Caches"), to: home.appendingPathComponent("old-caches"))
            try fm.moveItem(at: home.appendingPathComponent("Library/Logs"), to: home.appendingPathComponent("old-logs"))
            let missing = engine(home).scan(cancellation: DiskCleanupCancellation(), scope: .userApproved)
            try require(missing.items.isEmpty && missing.errors.isEmpty && missing.skippedCount == 0 && missing.permissionDeniedCount == 0, "Missing roots errors")
            try file(home, ".cache/uv/deep/old")
            let ancestor = home.appendingPathComponent(".cache")
            try require(chmod(ancestor.path, 0) == 0, "Block tool ancestor")
            defer { _ = chmod(ancestor.path, 0o700) }
            let denied = scan(engine(home))
            if getuid() != 0 { try require(denied.items.isEmpty && !denied.errors.isEmpty && denied.permissionDeniedCount > 0, "Intermediate ancestor unchecked") }
            else { print("SKIP detail: UID 0 bypasses fixture ancestor DAC") }
        }

        run("permission summary count continues beyond bounded diagnostic records") {
            let home = try fixture("permission-summary-limit")
            var blocked: [URL] = []
            defer { for url in blocked { _ = chmod(url.path, 0o700) } }
            for index in 0..<105 {
                try file(home, "Library/Caches/blocked-\(index)/old")
                let url = home.appendingPathComponent("Library/Caches/blocked-\(index)")
                blocked.append(url)
                try require(chmod(url.path, 0) == 0, "Block summary fixture")
            }
            let result = scan(engine(home))
            if getuid() != 0 {
                try require(result.permissionDeniedCount == 105 && result.errors.count == 100,
                            "Permission count must not use the truncated diagnostic array")
            } else { print("SKIP detail: UID 0 bypasses fixture DAC") }
        }

        print("DiskCleanup fixture-only tests: \(passed) PASS, \(failures) FAIL")
        if failures != 0 { exit(1) }
    }
}
