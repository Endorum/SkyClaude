import AppKit
import QuartzCore
import SkyCore

/// Who is in control, for the screen-edge glow.
enum ControlTint {
    case agent, guide
    var color: NSColor { self == .agent ? Theme.overlayAccent : Theme.guideTint }
}

/// One transparent, click-through window per screen, above everything. Draws the agent cursor, the guide shapes
/// and the edge glow with Core Animation. Commands arrive in top-left points of the primary display.
@MainActor
final class OverlayController: NSObject {
    var glowEnabled = true {
        didSet { if !glowEnabled { canvases.forEach { $0.setGlow(nil) } } else { canvases.forEach { $0.setGlow(control) } } }
    }
    /// Called after overlay windows were (re)created, so the perceiver can exclude them from capture.
    var onWindowsChanged: (() -> Void)?

    private var windows: [NSWindow] = []
    private var canvases: [OverlayCanvas] = []
    private var control: ControlTint?
    private var shapes: [Command] = []
    private var cursorPoint: Point?
    private var hideCursorWork: DispatchWorkItem?

    override init() {
        super.init()
        rebuild()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screensChanged() {
        rebuild()
        onWindowsChanged?()
    }

    private func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        canvases = []
        let primaryHeight = NSScreen.primaryHeight
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.sharingType = .readOnly                         // the perceiver excludes our windows itself
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.title = "SkyClaude Overlay"
            window.setFrame(screen.frame, display: false)

            // Top-left of this screen in SkyClaude's coordinate space.
            let origin = Point(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY)
            let canvas = OverlayCanvas(frame: NSRect(origin: .zero, size: screen.frame.size), origin: origin,
                                       scale: screen.backingScaleFactor)
            window.contentView = canvas
            windows.append(window)
            canvases.append(canvas)
        }
        // Restore what was on screen.
        for canvas in canvases {
            canvas.setGlow(glowEnabled ? control : nil)
            shapes.forEach { canvas.draw($0, animated: false) }
        }
        updateVisibility()
    }

    /// Windows are only on screen while there is something to show.
    private func updateVisibility() {
        let needed = control != nil || !shapes.isEmpty || cursorPoint != nil
        for window in windows {
            if needed, !window.isVisible { window.orderFrontRegardless() }
            if !needed, window.isVisible { window.orderOut(nil) }
        }
    }

    // MARK: API

    func setControl(_ tint: ControlTint?) {
        guard tint != control else { return }
        control = tint
        updateVisibility()
        if glowEnabled { canvases.forEach { $0.setGlow(tint) } }
        if tint == nil { scheduleHideIfEmpty() }
    }

    /// Draws a guide overlay command (`circle`, `highlight`, `arrow`, `label`, `clear`).
    func draw(_ command: Command) {
        if case .clear = command {
            shapes = []
            canvases.forEach { $0.clearShapes() }
            scheduleHideIfEmpty()
            return
        }
        guard command.isOverlay else { return }
        shapes.append(command)
        updateVisibility()
        canvases.forEach { $0.draw(command, animated: true) }
    }

    /// Glides the agent cursor to where the next action happens; clicks ripple.
    func agentWillAct(_ command: Command, at point: Point?, speed: Double) {
        hideCursorWork?.cancel()
        guard let point else { return }
        let from = cursorPoint
        cursorPoint = point
        updateVisibility()
        var clicks = 0
        var end: Point?
        switch command {
        case .click(_, _, let count): clicks = count
        case .press: clicks = 1
        case .drag(_, let to): end = to
        default: break
        }
        let distance = from.map { hypot($0.x - point.x, $0.y - point.y) } ?? 0
        let duration = from == nil ? 0 : min(0.32, max(0.09, distance / 2600)) / max(0.25, speed)
        canvases.forEach { $0.moveCursor(to: point, duration: duration, clicks: clicks, dragTo: end, speed: speed) }
        if let end { cursorPoint = end }
    }

    func hideCursor(after seconds: TimeInterval) {
        hideCursorWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cursorPoint = nil
                self.canvases.forEach { $0.hideCursor() }
                self.scheduleHideIfEmpty()
            }
        }
        hideCursorWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Task over: shapes, cursor and glow go away.
    func endTask() {
        shapes = []
        canvases.forEach { $0.clearShapes() }
        hideCursor(after: 0)                 // the halo fades as the result pill appears
        setControl(nil)
    }

    private func scheduleHideIfEmpty() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated { self?.updateVisibility() }
        }
    }
}

