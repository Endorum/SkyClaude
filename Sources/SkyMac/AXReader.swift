import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import SkyCore

// MARK: - Small AX helpers

func axAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}
func axString(_ v: CFTypeRef?) -> String? {
    guard let v else { return nil }
    if CFGetTypeID(v) == CFStringGetTypeID() { return (v as! CFString) as String }
    if CFGetTypeID(v) == CFBooleanGetTypeID() { return CFBooleanGetValue((v as! CFBoolean)) ? "1" : "0" }
    if CFGetTypeID(v) == CFNumberGetTypeID() { return (v as! NSNumber).stringValue }
    if CFGetTypeID(v) == CFAttributedStringGetTypeID() { return (v as! NSAttributedString).string }
    return nil
}
func axBool(_ v: CFTypeRef?) -> Bool? {
    guard let v else { return nil }
    if CFGetTypeID(v) == CFBooleanGetTypeID() { return CFBooleanGetValue((v as! CFBoolean)) }
    if CFGetTypeID(v) == CFNumberGetTypeID() { return (v as! NSNumber).boolValue }
    return nil
}
func axElement(_ v: CFTypeRef?) -> AXUIElement? {
    guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
func axElements(_ v: CFTypeRef?) -> [AXUIElement] {
    guard let v, CFGetTypeID(v) == CFArrayGetTypeID() else { return [] }
    return (v as! [AnyObject]).compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
}
func axPoint(_ v: CFTypeRef?) -> CGPoint? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}
func axSize(_ v: CFTypeRef?) -> CGSize? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}
func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let p = axPoint(axAttr(el, kAXPositionAttribute)), let s = axSize(axAttr(el, kAXSizeAttribute)) else { return nil }
    let frame = CGRect(origin: p, size: s)
    return frame.isUsable ? frame : nil            // apps do report NaN / infinite geometry now and then
}

/// The application that currently has keyboard focus (fresh even without a running run loop).
func frontmostApplication() -> NSRunningApplication? {
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys, 0.15)
    if let app = axElement(axAttr(sys, kAXFocusedApplicationAttribute)) {
        var pid: pid_t = 0
        if AXUIElementGetPid(app, &pid) == .success, let running = NSRunningApplication(processIdentifier: pid) {
            return running
        }
    }
    return NSWorkspace.shared.frontmostApplication
}

/// Live facts for safety checks that must not wait for the next `observe`.
public enum FrontApp {
    /// The application with keyboard focus (asked through accessibility, so it is fresh on any thread).
    public static func current() -> NSRunningApplication? { frontmostApplication() }
    public static var bundleID: String { frontmostApplication()?.bundleIdentifier ?? "" }
    public static var name: String { frontmostApplication()?.localizedName ?? "" }
}

public enum SecureInput {
    /// True while Secure Event Input is on or the focused element is a password field.
    public static func isActive() -> Bool {
        if IsSecureEventInputEnabled() { return true }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        guard let focused = axElement(axAttr(sys, kAXFocusedUIElementAttribute)) else { return false }
        return (axString(axAttr(focused, kAXSubroleAttribute)) ?? "") == "AXSecureTextField"
    }
}

private struct ElementKey: Hashable {
    let el: AXUIElement
    static func == (a: ElementKey, b: ElementKey) -> Bool { CFEqual(a.el, b.el) }
    func hash(into h: inout Hasher) { h.combine(CFHash(el)) }
}

/// Reads a compact outline of the interactive elements of the frontmost app's focused window
/// (plus open menus, sheets and popovers).
final class AXReader: @unchecked Sendable {
    struct Snapshot {
        var appName = ""
        var bundleID = ""
        var pid: pid_t = 0
        var windowTitle = ""
        var elements: [AXElementInfo] = []
        var focusedSecure = false
        var truncated = false
    }

    static let maxElements = 150
    static let maxDepth = 25
    static let budget = 0.3
    static let messagingTimeout: Float = 0.15

    private let lock = Gate()
    private var handles: [Int: AXUIElement] = [:]
    private var handlesPID: pid_t = 0
    private var handlesApp = ""

    func handle(_ id: Int) -> AXUIElement? { lock.lock(); defer { lock.unlock() }; return handles[id] }
    /// The app the current id table was read from (pid 0 before the first snapshot).
    var snapshotOwner: (pid: pid_t, name: String) { lock.lock(); defer { lock.unlock() }; return (handlesPID, handlesApp) }

