import AppKit
import Darwin

private struct TestFailure: Error { let message: String }
@main
struct HIDLifecycleTests {
    static var total = 0
    static var failures = 0
    static let screen = ScreenInfo(id: 99, name: "fixture", nsFrame: CGRect(x: -1000,y: -500,width: 1000,height: 1000), cgBounds: CGRect(x: -1000,y: -500,width: 1000,height: 1000), isMain: false)
    static func expect(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw TestFailure(message: message) }
    }
    static func run(_ name: String, _ body: () throws -> Void) {
        total += 1
        do { try body(); print("PASS \(name)") }
        catch { failures += 1; print("FAIL \(name): \(error)") }
    }
    static func unpack(_ point: CGPoint) -> (Int16, Int16)? {
        guard let raw = HIDEventPoster.packPoint(point) else { return nil }
        return (Int16(bitPattern: UInt16(truncatingIfNeeded: raw)), Int16(bitPattern: UInt16(truncatingIfNeeded: raw >> 16)))
    }
    static func main() {
        for (name, point, x, y) in [("positive", CGPoint(x: 123,y: 456), Int16(123), Int16(456)),
                                   ("negative-x", CGPoint(x: -960,y: 100), -960, 100),
                                   ("negative-y", CGPoint(x: 100,y: -500), 100, -500),
                                   ("both-negative", CGPoint(x: -960,y: -500), -960, -500),
                                   ("signed-limits", CGPoint(x: -32768,y: 32767), -32768, 32767),
                                   ("out-of-range", CGPoint(x: -1e20,y: 1e20), -32768, 32767),
                                   ("fractional", CGPoint(x: -1.9,y: 1.9), -1, 1)] {
            run("pack/\(name)") {
                let result = unpack(point)
                try expect(result?.0 == x && result?.1 == y, "coordinate sign/range changed")
            }
        }
        run("pack/nonfinite-rejected") {
            try expect(unpack(CGPoint(x: CGFloat.nan,y: 0)) == nil && unpack(CGPoint(x: 0,y: CGFloat.infinity)) == nil, "invalid coordinate accepted")
        }
        for (direction, expected) in [(DockOrientation.bottom, CGPoint(x: -500,y: 498)),
                                      (.top, CGPoint(x: -500,y: -499)),
                                      (.left, CGPoint(x: -999,y: 0)),
                                      (.right, CGPoint(x: -2,y: 0))] {
            run("edge/\(direction.rawValue)") {
                try expect(HIDEventPoster.edgePoint(of: screen, orientation: direction) == expected, "wrong edge")
            }
        }
        run("cancelled-injection/no-system-connection") {
            // true 守卫必须发生在 openConnection/warp/post 之前。
            try expect(!HIDEventPoster.moveDockToEdge(of: screen, orientation: .left, screens: [], isCancelled: {true}), "cancelled work ran")
        }
        run("transaction/idle-and-finish") {
            let c = DockMoveCoordinator()
            try expect(!c.isMoving && !c.deferSelectionIfMoving("idle"), "idle selection deferred")
            let a = c.begin()
            try expect(c.current === a && c.isMoving && !a.isCancelled, "begin failed")
            try expect(c.finish(a) == nil && !c.isMoving, "finish did not clear transaction")
        }
        run("transaction/latest-selection-wins") {
            let c = DockMoveCoordinator()
            let a = c.begin()
            try expect(c.deferSelectionIfMoving("B") && c.deferSelectionIfMoving("C") && a.isCancelled, "new selection failed to cancel old work")
            try expect(c.current === a, "resources released before old completion")
            try expect(c.finish(a) == "C" && !c.isMoving, "last selection lost")
            let b = c.begin()
            try expect(c.finish(b) == nil, "pending selection leaked to another transaction")
        }
        run("transaction/stale-completion-cannot-finish-new") {
            let c = DockMoveCoordinator()
            let a = c.begin(); _ = c.finish(a)
            let b = c.begin()
            _ = c.finish(a)
            try expect(c.current === b && c.isMoving, "stale callback ended new transaction")
            _ = c.finish(b)
        }
        run("transaction/cancel-and-cleanup") {
            let c = DockMoveCoordinator()
            let a = c.begin(); c.cancel(); c.cancel()
            try expect(a.isCancelled && c.isMoving, "cancel relinquished ownership too early")
            _ = c.finish(a)
            try expect(!c.isMoving, "cancelled session not cleaned")
        }
        run("transaction/thread-safe-cancellation") {
            let session = DockMoveSession()
            let group = DispatchGroup()
            for _ in 0..<4 {
                group.enter()
                DispatchQueue.global().async {
                    for _ in 0..<1000 { _ = session.isCancelled }
                    group.leave()
                }
            }
            session.cancel(); group.wait()
            try expect(session.isCancelled, "cancellation lost")
        }
        run("cursor/repeated-supplement-is-idempotent") {
            var ns = 0, cg = 0
            let cursor = CursorVisibility(hide: {ns += 1; cg += 1}, show: {ns -= 1; cg -= 1})
            for _ in 0..<5 { cursor.setHidden(true) }
            try expect(ns == 1 && cg == 1, "supplements acquired extra counters")
            cursor.setHidden(false); cursor.setHidden(false)
            try expect(ns == 0 && cg == 0, "cleanup left counters")
        }
        print("RESULT HIDLifecycleTests total=\(total) passed=\(total-failures) failed=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
