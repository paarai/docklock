import AppKit
import CoreGraphics

// MARK: - 屏幕信息

struct ScreenInfo: Equatable {
    let id: CGDirectDisplayID
    let name: String
    let nsFrame: CGRect      // 左下原点(AppKit)
    let cgBounds: CGRect     // 左上原点(CG/窗口坐标)
    let isMain: Bool
    var key: String { "\(name)|\(Int(nsFrame.width))x\(Int(nsFrame.height))" }
}

enum Screens {
    static func all() -> [ScreenInfo] {
        let main = CGMainDisplayID()
        return NSScreen.screens.compactMap { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(n.uint32Value)
            return ScreenInfo(id: id, name: s.localizedName,
                              nsFrame: s.frame, cgBounds: CGDisplayBounds(id),
                              isMain: id == main)
        }
    }

    static func primary() -> ScreenInfo? { all().first(where: { $0.isMain }) }
}

// MARK: - 系统级锁定总闸(allow-display-switching,零权限)

/// com.apple.dock 域未记载键 allow-display-switching 控制 Dock 是否允许跨屏跟随。
/// 2026-11-18 调研发现(反汇编闭环 + 一周真实使用终验):写 false 后 Dock 进程
/// 启动时加载,贴边不再换屏——零权限、无需 App 常驻、跨注销持久。
/// 生效时机:仅 Dock 进程启动时读取(killall Dock / 注销重登);
/// prefchanged 热重载已实测无效(macOS 27.2)。重启落屏恒为主屏,故仅锁定屏=主屏时适用。
/// 恢复系统默认 = 删除该键 + 重启 Dock。
enum DockSwitchGuard {
    private static let domain = "com.apple.dock" as CFString
    private static let key = "allow-display-switching"

    /// 总闸是否处于锁定状态(键存在且为 false;键缺失 = 系统默认允许跨屏)。
    static func isLocked() -> Bool {
        (CFPreferencesCopyAppValue(key as CFString, domain) as? NSNumber)?.boolValue == false
    }

    /// 写/删走 defaults CLI(Process,与 killall 同款久经考验模式;CLI 写经 cfprefsd 即时落盘)。
    /// 2026-11-19 实测:CFPreferencesSetAppValue(kCFNull) 在进程内崩溃(scripts 探针复现),
    /// 且 macOS 27 的 defaults -bool 拒绝数字(0/1),必须 true/false。
    static func setLocked(_ locked: Bool) {
        let t = Process()
        t.launchPath = "/usr/bin/defaults"
        if locked {
            t.arguments = ["write", "com.apple.dock", key, "-bool", "false"]
        } else {
            t.arguments = ["delete", "com.apple.dock", key]   // 删键恢复系统默认(允许跨屏)
        }
        t.launch()
        t.waitUntilExit()
        if t.terminationStatus != 0 {
            FileHandle.standardError.write("[DockLock] defaults \(locked ? "write" : "delete") 失败 status=\(t.terminationStatus)\n".data(using: .utf8)!)
        }
    }
}

// MARK: - Dock 偏好

enum DockOrientation: String {
    case bottom, left, right, top
}

struct DockPrefs: Equatable {
    var autohide: Bool
    var orientation: DockOrientation
    var tilesize: CGFloat
    var magnification: Bool
    var largesize: CGFloat
}

// MARK: - Dock 状态读取(无需任何权限)

/// HIServices 私有 CoreDock API 桥(免权限)。
/// 2026-11-19 实测(macOS 27.2):CoreDockGetRect 返回 Dock 条真实矩形
/// (271,896,970,86),比 CGWindowList layer-20 的整屏 aperture 窗口精确。
/// ★签名注意:该函数按 void 语义调用——早期按 Int32 读返回寄存器得到的是
/// 调用点残留值(0 或随机垃圾),不可用作成功判据;正确性只看矩形有效性。
/// 注:旧 CoreDockGetUIFlag/GetOrientation 已在 macOS 27 移除,勿引用。
private enum CoreDockBridge {
    private static let frameworkPath = "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/HIServices"
    private static let handle: UnsafeMutableRawPointer? = dlopen(frameworkPath, RTLD_NOW)
    private typealias GetRectFn = @convention(c) (UnsafeMutablePointer<CGRect>?) -> Void
    private static let getRect: GetRectFn? = handle
        .flatMap { dlsym($0, "CoreDockGetRect") }
        .map { unsafeBitCast($0, to: GetRectFn.self) }