    static let roleNames: [String: String] = [
        "AXButton": "button", "AXTextField": "textfield", "AXTextArea": "textarea", "AXCheckBox": "checkbox",
        "AXRadioButton": "radio", "AXPopUpButton": "popup", "AXMenuButton": "popup", "AXMenuItem": "menuitem",
        "AXMenuBarItem": "menuitem", "AXLink": "link", "AXSlider": "slider", "AXRow": "row", "AXCell": "cell",
        "AXComboBox": "combobox", "AXDisclosureTriangle": "button", "AXSearchField": "textfield",
        "AXStaticText": "statictext", "AXTab": "tab", "AXSwitch": "checkbox", "AXToggle": "checkbox",
        "AXIncrementor": "slider", "AXColorWell": "button", "AXSegment": "button",
    ]
    /// Roles whose children are never listed separately.
    private static let leafRoles: Set<String> = ["AXTextField", "AXTextArea", "AXCheckBox", "AXSlider", "AXStaticText",
                                                 "AXSearchField", "AXScrollBar", "AXImage", "AXSwitch"]
    private static let attrNames: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, kAXChildrenAttribute,
        kAXPlaceholderValueAttribute, kAXHelpAttribute, kAXTitleUIElementAttribute, kAXSelectedAttribute,
    ]

    private struct Raw {
        var role: String, title: String, value: String?, frame: CGRect
        var enabled: Bool, focused: Bool, secure: Bool
        var el: AXUIElement
    }
    private struct Attrs {
        var v: [CFTypeRef?]
        var role: String { axString(v[0]) ?? "" }
        var subrole: String { axString(v[1]) ?? "" }
        var frame: CGRect? {
            guard let p = axPoint(v[5]), let s = axSize(v[6]) else { return nil }
            let frame = CGRect(origin: p, size: s)
            return frame.isUsable ? frame : nil
        }
    }

    private func fetch(_ el: AXUIElement) -> Attrs? {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, AXReader.attrNames as CFArray, [], &out) == .success,
              let arr = out as? [AnyObject], arr.count == AXReader.attrNames.count else { return nil }
        let vals: [CFTypeRef?] = arr.map { item in
            if CFGetTypeID(item) == AXValueGetTypeID(), AXValueGetType(item as! AXValue) == .axError { return nil }
            if item is NSNull { return nil }
            return item
        }
        return Attrs(v: vals)
    }

    private final class Walk {
        var raws: [Raw] = []
        var visited = Set<ElementKey>()
        var deadline = 0.0
        var screen = CGRect.zero
        var truncated = false
        var actionChecks = 0
        var expired: Bool {
            if truncated { return true }
            if raws.count >= AXReader.maxElements || ProcessInfo.processInfo.systemUptime > deadline { truncated = true }
            return truncated
        }
    }

    private static func clean(_ s: String?, _ limit: Int) -> String {
        guard let s else { return "" }
        let flat = flattenedForDisplay(s)
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }

    /// Depth-first walk. `sink` is the index of an ancestor (row, link, …) that collects descendant text as its title.
    private func walk(_ el: AXUIElement, depth: Int, clip: CGRect, sink: Int?, inRow: Bool, _ w: Walk) {
        if depth > AXReader.maxDepth || w.expired { return }
        guard w.visited.insert(ElementKey(el: el)).inserted, let a = fetch(el) else { return }
        let role = a.role, subrole = a.subrole
        let frame = a.frame
        let hasFrame = frame.map { $0.width >= 1 && $0.height >= 1 } ?? false
        let floating = role == "AXMenu" || role == "AXSheet" || role == "AXPopover"
        let localClip = floating ? w.screen : clip
        let visible = hasFrame ? frame!.intersection(localClip) : .null
        if hasFrame && (visible.isNull || visible.width < 4 || visible.height < 4) { return }   // off-window / scrolled out

        var nextSink = sink
        var nextInRow = inRow
        var short = AXReader.roleNames[role]
        if role == "AXRadioButton", subrole == "AXTabButton" { short = "tab" }
        if role == "AXCell", inRow { short = nil }
        let secure = subrole == "AXSecureTextField"

        // An open context menu is a child AXMenu of the element it belongs to — even of "leaf" elements.
        func walkOpenMenus() {
            for c in axElements(a.v[9]).prefix(8) where (axString(axAttr(c, kAXRoleAttribute)) ?? "") == "AXMenu" {
                walk(c, depth: depth + 1, clip: w.screen, sink: nil, inRow: false, w)
            }
        }

        if role == "AXStaticText" {
            walkOpenMenus()
            let text = AXReader.clean(axString(a.v[4]) ?? axString(a.v[2]), 60)
            if let s = sink {
                if !text.isEmpty, w.raws[s].title.count < 60 {
                    w.raws[s].title = AXReader.clean(w.raws[s].title.isEmpty ? text : w.raws[s].title + " " + text, 60)
                }
                return
            }
            // Free-standing text is listed only when it is clickable (label-like control).
            guard !text.isEmpty, hasFrame, w.actionChecks < 25 else { return }
            w.actionChecks += 1
            var names: CFArray?
            guard AXUIElementCopyActionNames(el, &names) == .success,
                  let list = names as? [String], list.contains(kAXPressAction) else { return }
            w.raws.append(Raw(role: "statictext", title: text, value: nil, frame: visible,
                              enabled: axBool(a.v[7]) ?? true, focused: false, secure: false, el: el))
            return
        }

        // A text field inside a row is the row's (editable) label: fold it into the row unless it is being edited.
        if role == "AXTextField", let s = sink, inRow, !secure, !(axBool(a.v[8]) ?? false) {
            let text = AXReader.clean(axString(a.v[4]), 60)
            if !text.isEmpty, w.raws[s].title.count < 60 {
                w.raws[s].title = AXReader.clean(w.raws[s].title.isEmpty ? text : w.raws[s].title + " " + text, 60)
            }
            return
        }

        if let short, hasFrame {
            let windowButtons = ["AXCloseButton": "close window", "AXMinimizeButton": "minimize window",
                                 "AXZoomButton": "zoom window", "AXFullScreenButton": "full screen"]
            var title = windowButtons[subrole] ?? axString(a.v[2]) ?? ""
            if title.isEmpty { title = axString(a.v[3]) ?? "" }
            if title.isEmpty { title = axString(a.v[10]) ?? "" }
            if title.isEmpty { title = axString(a.v[11]) ?? "" }
            if title.isEmpty, let t = axElement(a.v[12]) {
                title = axString(axAttr(t, kAXTitleAttribute)) ?? ""
                if title.isEmpty { title = axString(axAttr(t, kAXValueAttribute)) ?? "" }
            }
            var value: String? = nil
            if !secure, let raw = axString(a.v[4]), !raw.isEmpty { value = AXReader.clean(raw, 80) }
            if short == "menuitem" || short == "row" || short == "cell" || short == "button" || short == "link" { value = nil }
            w.raws.append(Raw(role: short, title: AXReader.clean(title, 60), value: value, frame: visible,
                              enabled: axBool(a.v[7]) ?? true, focused: axBool(a.v[8]) ?? false, secure: secure, el: el))
            if title.isEmpty, ["row", "cell", "link", "button", "menuitem", "tab", "radio"].contains(short) {
                nextSink = w.raws.count - 1
            } else {
                nextSink = nil
            }
            if short == "row" { nextInRow = true }
        }
        if AXReader.leafRoles.contains(role) { walkOpenMenus(); return }
        if (short == "button" || short == "link" || short == "tab" || short == "radio"), nextSink == nil {
            walkOpenMenus(); return
        }

        var children = axElements(a.v[9])
        if role == "AXTable" || role == "AXOutline" || role == "AXList" {
            let rows = axElements(axAttr(el, kAXVisibleRowsAttribute))
            if !rows.isEmpty {
                // Only the visible rows (never thousands of off-screen ones), plus the header if there is one.
                children = rows + [axElement(axAttr(el, kAXHeaderAttribute))].compactMap { $0 }
            }
        }
        let childClip = (role == "AXScrollArea" || role == "AXTable" || role == "AXOutline" || role == "AXList") && hasFrame
            ? visible : localClip
        for c in children {
            if w.expired { return }
            walk(c, depth: depth + 1, clip: childClip, sink: nextSink, inRow: nextInRow, w)
        }
    }

    func snapshot() -> Snapshot {
        var snap = Snapshot()
        guard let running = frontmostApplication() else { return snap }
        snap.appName = flattenedForDisplay(running.localizedName ?? "")
        snap.bundleID = running.bundleIdentifier ?? ""
        snap.pid = running.processIdentifier
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, AXReader.messagingTimeout)

        let w = Walk()
        w.deadline = ProcessInfo.processInfo.systemUptime + AXReader.budget
        w.screen = CGDisplayBounds(CGMainDisplayID())

        let window = axElement(axAttr(app, kAXFocusedWindowAttribute))
            ?? axElement(axAttr(app, kAXMainWindowAttribute))
            ?? axElements(axAttr(app, kAXWindowsAttribute)).first
        if let window {
            snap.windowTitle = flattenedForDisplay(axString(axAttr(window, kAXTitleAttribute)) ?? "")
            let clip = (axFrame(window) ?? w.screen).intersection(w.screen)
            if !clip.isNull { walk(window, depth: 0, clip: clip, sink: nil, inRow: false, w) }
        }

        // Focused element: secure-field detection, and context menus that hang off the focused element.
        if let focused = axElement(axAttr(app, kAXFocusedUIElementAttribute)) {
            if (axString(axAttr(focused, kAXSubroleAttribute)) ?? "") == "AXSecureTextField" { snap.focusedSecure = true }
            var top: AXUIElement? = nil
            var cur: AXUIElement? = focused
            var hops = 0
            while let c = cur, hops < 6 {
                let r = axString(axAttr(c, kAXRoleAttribute)) ?? ""
                guard r == "AXMenu" || r == "AXMenuItem" else { break }
                if r == "AXMenu" { top = c }
                cur = axElement(axAttr(c, kAXParentAttribute)); hops += 1
            }
            if let top { walk(top, depth: 0, clip: w.screen, sink: nil, inRow: false, w) }
        }

        // Menu bar: when a menu is open, list the bar items and the open menu.
        if !w.expired, let bar = axElement(axAttr(app, kAXMenuBarAttribute)) {
            let items = axElements(axAttr(bar, kAXChildrenAttribute))
            let open = items.filter { axBool(axAttr($0, kAXSelectedAttribute)) ?? false }
            if !open.isEmpty {
                for item in items where !w.expired {
                    let isOpen = open.contains { CFEqual($0, item) }
                    guard let a = fetch(item), let f = a.frame, f.width >= 1 else { continue }
                    // A menu bar on another display does not intersect the main screen: CGRect.null (origin +∞).
                    let visible = f.intersection(w.screen)
                    guard visible.isUsable, visible.width >= 1, visible.height >= 1 else { continue }
                    w.visited.insert(ElementKey(el: item))
                    w.raws.append(Raw(role: "menuitem", title: AXReader.clean(axString(a.v[2]), 60), value: nil,
                                      frame: visible, enabled: axBool(a.v[7]) ?? true,
                                      focused: false, secure: false, el: item))
                    if isOpen {
                        for c in axElements(a.v[9]) { walk(c, depth: 1, clip: w.screen, sink: nil, inRow: false, w) }
                    }
                }
            }
        }

        // Reading order: top-to-bottom in ~10 pt bands, then left-to-right.
        let sorted = w.raws.filter { $0.frame.isUsable && !($0.role == "menuitem" && $0.title.isEmpty) }.sorted { a, b in
            let ya = (a.frame.minY / 10).rounded(.down), yb = (b.frame.minY / 10).rounded(.down)
            if ya != yb { return ya < yb }
            if a.frame.minX != b.frame.minX { return a.frame.minX < b.frame.minX }
            return a.frame.minY < b.frame.minY
        }
        var map: [Int: AXUIElement] = [:]
        for (i, r) in sorted.prefix(AXReader.maxElements).enumerated() {
            let id = i + 1
            map[id] = r.el
            snap.elements.append(AXElementInfo(
                id: id, role: r.role, title: r.title, value: r.value,
                frame: Rect(x: Double(r.frame.minX).rounded(), y: Double(r.frame.minY).rounded(),
                            width: Double(r.frame.width).rounded(), height: Double(r.frame.height).rounded()),
                enabled: r.enabled, focused: r.focused, secure: r.secure))
            if r.secure && r.focused { snap.focusedSecure = true }
        }
        snap.truncated = w.truncated
        lock.lock(); handles = map; handlesPID = snap.pid; handlesApp = snap.appName; lock.unlock()
        return snap
    }
}
