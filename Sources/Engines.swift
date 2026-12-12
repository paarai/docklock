import AppKit
import ApplicationServices
import CoreGraphics

/// HID 增量钳制:非锁定屏的 Dock 方向边缘带不可达,拖拽放行。
/// location 是事件坐标,真实硬件光标仍需相应的 delta 约束。
final class TapEngine {
    static let shared = TapEngine()
    private var port: CFMachPort?
    private var src: CFRunLoopSource?
    private(set) var isRunning = false
    private var lastPosition: CGPoint?
    private let cursorVisibility: CursorVisibility
    var clampPx: CGFloat = 24
    private var lockedScreen: ScreenInfo?
    private var screens: [ScreenInfo] = []
    private var orientation: DockOrientation = .bottom

    init(cursorVisibility: CursorVisibility = CursorVisibility()) {
        self.cursorVisibility = cursorVisibility
    }

    static func accessibilityGranted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// 真实 start 与独立事件测试共用配置,本方法不创建 tap。
    @discardableResult
    func configure(screens: [ScreenInfo], locked: ScreenInfo?, orientation: DockOrientation, clampPx: CGFloat) -> Bool {
        cursorVisibility.setHidden(false)
        lastPosition = nil
        self.orientation = orientation
        guard let locked, screens.count >= 2, screens.contains(where: { $0.id == locked.id }),
              clampPx.isFinite, clampPx > 0 else {
            self.screens = []
            self.lockedScreen = nil
            return false
        }
        self.screens = screens
        self.lockedScreen = locked
        self.clampPx = clampPx
        return true
    }

    func start(screens: [ScreenInfo], locked: ScreenInfo?, orientation: DockOrientation, clampPx: CGFloat) {
        stop()
        guard configure(screens: screens, locked: locked, orientation: orientation, clampPx: clampPx),
              let locked else { return }
        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        guard let p = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                       options: .defaultTap, eventsOfInterest: mask,
                                       callback: { proxy, type, ev, _ in
                                           TapEngine.shared.handle(proxy, type, ev)
                                       }, userInfo: nil) else {
            FileHandle.standardError.write("[DockLock] tapCreate FAILED (ax=\(Self.accessibilityGranted(prompt: false)))\n".data(using: .utf8)!)
            return
        }
        let source = CFMachPortCreateRunLoopSource(nil, p, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: p, enable: true)
        port = p
        src = source
        isRunning = true
        FileHandle.standardError.write("[DockLock] delta 钳制已武装 (locked=\(locked.name) clamp=\(Int(clampPx))px orient=\(orientation.rawValue))\n".data(using: .utf8)!)
    }

    func stop() {
        cursorVisibility.setHidden(false)
        if let p = port { CGEvent.tapEnable(tap: p, enable: false); CFMachPortInvalidate(p) }
        if let source = src { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil
        src = nil
        isRunning = false
        lastPosition = nil
        lockedScreen = nil
        screens = []
    }

    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ ev: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let p = port { CGEvent.tapEnable(tap: p, enable: true) }
            return Unmanaged.passUnretained(ev)
        }
        guard type == .mouseMoved else { return Unmanaged.passUnretained(ev) }
        let buttonsPressed = CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right)
            || CGEventSource.buttonState(.combinedSessionState, button: .center)
        return Unmanaged.passUnretained(processMouseEvent(ev, buttonsPressed: buttonsPressed))
    }

    /// 与真实 tap 共用事件处理,独立测试只构造 CGEvent,不投递事件。
    @discardableResult
    func processMouseEvent(_ ev: CGEvent, buttonsPressed: Bool) -> CGEvent {
        let p = ev.location
        guard !buttonsPressed, let locked = lockedScreen, p.x.isFinite, p.y.isFinite else {
            cursorVisibility.setHidden(false)
            lastPosition = p.x.isFinite && p.y.isFinite ? p : nil
            return ev
        }
        // 保留旧版的边界覆盖及后一个屏幕优先语义。
        let current = screens.last {
            p.x >= $0.cgBounds.minX && p.x <= $0.cgBounds.maxX
                && p.y >= $0.cgBounds.minY && p.y <= $0.cgBounds.maxY
        }
        guard let current, current.id != locked.id else {
            cursorVisibility.setHidden(false)
            lastPosition = p
            return ev
        }
        let inZone = inClampZone(p, current)
        if inZone {
            let line = clampLineValue(current)
            let horizontal = orientation == .left || orientation == .right
            let field: CGEventField = horizontal ? .mouseEventDeltaX : .mouseEventDeltaY
            let coordinate = horizontal ? p.x : p.y
            let previous = lastPosition.map { horizontal ? $0.x : $0.y }
            let delta = ev.getDoubleValueField(field)
            let towardEdge = (orientation == .bottom || orientation == .right) ? delta > 0 : delta < 0
            if towardEdge && delta.isFinite {
                // 只缩减朝边缘的 delta,不逆向/放大;首事件没有投影基准则停止该轴。
                var scale: CGFloat = 0
                if let previous {
                    let distance = coordinate - previous
                    if abs(distance) > 0.01 {
                        scale = min(max((line - previous) / distance, 0), 1)
                    }
                }
                ev.setDoubleValueField(field, value: delta * Double(scale))
            }
            ev.location = horizontal ? CGPoint(x: line, y: p.y) : CGPoint(x: p.x, y: line)
        }
        lastPosition = ev.location
        // 回调已挂在主 runloop,同步更新避免 stop 后仍有排队 hide。
        cursorVisibility.setHidden(inZone)
        return ev
    }

    private func clampLineValue(_ screen: ScreenInfo) -> CGFloat {
        let b = screen.cgBounds
        switch orientation {
        case .bottom: return b.maxY - clampPx
        case .top: return b.minY + clampPx
        case .left: return b.minX + clampPx
        case .right: return b.maxX - clampPx
        }
    }

    private func inClampZone(_ p: CGPoint, _ screen: ScreenInfo) -> Bool {
        let b = screen.cgBounds
        switch orientation {
        case .bottom: return p.y > b.maxY - clampPx
        case .top: return p.y < b.minY + clampPx
        case .left: return p.x < b.minX + clampPx
        case .right: return p.x > b.maxX - clampPx
        }
    }
}
