import Foundation

@main
struct KeepAwakeTests {
    static func assertions() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        let output = Pipe()
        process.standardOutput = output
        try! process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        return String(decoding: data, as: UTF8.self)
    }

    static func displayCount() -> Int {
        assertions().components(separatedBy: "\n").filter {
            $0.contains("pid \(ProcessInfo.processInfo.processIdentifier)(")
                && $0.contains("DockLock: prevent automatic screen lock")
        }.count
    }

    static func main() {
        let service = KeepAwake()
        precondition(!service.isActive && displayCount() == 0)
        service.stop()
        precondition(service.start() == 0 && service.isActive)
        precondition(displayCount() == 1, "Display assertion must be visible in pmset")
        precondition(service.start() == 0 && displayCount() == 1, "Start must be idempotent")
        precondition(assertions().contains("DockLock: keep session active"))
        RunLoop.main.run(until: Date().addingTimeInterval(16))
        precondition(service.isActive && displayCount() == 1, "Timer must retain a single display assertion")
        precondition(assertions().contains("DockLock: keep session active"))
        service.stop()
        service.stop()
        precondition(!service.isActive && displayCount() == 0, "Stop must release assertion")
        precondition(!assertions().components(separatedBy: "\n").contains {
            $0.contains("pid \(ProcessInfo.processInfo.processIdentifier)(")
                && $0.contains("DockLock: keep session active")
        }, "Stop must release user activity assertion")
        precondition(service.start() == 0 && displayCount() == 1, "Can restart after stop")
        service.shouldDeclareActivity = { false }
        RunLoop.main.run(until: Date().addingTimeInterval(16))
        precondition(!service.isActive && displayCount() == 0, "Inactive session must stop before declaring activity")
        service.stop()
        var temporary: KeepAwake? = KeepAwake()
        precondition(temporary!.start() == 0 && displayCount() == 1)
        temporary = nil
        precondition(displayCount() == 0, "Deinit must release assertion")
        print("PASS: default off, start, idempotency, activity timer, stop, restart, deinit; verified with pmset")
    }
}