// MARK: - Canvas

/// Layer tree of one overlay window. `content` is geometry-flipped, so sublayers use top-left coordinates
/// local to this screen.
final class OverlayCanvas: NSView {
    private let origin: Point
    private let scale: CGFloat
    private let content = CALayer()
    private let glow = CALayer()
    private var glowEdges: [CAGradientLayer] = []
    private let shapes = CALayer()
    private let cursor = CALayer()
    private let cursorHalo = CAGradientLayer()
    private var cursorVisible = false
    private var glowTint: ControlTint?

    private static let stroke: CGFloat = 2.5
    private static let outline: CGFloat = 5.5

    init(frame: NSRect, origin: Point, scale: CGFloat) {
        self.origin = origin
        self.scale = scale
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = true

        content.frame = bounds
        content.isGeometryFlipped = true
        layer?.addSublayer(content)

        // Edge glow: four soft gradients that fade from the screen border inwards.
        glow.frame = bounds
        glow.opacity = 0
        let depth: CGFloat = 44
        let edges: [(CGRect, CGPoint, CGPoint)] = [
            (CGRect(x: 0, y: 0, width: bounds.width, height: depth), CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)),                       // top
            (CGRect(x: 0, y: bounds.height - depth, width: bounds.width, height: depth), CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)),   // bottom
            (CGRect(x: 0, y: 0, width: depth, height: bounds.height), CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)),                      // left
            (CGRect(x: bounds.width - depth, y: 0, width: depth, height: bounds.height), CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5)),   // right
        ]
        for (frame, start, end) in edges {
            let edge = CAGradientLayer()
            edge.frame = frame
            edge.startPoint = start
            edge.endPoint = end
            edge.locations = [0, 0.12, 0.45, 1]
            glow.addSublayer(edge)
            glowEdges.append(edge)
        }
        content.addSublayer(glow)

        shapes.frame = bounds
        content.addSublayer(shapes)

        buildCursor()
        content.addSublayer(cursor)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func local(_ p: Point) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
    private func local(_ r: Rect) -> CGRect { CGRect(x: r.x - origin.x, y: r.y - origin.y, width: r.width, height: r.height) }

    // MARK: Glow

    func setGlow(_ tint: ControlTint?) {
        guard tint != glowTint else { return }
        glowTint = tint
        glow.removeAnimation(forKey: "breathe")
        let current = glow.presentation()?.opacity ?? glow.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let tint {
            let c = tint.color
            let colors = [c.withAlphaComponent(0.85).cgColor, c.withAlphaComponent(0.42).cgColor,
                          c.withAlphaComponent(0.12).cgColor, c.withAlphaComponent(0).cgColor]
            glowEdges.forEach { $0.colors = colors }
        }
        glow.opacity = tint == nil ? 0 : 1
        CATransaction.commit()

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current
        fade.toValue = tint == nil ? 0 : 1
        fade.duration = 0.45
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(fade, forKey: "fade")

        if let tint {
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 1
            breathe.toValue = tint == .agent ? 0.5 : 0.62
            breathe.duration = tint == .agent ? 1.5 : 2.6        // guide breathes more slowly
            breathe.beginTime = CACurrentMediaTime() + 0.45
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glow.add(breathe, forKey: "breathe")
        }
    }

    // MARK: Guide shapes

    func clearShapes() {
        let old = shapes.sublayers ?? []
        CATransaction.begin()
        CATransaction.setCompletionBlock { old.forEach { $0.removeFromSuperlayer() } }
        for layer in old {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = 0.15
            layer.opacity = 0
            layer.add(fade, forKey: "fade")
        }
        CATransaction.commit()
    }

    func draw(_ command: Command, animated: Bool) {
        let screen = CGRect(origin: .zero, size: bounds.size)
        let group = CALayer()
        group.frame = screen
        var paths: [CGPath] = []
        var fill: CGPath?
        var labelText: String?
        var target = CGRect.zero
        var centred = false

        switch command {
        case let .circle(center, radius, label):
            let c = local(center), r = max(6, radius)
            target = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            // Start at the top and run clockwise so the draw-on reads like a pen stroke.
            let path = CGMutablePath()
            path.addArc(center: c, radius: r, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
            paths = [path]
            labelText = label
        case let .highlight(rect, label):
            target = local(rect).insetBy(dx: -3, dy: -3)
            let path = CGPath(roundedRect: target, cornerWidth: min(8, target.width / 2), cornerHeight: min(8, target.height / 2), transform: nil)
            paths = [path]
            fill = path
            labelText = label
        case let .arrow(from, to, label):
            let a = local(from), b = local(to)
            let angle = atan2(b.y - a.y, b.x - a.x)
            let head: CGFloat = 13, spread: CGFloat = 0.45
            let shaft = CGMutablePath()
            shaft.move(to: a)
            shaft.addLine(to: b)
            let tip = CGMutablePath()
            tip.move(to: CGPoint(x: b.x - head * cos(angle - spread), y: b.y - head * sin(angle - spread)))
            tip.addLine(to: b)
            tip.addLine(to: CGPoint(x: b.x - head * cos(angle + spread), y: b.y - head * sin(angle + spread)))
            paths = [shaft, tip]
            target = CGRect(x: a.x - 4, y: a.y - 4, width: 8, height: 8)       // the label sits at the tail
            labelText = label
        case let .label(point, text):
            let p = local(point)
            target = CGRect(x: p.x, y: p.y, width: 0, height: 0)
            labelText = text
            centred = true
        default:
            return
        }
        // Nothing of this shape is on this screen.
        guard target.insetBy(dx: -60, dy: -60).intersects(screen) || paths.contains(where: { $0.boundingBox.intersects(screen) }) else { return }

        if let fill {
            let tint = CAShapeLayer()
            tint.path = fill
            tint.fillColor = Theme.overlayAccent.withAlphaComponent(0.10).cgColor
            group.addSublayer(tint)
            if animated { tint.add(Self.fadeIn(0.2), forKey: "in") }
        }
        for (index, path) in paths.enumerated() {
            for (width, color) in [(Self.outline, NSColor.black.withAlphaComponent(0.55)), (Self.stroke, Theme.overlayAccent)] {
                let line = CAShapeLayer()
                line.path = path
                line.fillColor = nil
                line.strokeColor = color.cgColor
                line.lineWidth = width
                line.lineCap = .round
                line.lineJoin = .round
                line.contentsScale = scale
                group.addSublayer(line)
                if animated {
                    let drawOn = CABasicAnimation(keyPath: "strokeEnd")
                    drawOn.fromValue = 0
                    drawOn.toValue = 1
                    drawOn.duration = index == 0 ? 0.2 : 0.08
                    drawOn.beginTime = CACurrentMediaTime() + (index == 0 ? 0 : 0.18)
                    drawOn.fillMode = .backwards
                    drawOn.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    line.add(drawOn, forKey: "draw")
                }
            }
        }
        if let text = labelText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let pill = makeLabel(text)
            let size = pill.bounds.size
            let topLeft: CGPoint
            if centred {
                topLeft = CGPoint(x: min(max(target.minX - size.width / 2, 8), max(8, screen.width - size.width - 8)),
                                  y: min(max(target.minY - size.height / 2, 8), max(8, screen.height - size.height - 8)))
            } else {
                let p = OverlayGeometry.labelOrigin(size: Point(x: size.width, y: size.height),
                                                    target: Rect(x: target.minX, y: target.minY, width: target.width, height: target.height),
                                                    screen: Rect(x: 0, y: 0, width: screen.width, height: screen.height))
                topLeft = CGPoint(x: p.x, y: p.y)
            }
            pill.frame = CGRect(origin: CGPoint(x: topLeft.x.rounded(), y: topLeft.y.rounded()), size: size)
            group.addSublayer(pill)
            if animated {
                let fade = Self.fadeIn(0.18)
                fade.beginTime = CACurrentMediaTime() + 0.12
                fade.fillMode = .backwards
                pill.add(fade, forKey: "in")
            }
        }
        shapes.addSublayer(group)
    }

    private static func fadeIn(_ duration: CFTimeInterval) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0
        a.toValue = 1
        a.duration = duration
        return a
    }

    /// Dark rounded pill with white text and a thin accent rim: legible on any background.
    private func makeLabel(_ text: String) -> CALayer {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let shown = CommandDescriber.truncate(text, 64)
        let attributed = NSAttributedString(string: shown, attributes: [.font: font, .foregroundColor: NSColor.white])
        let textSize = attributed.size()
        let padX: CGFloat = 12, height: CGFloat = 28
        let size = CGSize(width: ceil(textSize.width) + padX * 2, height: height)

        let pill = CALayer()
        pill.bounds = CGRect(origin: .zero, size: size)
        pill.anchorPoint = .zero
        pill.cornerRadius = height / 2
        pill.cornerCurve = .continuous
        pill.backgroundColor = NSColor(white: 0.08, alpha: 0.88).cgColor
        pill.borderColor = Theme.overlayAccent.cgColor
        pill.borderWidth = 1.5
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.35
        pill.shadowRadius = 6
        pill.shadowOffset = CGSize(width: 0, height: 2)

        let label = CATextLayer()
        label.string = attributed
        label.contentsScale = scale
        label.alignmentMode = .center
        label.frame = CGRect(x: padX, y: ((height - ceil(textSize.height)) / 2).rounded(), width: ceil(textSize.width), height: ceil(textSize.height))
        pill.addSublayer(label)
        return pill
    }

    // MARK: Agent cursor

    private func buildCursor() {
        cursor.bounds = CGRect(x: 0, y: 0, width: 72, height: 72)
        cursor.opacity = 0

        cursorHalo.type = .radial
        cursorHalo.frame = cursor.bounds
        cursorHalo.startPoint = CGPoint(x: 0.5, y: 0.5)
        cursorHalo.endPoint = CGPoint(x: 1, y: 1)
        let c = Theme.overlayAccent
        cursorHalo.colors = [c.withAlphaComponent(0.55).cgColor, c.withAlphaComponent(0.22).cgColor, c.withAlphaComponent(0).cgColor]
        cursorHalo.locations = [0, 0.45, 1]
        cursor.addSublayer(cursorHalo)

        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: 36 - 11, y: 36 - 11, width: 22, height: 22), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
        ring.lineWidth = 2
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOpacity = 0.45
        ring.shadowRadius = 2
        ring.shadowOffset = .zero
        cursor.addSublayer(ring)

        let inner = CAShapeLayer()
        inner.path = CGPath(ellipseIn: CGRect(x: 36 - 8.5, y: 36 - 8.5, width: 17, height: 17), transform: nil)
        inner.fillColor = nil
        inner.strokeColor = c.cgColor
        inner.lineWidth = 3
        cursor.addSublayer(inner)

        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 0.86
        pulse.toValue = 1.08
        pulse.duration = 0.9
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        cursorHalo.add(pulse, forKey: "pulse")
    }

    func moveCursor(to point: Point, duration: CFTimeInterval, clicks: Int, dragTo: Point?, speed: Double) {
        let target = local(point)
        let from = cursor.presentation()?.position ?? cursor.position
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursor.position = target
        if !cursorVisible {
            cursorVisible = true
            cursor.opacity = 1
            cursor.add(Self.fadeIn(0.18), forKey: "in")
        } else if duration > 0 {
            let glide = CABasicAnimation(keyPath: "position")
            glide.fromValue = from
            glide.toValue = target
            glide.duration = duration
            glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.2, 1.0)
            cursor.add(glide, forKey: "glide")
        }
        CATransaction.commit()

        for i in 0..<min(clicks, 3) {
            ripple(at: target, delay: duration + Double(i) * 0.13)
        }
        if let dragTo {
            let end = local(dragTo)
            let drag = CABasicAnimation(keyPath: "position")
            drag.fromValue = target
            drag.toValue = end
            drag.duration = 0.5 / max(0.25, speed)
            drag.beginTime = CACurrentMediaTime() + duration + 0.05
            drag.fillMode = .backwards
            drag.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cursor.position = end
            CATransaction.commit()
            cursor.add(drag, forKey: "drag")
        }
    }

    private func ripple(at point: CGPoint, delay: CFTimeInterval) {
        let ring = CAShapeLayer()
        ring.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        ring.position = point
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 2, dy: 2), transform: nil)
        ring.fillColor = Theme.overlayAccent.withAlphaComponent(0.18).cgColor
        ring.strokeColor = Theme.overlayAccent.cgColor
        ring.lineWidth = 2.5
        ring.opacity = 0
        content.insertSublayer(ring, below: cursor)

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.35
        grow.toValue = 1.9
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.95, 0]
        fade.keyTimes = [0, 0.15, 1]
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.48
        group.beginTime = CACurrentMediaTime() + delay
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "ripple")
        CATransaction.commit()
    }

    func hideCursor() {
        guard cursorVisible else { return }
        cursorVisible = false
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = cursor.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.3
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursor.opacity = 0
        CATransaction.commit()
        cursor.add(fade, forKey: "out")
    }
}
