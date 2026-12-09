import AppKit
import ApplicationServices
import CoreGraphics

// MARK: - 边缘钳制引擎(HID 增量改写,核心机制)

/// 实测结论(2026-11-15/17,多轮实验定论):
/// 1. Dock 跳屏的触发条件 = 光标**贴住 Dock 所在方向的边缘像素行**(距边 0px,
///    接触 ~0.3s 即切;距边 17px 停留数秒也不触发)。
/// 2. HID 层改写事件 location **不约束真实光标**(真实光标由增量驱动,
///    location 字段只是元数据;合成 post 绝对事件会绕过 HID tap)。
/// 3. **HID 层改写事件的 delta 字段可以约束真实光标**——这是 Steermouse/
///    USB Overdrive 等鼠标工具的标准做法:窗口服务器消费改写后的 delta
///    来移动光标。此方案只能用真实硬件事件验证(合成事件无 delta)。
///
/// 最终机制 = HID 增量钳制:全局 active tap(kCGHIDEventTap, mouseMoved),
/// 每个事件检查投影位置是否进入「非锁定显示器」边缘钳制带(24px);
/// 进入则按比例缩减 delta 使光标恰好停在钳制线上——光标永远接触不到
/// 边缘像素行,跳屏条件从源头消失。X 轴保持不动(沿底边水平移动不受影响)。
/// 按住鼠标(拖拽)期间不钳制,避免打断边缘拖拽操作。
/// 需辅助功能权限(active tap 拦截权限)。
final class TapEngine {
    static let shared = TapEngine()

    private var port: CFMachPort?
    private var src: CFRunLoopSource?
    private(set) var isRunning = false
    static var lastPos: CGPoint? = nil    // 上一个事件的投影位置(HID 坐标)

    var clampPx: CGFloat = 24
    private var lockedScreen: ScreenInfo?
    private var screens: [ScreenInfo] = []
    private var orientation: DockOrientation = .bottom

    static func accessibilityGranted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    func start(screens: [ScreenInfo], locked: ScreenInfo?, orientation: DockOrientation, clampPx: CGFloat) {
        stop()
        guard let locked, screens.count >= 2 else { return }
        self.screens = screens
        self.lockedScreen = locked
        self.orientation = orientation
        self.clampPx = clampPx
        TapEngine.lastPos = nil

        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        // HID 层 active tap:改写事件 delta 约束真实光标(Steermouse 标准做法)
        guard let p = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: { proxy, type, ev, _ in
                                            TapEngine.shared.handle(proxy, type, ev)
                                        },
                                        userInfo: nil) else {
            FileHandle.standardError.write("[DockLock] tapCreate FAILED (ax=\(TapEngine.accessibilityGranted(prompt: false)))\n".data(using: .utf8)!)
            return
        }
        FileHandle.standardError.write("[DockLock] delta 钳制已武装 (locked=\(locked.name) clamp=\(Int(clampPx))px orient=\(orientation.rawValue))\n".data(using: .utf8)!)
        let src = CFMachPortCreateRunLoopSource(nil, p, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: p, enable: true)
        port = p
        self.src = src
        isRunning = true
    }

    func stop() {
        if let p = port { CGEvent.tapEnable(tap: p, enable: false) }
        if let p = port { CFMachPortInvalidate(p) }
        if let s = src { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        port = nil
        src = nil
        isRunning = false
    }

    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ ev: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let p = port { CGEvent.tapEnable(tap: p, enable: true) }
            return Unmanaged.passUnretained(ev)
        }
        // 按住鼠标期间(拖拽/点按)不钳制,避免打断边缘拖拽操作
        if CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right)
            || CGEventSource.buttonState(.combinedSessionState, button: .center) {
            TapEngine.lastPos = ev.location
            return Unmanaged.passUnretained(ev)
        }
        guard type == .mouseMoved, let locked = lockedScreen else { return Unmanaged.passUnretained(ev) }
        let p = ev.location
        var cur: ScreenInfo?
        for s in screens where p.x >= s.cgBounds.minX && p.x <= s.cgBounds.maxX
                                && p.y >= s.cgBounds.minY && p.y <= s.cgBounds.maxY {
            cs_toCur(&cur, s, p)
        }
        guard let c = cur, c.id != locked.id else {
            TapEngine.lastPos = p
            return Unmanaged.passUnretained(ev)
        }
        // 投影位置进入非锁定屏钳制带:改写 delta + location
        // 使光标恰好停在钳制线上(X 轴保持不动)
        let inZone = inClampZone(p, c)
        if inZone {
            let clampLine = clampLineValue(c)
            let last = TapEngine.lastPos ?? p
            let dyPix = p.y - last.y
            let dxPix = p.x - last.x
            let dy = ev.getDoubleValueField(.mouseEventDeltaY)
            let dx = ev.getDoubleValueField(.mouseEventDeltaX)
            // 按比例缩减朝向边缘的增量,使光标恰好停在钳制线上
            if abs(dyPix) > 0.01 && abs(dy) > 0.01 {
                let scale = (clampLine - last.y) / dyPix
                ev.setDoubleValueField(.mouseEventDeltaY, value: Double(dy * scale))
            }
            ev.location = CGPoint(x: p.x, y: clampLine)
            TapEngine.lastPos = CGPoint(x: p.x, y: clampLine)
        } else {
            TapEngine.lastPos = p
        }
        // 光标边缘隐藏:进入钳制带 → 隐藏光标;出带 → 显示
        // 用户不会看到光标被"顶回"的视觉现象
        updateCursorVisibility(inZone: inZone, onNonLocked: c != nil && c.id != locked.id)
        return Unmanaged.passUnretained(ev)
    }

    private var cursorHidden = false

    private func updateCursorVisibility(inZone: Bool, onNonLocked: Bool) {
        DispatchQueue.main.async {
            if inZone && onNonLocked && !self.cursorHidden {
                NSCursor.hide()
                self.cursorHidden = true
            } else if (!inZone || !onNonLocked) && self.cursorHidden {
                NSCursor.unhide()
                self.cursorHidden = false
            }
        }
    }

    private func cs_toCur(_ cur: inout ScreenInfo?, _ s: ScreenInfo, _ p: CGPoint) {
        if p.x >= s.cgBounds.minX && p.x <= s.cgBounds.maxX
           && p.y >= s.cgBounds.minY && p.y <= s.cgBounds.maxY {
            cur = s
        }
    }

    private func clampLineValue(_ s: ScreenInfo) -> CGFloat {
        let C = clampPx, b = s.cgBounds
        switch orientation {
        case .bottom: return b.maxY - C
        case .top:    return b.minY + C
        case .left:   return b.minX + C
        case .right:  return b.maxX - C
        }
    }

    private func inClampZone(_ p: CGPoint, _ s: ScreenInfo) -> Bool {
        let C = clampPx, b = s.cgBounds
        switch orientation {
        case .bottom: return p.y > b.maxY - C
        case .top:    return p.y < b.minY + C
        case .left:   return p.x < b.minX + C
        case .right:  return p.x > b.maxX - C
        }
    }
}
