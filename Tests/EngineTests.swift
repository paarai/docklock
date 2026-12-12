import AppKit
import Darwin

final class Count { var value = 0 }
private struct Failure: Error { let message: String }

@main
struct EngineTests {
    static var failures = 0
    static var total = 0
    static let locked = ScreenInfo(id: 1, name: "locked", nsFrame: CGRect(x: -1000, y: 0, width: 1000, height: 1000), cgBounds: CGRect(x: -1000, y: 0, width: 1000, height: 1000), isMain: true)
    static let other = ScreenInfo(id: 2, name: "other", nsFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), cgBounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), isMain: false)

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }
    static func run(_ name: String, _ body: () throws -> Void) {
        total += 1
        do { try body(); print("PASS \(name)") }
        catch { failures += 1; print("FAIL \(name): \(error)") }
    }
    static func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    static func fixture(_ direction: DockOrientation = .bottom) -> (TapEngine, Count) {
        let count = Count()
        let visibility = CursorVisibility(hide: { count.value += 1 }, show: { count.value -= 1 })
        let engine = TapEngine(cursorVisibility: visibility)
        engine.configure(screens: [locked, other], locked: locked, orientation: direction, clampPx: 24)
        return (engine, count)
    }
    static func event(_ engine: TapEngine, _ point: CGPoint, _ dx: Double = 0, _ dy: Double = 0, drag: Bool = false) -> CGEvent {
        let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)!
        ev.setDoubleValueField(.mouseEventDeltaX, value: dx)
        ev.setDoubleValueField(.mouseEventDeltaY, value: dy)
        engine.processMouseEvent(ev, buttonsPressed: drag)
        return ev
    }
    static func main() {
        for direction in [DockOrientation.left, .right, .bottom, .top] {
            run("axis/\(direction.rawValue)") {
                let (e, _) = fixture(direction)
                let start: CGPoint, input: CGPoint, output: CGPoint
                let dx: Double, dy: Double, fixedDX: Double, fixedDY: Double
                switch direction {
                case .left: start = CGPoint(x: 30,y: 500); input = CGPoint(x: 10,y: 500); output = CGPoint(x: 24,y: 500); dx = -20; dy = 0; fixedDX = -6; fixedDY = 0
                case .right: start = CGPoint(x: 970,y: 500); input = CGPoint(x: 990,y: 500); output = CGPoint(x: 976,y: 500); dx = 20; dy = 0; fixedDX = 6; fixedDY = 0
                case .bottom: start = CGPoint(x: 500,y: 970); input = CGPoint(x: 500,y: 990); output = CGPoint(x: 500,y: 976); dx = 0; dy = 20; fixedDX = 0; fixedDY = 6
                case .top: start = CGPoint(x: 500,y: 30); input = CGPoint(x: 500,y: 10); output = CGPoint(x: 500,y: 24); dx = 0; dy = -20; fixedDX = 0; fixedDY = -6
                }
                _ = event(e, start)
                let result = event(e, input, dx, dy)
                try expect(result.location == output, "position \(result.location), expected \(output)")
                try expect(result.getDoubleValueField(.mouseEventDeltaX) == fixedDX && result.getDoubleValueField(.mouseEventDeltaY) == fixedDY, "wrong delta axis/value")
                drain(); e.stop(); drain()
            }
        }
        run("diagonal/non-target-axis-preserved") {
            let (e, _) = fixture(.left)
            _ = event(e, CGPoint(x: 30,y: 500))
            let result = event(e, CGPoint(x: 10,y: 510), -20, 10)
            try expect(result.location == CGPoint(x: 24,y: 510), "diagonal position")
            try expect(result.getDoubleValueField(.mouseEventDeltaY) == 10, "unrelated delta changed")
            drain(); e.stop(); drain()
        }
        run("boundary/line-is-not-zone") {
            let (e, count) = fixture()
            let result = event(e, CGPoint(x: 500,y: 976), 5, 0)
            drain()
            try expect(result.location == CGPoint(x: 500,y: 976) && count.value == 0, "boundary altered/hidden")
        }
        run("boundary/outside-zone-pass-through") {
            let (e, count) = fixture()
            let result = event(e, CGPoint(x: 500,y: 975), 2, 3)
            drain()
            try expect(result.location == CGPoint(x: 500,y: 975) && result.getDoubleValueField(.mouseEventDeltaY) == 3 && count.value == 0, "outside zone changed")
        }
        run("first-event/outward-delta-not-leaked") {
            let (e, _) = fixture()
            let result = event(e, CGPoint(x: 500,y: 990), 0, 20)
            try expect(result.location == CGPoint(x: 500,y: 976) && result.getDoubleValueField(.mouseEventDeltaY) == 0, "first event allows outward motion")
            drain(); e.stop(); drain()
        }
        run("zero-delta/no-division-or-NaN") {
            let (e, _) = fixture(.left)
            let result = event(e, CGPoint(x: 10,y: 500))
            try expect(result.location == CGPoint(x: 24,y: 500), "zero-delta position")
            try expect(result.getDoubleValueField(.mouseEventDeltaX) == 0, "zero delta changed")
            drain(); e.stop(); drain()
        }
        run("inward/no-reverse-or-amplification") {
            let (e, _) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990), 0, 20)
            let result = event(e, CGPoint(x: 500,y: 985), 0, -5)
            try expect(result.getDoubleValueField(.mouseEventDeltaY) == -5, "inward escape was reversed/amplified")
            drain(); e.stop(); drain()
        }
        run("locked-screen/releases-cursor") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990)); drain()
            try expect(count.value == 1, "fixture did not enter hidden state")
            let result = event(e, CGPoint(x: -500,y: 500), 1, 2); drain()
            try expect(count.value == 0 && result.location == CGPoint(x: -500,y: 500), "locked-screen early return leaked cursor")
        }
        run("outside-all-screens/releases-cursor") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990)); drain()
            _ = event(e, CGPoint(x: 2000,y: 500)); drain()
            try expect(count.value == 0, "missing-screen early return leaked cursor")
        }
        run("drag/pass-through-and-release") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990)); drain()
            let result = event(e, CGPoint(x: 500,y: 995), 1, 2, drag: true); drain()
            try expect(result.location == CGPoint(x: 500,y: 995) && result.getDoubleValueField(.mouseEventDeltaY) == 2 && count.value == 0, "drag blocked or cursor leaked")
        }
        run("normal-zone-exit/releases-cursor") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990)); drain()
            _ = event(e, CGPoint(x: 500,y: 500)); drain()
            try expect(count.value == 0, "normal exit leaked")
        }
        run("stop/idempotent-and-no-late-hide") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990))
            e.stop(); e.stop(); drain()
            try expect(count.value == 0, "stop left a queued hide or outstanding count")
        }
        run("reconfigure/releases-old-owner") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990)); drain()
            e.configure(screens: [locked,other], locked: other, orientation: .left, clampPx: 24)
            drain()
            try expect(count.value == 0, "reconfiguration kept old hidden state")
        }
        run("nil-target/pass-through-and-release") {
            let (e, count) = fixture()
            _ = event(e, CGPoint(x: 500,y: 990)); drain()
            let valid = e.configure(screens: [locked,other], locked: nil, orientation: .bottom, clampPx: 24)
            let result = event(e, CGPoint(x: 500,y: 990)); drain()
            try expect(!valid && result.location == CGPoint(x: 500,y: 990) && count.value == 0, "nil target did not clear protection")
        }
        run("single-screen/configuration-is-inactive") {
            let (e, _) = fixture()
            let valid = e.configure(screens: [other], locked: other, orientation: .bottom, clampPx: 24)
            try expect(!valid, "single screen armed")
        }
        run("two-owners/idempotent-counts") {
            let count = Count()
            let a = CursorVisibility(hide: {count.value += 1}, show: {count.value -= 1})
            let b = CursorVisibility(hide: {count.value += 1}, show: {count.value -= 1})
            a.setHidden(true); a.setHidden(true); b.setHidden(true)
            try expect(count.value == 2, "duplicate acquisition")
            a.setHidden(false); a.setHidden(false)
            try expect(count.value == 1, "one owner released another")
            b.setHidden(false)
            try expect(count.value == 0, "owners did not balance")
        }
        print("RESULT EngineTests total=\(total) passed=\(total-failures) failed=\(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
