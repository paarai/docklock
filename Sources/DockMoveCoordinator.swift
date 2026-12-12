import Foundation

/// 一次挪屏请求的取消信号。主线程写入,后台注入循环读取。
final class DockMoveSession {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// 主线程管理挪屏事务:先清理旧请求,再执行最后一次选屏。
/// 不允许两个请求同时拥有光标/tap,旧完成回调也不能结束新事务。
final class DockMoveCoordinator {
    private(set) var current: DockMoveSession?
    private var pendingTargetKey: String?
    var isMoving: Bool { current != nil }

    func deferSelectionIfMoving(_ key: String) -> Bool {
        guard let current else { return false }
        pendingTargetKey = key
        current.cancel()
        return true
    }

    func begin() -> DockMoveSession {
        precondition(current == nil, "Only one Dock relocation may own resources")
        let session = DockMoveSession()
        current = session
        return session
    }

    func cancel() { current?.cancel() }

    func finish(_ session: DockMoveSession) -> String? {
        guard current === session else { return nil }
        current = nil
        let pending = pendingTargetKey
        pendingTargetKey = nil
        return pending
    }
}
