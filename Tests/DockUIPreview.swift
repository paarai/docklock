import AppKit

/// Separate preview executable: never starts AppDelegate, taps, power assertions or real scans.
@main
struct DockUIPreview {
    static var control: DockControlWindowController!
    static var cleanup: DiskCleanupWindowController!
    static func main() {
        setbuf(stdout, nil)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let domain = ["appLanguage": CommandLine.arguments.contains("--english") ? "en" : "zh-Hans"]
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
        control = DockControlWindowController()
        let displays = [
            ScreenInfo(id: 101, name: "Built-in Retina Display", nsFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), cgBounds: .zero, isMain: true),
            ScreenInfo(id: 102, name: "Studio Display", nsFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), cgBounds: .zero, isMain: false)
        ]
        control.snapshotProvider = {
            DockControlSnapshot(screens: displays, targetID: 102, currentID: 102,
                accessibility: true, moving: false, awakeEnabled: false, awakeActive: false,
                awakeSuspended: false, loginEnabled: true, loginNeedsApproval: false)
        }
        control.refresh(force: true)
        cleanup = DiskCleanupWindowController()
        if CommandLine.arguments.contains("--light") {
            control.window?.appearance = NSAppearance(named: .aqua)
            cleanup.window?.appearance = NSAppearance(named: .aqua)
        } else {
            control.window?.appearance = NSAppearance(named: .darkAqua)
            cleanup.window?.appearance = NSAppearance(named: .darkAqua)
        }
        if CommandLine.arguments.contains("--compact") {
            cleanup.window?.setContentSize(NSSize(width: 900, height: 720))
        }
        if CommandLine.arguments.contains("--render") {
            // Export our own constructed views, never capture a desktop or another app.
            for (name, controller) in [("control", control as NSWindowController), ("cleanup", cleanup as NSWindowController)] {
                let view = controller.window!.contentView!
                view.layoutSubtreeIfNeeded()
                print("Rendering", name, "bounds", view.bounds)
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("Cannot allocate bitmap") }
                bitmap.size = view.bounds.size
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let suffix = CommandLine.arguments.contains("--english") ? "-en" : ""
                let theme = CommandLine.arguments.contains("--light") ? "-light" : ""
                let compact = CommandLine.arguments.contains("--compact") ? "-compact" : ""
                try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/ui-preview/\(name)\(suffix)\(theme)\(compact).png"))
            }
            return
        }
        control.window?.center()
        control.window?.orderFrontRegardless()
        control.openCleanup = { cleanup.window?.center(); cleanup.window?.orderFrontRegardless() }
        app.run()
    }
}
