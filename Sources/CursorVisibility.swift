import AppKit

/// 一个调用方只拥有一次隐藏计数。不同调用方可独立获取,各自负责释放。
/// tap 回调和挪屏资源清理均在主线程执行,不排队晚到的 hide。
final class CursorVisibility {
    private let hide: () -> Void
    private let show: () -> Void
    private(set) var isHidden = false

    init(hide: @escaping () -> Void = { NSCursor.hide() },
         show: @escaping () -> Void = { NSCursor.unhide() }) {
        self.hide = hide
        self.show = show
    }

    func setHidden(_ hidden: Bool) {
        precondition(Thread.isMainThread, "Cursor visibility is owned by the main thread")
        guard hidden != isHidden else { return }
        isHidden = hidden
        if hidden { hide() } else { show() }
    }
}