    /// 调 CoreDockGetRect 读 Dock 条矩形;符号缺失/矩形无效时返回 nil(调用方回退 CGWindowList)。
    static func dockRect() -> CGRect? {
        guard let fn = getRect else { return nil }
        var rect = CGRect.zero
        fn(&rect)
        // 返回寄存器不可依赖(void 语义),只用矩形有效性判定;分量级 isFinite 防 IPC 失败残留垃圾
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width >= 80 || rect.height >= 80 else { return nil }
        return rect
    }
}

enum DockState {
    private static let domain = "com.apple.dock" as CFString

    /// CoreDockGetRect 读 Dock 条矩形;不可用时返回 nil(调用方回退 CGWindowList)。
    private static func coreDockRect() -> CGRect? {
        CoreDockBridge.dockRect()
    }

    static func pid() -> Int32 {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.dock" }?.processIdentifier ?? 0
    }

    /// Dock 的 layer-20 窗口 frame(经验证:该窗口覆盖 Dock 当前所在显示器的范围)。
    static func windowFrame() -> CGRect? {
        let p = pid()
        guard p != 0,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return nil }
        var best: CGRect?
        var bestArea: CGFloat = 0
        for w in list where (w[kCGWindowOwnerPID as String] as? Int) == Int(p) {
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -999
            guard layer == 20, let b = w[kCGWindowBounds as String] as? [String: Any] else { continue }
            let x = (b["X"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let y = (b["Y"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let wd = (b["Width"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let ht = (b["Height"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let f = CGRect(x: x, y: y, width: wd, height: ht)
            if f.width >= 80 || f.height >= 80, f.width * f.height > bestArea {
                best = f; bestArea = f.width * f.height
            }
        }
        return best
    }

    /// Dock 当前所在显示器(按 Dock 中心到显示器边界的最近距离判定)。
    /// 双通道读位:优先 CoreDockGetRect(Dock 条精确矩形),不可用时回退
    /// CGWindowList layer-20 aperture 窗口(旧逻辑 100% 保留)。
    static func display(on screens: [ScreenInfo]) -> ScreenInfo? {
        guard let f = coreDockRect() ?? windowFrame() else { return nil }
        let c = CGPoint(x: f.midX, y: f.midY)
        var best: ScreenInfo?
        var bestD = CGFloat.greatestFiniteMagnitude
        for s in screens {
            let near = CGPoint(x: min(max(c.x, s.cgBounds.minX), s.cgBounds.maxX),
                               y: min(max(c.y, s.cgBounds.minY), s.cgBounds.maxY))
            let d = hypot(c.x - near.x, c.y - near.y)
            if d < bestD { bestD = d; best = s }
        }
        return best
    }

    static func prefs() -> DockPrefs {
        func boolVal(_ k: String) -> Bool {
            (CFPreferencesCopyAppValue(k as CFString, domain) as? NSNumber)?.boolValue ?? false
        }
        func numVal(_ k: String) -> CGFloat {
            (CFPreferencesCopyAppValue(k as CFString, domain) as? NSNumber)?.doubleValue ?? 0
        }
        var o = DockOrientation.bottom
        if let s = CFPreferencesCopyAppValue("orientation" as CFString, domain) as? String,
           let v = DockOrientation(rawValue: s) { o = v }
        let tile = numVal("tilesize")
        return DockPrefs(autohide: boolVal("autohide"),
                         orientation: o,
                         tilesize: tile > 16 ? tile : 58,
                         magnification: boolVal("magnification"),
                         largesize: numVal("largesize"))
    }

}
