import Foundation
import IOKit.pwr_mgt

/// 仅在 App 运行且当前会话活跃时防止空闲息屏/屏保,不改系统偏好。
final class KeepAwake {
    private var displayAssertion: IOPMAssertionID = 0
    private var activityAssertion: IOPMAssertionID = 0
    private var activityTimer: Timer?
    /// 声明活动前再次检查会话,避免锁屏通知丢失后继续唤醒显示器。
    var shouldDeclareActivity: () -> Bool = { true }
    var isActive: Bool { displayAssertion != 0 }

    @discardableResult
    func start() -> IOReturn {
        guard activityTimer == nil else { return kIOReturnSuccess }
        if displayAssertion == 0 {
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypeNoDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "DockLock: prevent automatic screen lock" as CFString, &id)
            guard result == kIOReturnSuccess else { return result }
            displayAssertion = id
        }
        let activityResult = refreshActivity()
        guard activityResult == kIOReturnSuccess else {
            stop()
            return activityResult
        }
        // NoDisplaySleep 阻止息屏;用户活动声明同时避免空闲屏保,无需移动鼠标。
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.shouldDeclareActivity() else {
                self.stop()
                return
            }
            let result = self.refreshActivity()
            if result != kIOReturnSuccess {
                FileHandle.standardError.write("[DockLock] 刷新防锁屏活动失败: \(result)\n".data(using: .utf8)!)
                self.stop()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        activityTimer = timer
        return kIOReturnSuccess
    }

    private func refreshActivity() -> IOReturn {
        IOPMAssertionDeclareUserActivity("DockLock: keep session active" as CFString,
                                        kIOPMUserActiveLocal, &activityAssertion)
    }

    func stop() {
        activityTimer?.invalidate()
        activityTimer = nil
        Self.release(&activityAssertion)
        Self.release(&displayAssertion)
    }

    private static func release(_ id: inout IOPMAssertionID) {
        guard id != 0 else { return }
        let result = IOPMAssertionRelease(id)
        // 活动断言可能已经超时消失;其他失败保留 ID,下次 stop 时重试。
        if result == kIOReturnSuccess || result == kIOReturnNotFound || result == kIOReturnBadArgument {
            id = 0
        } else {
            FileHandle.standardError.write("[DockLock] 释放保持唤醒请求失败: \(result), id=\(id)\n".data(using: .utf8)!)
        }
    }

    deinit { stop() }
}
