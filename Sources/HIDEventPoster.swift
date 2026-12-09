import AppKit
import CoreGraphics
import Darwin
import IOKit

// MARK: - IOHIDPostEvent 硬件级事件注入(「锁定到」挪 Dock 的核心)

/// 2026-11-28 实测(macOS 27.2):CGEventPost 合成事件无法触发 Dock 贴边换屏,
/// 但经 IOHIDSystem ParamConnect 注入的 NX_MOUSEMOVED 相对增量流被 Dock 当作
/// 真实输入——贴边触发照常工作,可纯程序化把 Dock 挪到任意屏(探针 hidposter.c 实证)。
/// 签名(IOHIDLib.h,deprecated=11.0 但符号长期稳定,App 本身持有辅助功能权限):
///   IOHIDPostEvent(connect, eventType, IOGPoint location, const NXEventData*, eventDataVersion, eventFlags, options)
/// 常量实测:sizeof(NXEventData)=48,mouseMove.dx@0 / dy@4,kIOHIDParamConnectType=1,
/// kIOHIDSetRelativeCursorPosition=4,kIOHIDSetCursorPosition=2,kIOHIDPostHIDManagerEvent=8。
enum HIDEventPoster {
    private static let frameworkPath = "/System/Library/Frameworks/IOKit.framework/IOKit"
    private static let handle: UnsafeMutableRawPointer? = dlopen(frameworkPath, RTLD_NOW)
    // IOGPoint = { SInt16 x; SInt16 y }(4 字节 POD)——按 ABI 以单个 UInt32 传参(低 16 位 x,高 16 位 y)
    private typealias PostFn = @convention(c) (
        io_connect_t,       // connect
        UInt32,             // eventType (NX_MOUSEMOVED = 5)
        UInt32,             // IOGPoint location(打包)
        UnsafeRawPointer,   // NXEventData*(48 字节,增量写在 offset 0/4)
        UInt32,             // eventDataVersion (kNXEventDataVersion = 2)
        IOOptionBits,       // eventFlags
        IOOptionBits        // options
    ) -> kern_return_t

    private static func packPoint(_ p: CGPoint) -> UInt32 {
        UInt32(UInt16(clamping: Int(p.x))) | (UInt32(UInt16(clamping: Int(p.y))) << 16)
    }

    private static let post: PostFn? = handle
        .flatMap { dlsym($0, "IOHIDPostEvent") }
        .map { unsafeBitCast($0, to: PostFn.self) }

    private static var connect: io_connect_t = 0
    private static let kRel = IOOptionBits(4)            // kIOHIDSetRelativeCursorPosition
    private static let kAbs = IOOptionBits(2)            // kIOHIDSetCursorPosition
    private static let kHIDMgr = IOOptionBits(8)         // kIOHIDPostHIDManagerEvent
    private static let kMouseMoved: UInt32 = 5           // NX_MOUSEMOVED
    private static let kEventDataVersion: UInt32 = 2     // kNXEventDataVersion

    private static func openConnection() -> Bool {
        guard connect == 0 else { return true }
        guard let post = post else { return false }
        _ = post
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return false }
        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 1 /* kIOHIDParamConnectType */, &conn) == KERN_SUCCESS else {
            IOObjectRelease(service)
            return false
        }
        IOObjectRelease(service)
        connect = conn
        return true
    }

    private static func closeConnection() {
        if connect != 0 { IOServiceClose(connect); connect = 0 }
    }

    /// 单发 NX_MOUSEMOVED(dx,dy 增量;NXEventData 48B 缓冲,仅写 offset 0/4,其余零)
    private static func post(dx: Int32, dy: Int32, location: CGPoint, options: IOOptionBits) -> Bool {
        guard let fn = post else { return false }
        var ev = [UInt8](repeating: 0, count: 48)
        ev.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: dx, toByteOffset: 0, as: Int32.self)
            raw.storeBytes(of: dy, toByteOffset: 4, as: Int32.self)
        }
        var p = packPoint(location)
        return fn(connect, kMouseMoved, p, &ev, kEventDataVersion, 0, options) == KERN_SUCCESS
    }

    private static func cursorPos() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// 把 Dock 挪到目标屏:增量流压向目标屏 Dock 方向边缘并持续下压,验证结果。
    /// 调用方需已临时停用边缘钳制(sweep/injection 期间 B1 惯例)并持有辅助功能权限。
    /// 返回是否挪动成功(以 Dock 实际位置为准,docklock-yihui 同款结果验证策略)。
    static func moveDockToEdge(of target: ScreenInfo, orientation: DockOrientation) -> Bool {
        guard openConnection() else { return false }
        defer { closeConnection() }

        // 目标屏 Dock 方向边缘内侧 40px 起点 + 朝边缘的增量方向
        let b = target.cgBounds
        let start: CGPoint
        let ddx: Int32, ddy: Int32
        switch orientation {
        case .bottom: start = CGPoint(x: b.midX, y: b.maxY - 40); ddx = 0;  ddy = 8
        case .top:    start = CGPoint(x: b.midX, y: b.minY + 40); ddx = 0;  ddy = -8
        case .left:   start = CGPoint(x: b.minX + 40, y: b.midY); ddx = -8; ddy = 0
        case .right:  start = CGPoint(x: b.maxX - 40, y: b.midY); ddx = 8;  ddy = 0
        }
        CGWarpMouseCursorPosition(start)
        usleep(120_000)

        // 压向边缘(最多 12 发 × 8px,增量流由 WindowServer 推进真实光标)
        for _ in 0..<12 {
            _ = post(dx: ddx, dy: ddy, location: cursorPos(), options: kRel)
            usleep(20_000)
        }
        // 贴边短压 ~0.68s/轮(dwell 触发实测 ~0.3s 足够),每轮验证,未成自动补一轮
        for _ in 0..<2 {
            for _ in 0..<45 {
                _ = post(dx: ddx / 4, dy: ddy / 4, location: cursorPos(), options: kRel)
                usleep(15_000)
            }
            if DockState.display(on: Screens.all())?.id == target.id { return true }
        }

        // 变体 B 兜底:绝对定位直指边缘行 + 增量 + 同时发 HIDManager 事件
        let edge: CGPoint
        switch orientation {
        case .bottom: edge = CGPoint(x: b.midX, y: b.maxY - 2)
        case .top:    edge = CGPoint(x: b.midX, y: b.minY + 1)
        case .left:   edge = CGPoint(x: b.minX + 1, y: b.midY)
        case .right:  edge = CGPoint(x: b.maxX - 2, y: b.midY)
        }
        for _ in 0..<60 {
            _ = post(dx: ddx / 4, dy: ddy / 4, location: edge, options: kAbs | kHIDMgr)
            usleep(15_000)
        }
        return DockState.display(on: Screens.all())?.id == target.id
    }
}
