import AppKit

/// Shared visual tokens translated from the approved Figma boards.
/// Dynamic colors keep the design correct in both light and dark appearance.
enum DockDesign {
    static func color(light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil, dynamicProvider: { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                calibratedRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: alpha
            )
        })
    }

    static var canvas: NSColor { color(light: 0xF5F6F8, dark: 0x1C1E22) }
    static var surface: NSColor { color(light: 0xFFFFFF, dark: 0x25272C) }
    static var surfaceSoft: NSColor { color(light: 0xF8F9FB, dark: 0x2E3137) }
    static var border: NSColor { color(light: 0xE3E7EE, dark: 0x3A3E46) }
    static var text: NSColor { color(light: 0x161B22, dark: 0xF3F5F8) }
    static var muted: NSColor { color(light: 0x667085, dark: 0xA7AFBD) }
    static var accent: NSColor { color(light: 0x2E5BFF, dark: 0x6E8DFF) }
    static var accentSoft: NSColor { color(light: 0xEAF0FF, dark: 0x25345E) }
    static var success: NSColor { color(light: 0x138A5B, dark: 0x4FD19A) }
    static var successSoft: NSColor { color(light: 0xE8F7EF, dark: 0x1D4033) }
    static var warning: NSColor { color(light: 0xB25E09, dark: 0xF2AD5B) }
    static var warningSoft: NSColor { color(light: 0xFFF4E5, dark: 0x4A3520) }
    static var danger: NSColor { color(light: 0xC53B3B, dark: 0xFF7A7A) }
    static var dangerSoft: NSColor { color(light: 0xFDEDED, dark: 0x4A2525) }

    static func apply(card box: NSBox, tint: NSColor? = nil) {
        box.boxType = .custom
        box.borderWidth = 1
        box.borderColor = border
        box.fillColor = tint ?? surface
        box.cornerRadius = 12
    }

    static func apply(primary button: NSButton) {
        button.bezelStyle = .rounded
        button.contentTintColor = .white
        button.bezelColor = accent
        button.font = .systemFont(ofSize: 12, weight: .semibold)
    }

    static func apply(secondary button: NSButton) {
        button.bezelStyle = .rounded
        button.bezelColor = surfaceSoft
        button.contentTintColor = muted
        button.font = .systemFont(ofSize: 12, weight: .medium)
    }
}

/// Pill-shaped button cell matching the Figma boards: solid fill, no border.
final class DockPillButtonCell: NSButtonCell {
    var pillFill: NSColor = DockDesign.accent
    var pillText: NSColor = .white
    var pillFont: NSFont = .systemFont(ofSize: 12, weight: .semibold)
    var pillCorner: CGFloat = 16

    override func copy(with zone: NSZone? = nil) -> Any {
        let copied = super.copy(with: zone) as! DockPillButtonCell
        copied.pillFill = pillFill
        copied.pillText = pillText
        copied.pillFont = pillFont
        copied.pillCorner = pillCorner
        return copied
    }

    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {
        let radius = min(pillCorner, frame.height / 2)
        let path = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
        pillFill.setFill()
        path.fill()
    }

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let styled = NSMutableAttributedString(attributedString: title)
        let range = NSRange(location: 0, length: styled.length)
        styled.addAttribute(.font, value: pillFont, range: range)
        styled.addAttribute(.foregroundColor, value: isEnabled ? pillText : pillText.withAlphaComponent(0.5), range: range)
        return super.drawTitle(styled, withFrame: frame, in: controlView)
    }
}

extension DockDesign {
    static func pill(_ title: String, target: Any?, action: Selector?,
                     fill: NSColor = accent, text: NSColor = .white,
                     font: NSFont = .systemFont(ofSize: 12, weight: .semibold),
                     corner: CGFloat = 16) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        let cell = DockPillButtonCell()
        cell.title = title
        cell.pillFill = fill
        cell.pillText = text
        cell.pillFont = font
        cell.pillCorner = corner
        button.cell = cell
        if let target = target as AnyObject? { cell.target = target }
        cell.action = action
        button.isBordered = true
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    static func card(_ views: [NSView], tint: NSColor? = nil, corner: CGFloat = 12,
                     spacing: CGFloat = 10, inset: NSEdgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)) -> NSBox {
        let box = NSBox()
        apply(card: box, tint: tint)
        box.cornerRadius = corner
        box.contentViewMargins = .zero
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.contentView!.addSubview(stack)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.contentView!.leadingAnchor, constant: inset.left),
            stack.trailingAnchor.constraint(equalTo: box.contentView!.trailingAnchor, constant: -inset.right),
            stack.topAnchor.constraint(equalTo: box.contentView!.topAnchor, constant: inset.top),
            stack.bottomAnchor.constraint(equalTo: box.contentView!.bottomAnchor, constant: -inset.bottom),
        ])
        return box
    }

    static func icon(_ symbol: String, color: NSColor, size: CGFloat) -> NSImageView {
        let view = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        view.contentTintColor = color
        view.imageScaling = .scaleProportionallyUpOrDown
        view.widthAnchor.constraint(equalToConstant: size).isActive = true
        view.heightAnchor.constraint(equalToConstant: size).isActive = true
        return view
    }
}
