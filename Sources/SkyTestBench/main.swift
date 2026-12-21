// SkyTestBench — deterministic AppKit target for SkyClaude integration and end-to-end tests.
// Every UI event is appended as one JSON line to --log, and the full state (including the
// screen frames of all controls, top-left-origin points) is rewritten to --state on each change.
import AppKit

// MARK: - Arguments

func argValue(_ name: String) -> String? {
    let a = CommandLine.arguments
    if let i = a.firstIndex(of: name), i + 1 < a.count { return a[i + 1] }
    return nil
}
func argDouble(_ name: String, _ fallback: Double) -> Double { argValue(name).flatMap(Double.init) ?? fallback }

let benchDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/SkyClaude/testbench")
let logPath = argValue("--log") ?? benchDir.appendingPathComponent("events.jsonl").path
let statePath = argValue("--state") ?? benchDir.appendingPathComponent("state.json").path
let winX = argDouble("--x", 120), winY = argDouble("--y", 120)
let winW = argDouble("--w", 760), winH = argDouble("--h", 560)
let quitAfter = argValue("--quit-after").flatMap(Double.init)

// MARK: - Geometry helpers (AppKit bottom-left → top-left screen points)

func primaryHeight() -> CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
func topLeft(_ r: NSRect) -> [Double] {
    [Double(r.origin.x), Double(primaryHeight() - r.origin.y - r.height), Double(r.width), Double(r.height)]
}
func screenFrame(of view: NSView) -> [Double] {
    guard let w = view.window else { return [0, 0, 0, 0] }
    return topLeft(w.convertToScreen(view.convert(view.bounds, to: nil)))
}
func screenPoint(of event: NSEvent) -> [Double] {
    guard let w = event.window else { return [0, 0] }
    let p = w.convertPoint(toScreen: event.locationInWindow)
    return [Double(p.x).rounded(toPlaces: 1), Double(primaryHeight() - p.y).rounded(toPlaces: 1)]
}
extension Double {
    func rounded(toPlaces n: Int) -> Double { let m = pow(10.0, Double(n)); return (self * m).rounded() / m }
}

// MARK: - Event log

final class EventLog {
    private let handle: FileHandle?
    private(set) var count = 0
    init(path: String) {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: nil)   // truncate
        handle = FileHandle(forWritingAtPath: path)
    }
    func write(_ event: [String: Any]) {
        var e = event
        e["t"] = (Date().timeIntervalSince1970 * 1000).rounded() / 1000
        guard let data = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys]) else { return }
        handle?.write(data)
        handle?.write(Data([0x0A]))
        count += 1
    }
}

// MARK: - Views

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Records mouse down/drag/up paths.
final class DropZoneView: NSView {
    var onDrag: ((_ from: [Double], _ to: [Double], _ points: Int) -> Void)?
    private var start: [Double]?
    private var path: [NSPoint] = []
    private var samples = 0
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 1.0, green: 0.55, blue: 0.0, alpha: 1).setFill()
        bounds.fill()
        ("Drop zone" as NSString).draw(at: NSPoint(x: 8, y: 6), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
        guard path.count > 1 else { return }
        let p = NSBezierPath()
        p.move(to: path[0])
        path.dropFirst().forEach { p.line(to: $0) }
        NSColor.black.setStroke()
        p.lineWidth = 2
        p.stroke()
    }
    override func mouseDown(with event: NSEvent) {
        start = screenPoint(of: event)
        path = [convert(event.locationInWindow, from: nil)]
        samples = 0
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        path.append(convert(event.locationInWindow, from: nil))
        samples += 1
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let s = start else { return }
        start = nil
        path.append(convert(event.locationInWindow, from: nil))
        needsDisplay = true
        onDrag?(s, screenPoint(of: event), samples)
    }
}

/// Records clicks (count, button) and, once clicked, every key it receives as first responder.
final class ClickPadView: NSView {
    var onClick: ((_ count: Int, _ button: String, _ at: [Double]) -> Void)?
    var onKey: ((String) -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.0, green: 0.6, blue: 0.6, alpha: 1).setFill()
        bounds.fill()
        ("Click pad" as NSString).draw(at: NSPoint(x: 8, y: 6), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black])
        if window?.firstResponder === self {
            NSColor.white.setStroke()
            let p = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2)); p.lineWidth = 2; p.stroke()
        }
    }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onClick?(event.clickCount, "left", screenPoint(of: event))
    }
    override func rightMouseDown(with event: NSEvent) {
        onClick?(event.clickCount, "right", screenPoint(of: event))
    }
    override func keyDown(with event: NSEvent) {
        if event.isARepeat { return }
        onKey?(ClickPadView.describe(event))
    }
    static let named: [UInt16: String] = [
        36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 117: "forwarddelete", 53: "esc",
        126: "up", 125: "down", 123: "left", 124: "right", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10",
        103: "f11", 111: "f12",
    ]
    static func describe(_ event: NSEvent) -> String {
        var parts: [String] = []
        let m = event.modifierFlags
        if m.contains(.control) { parts.append("ctrl") }
        if m.contains(.option) { parts.append("opt") }
        if m.contains(.shift) { parts.append("shift") }
        if m.contains(.command) { parts.append("cmd") }
        if let n = named[event.keyCode] { parts.append(n) }
        else { parts.append((event.charactersIgnoringModifiers ?? "?").lowercased()) }
        return parts.joined(separator: "+")
    }
}

// MARK: - App

final class Bench: NSObject, NSApplicationDelegate, NSTextFieldDelegate, NSTextViewDelegate,
                   NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    let log = EventLog(path: logPath)
    var window: NSWindow!
    var buttons: [String: NSButton] = [:]
    var counts: [String: Int] = ["Apple": 0, "Banana": 0, "Cherry": 0]
    let nameField = NSTextField()
    let passwordField = NSSecureTextField()
    let notesView = NSTextView()
    let notesScroll = NSScrollView()
    let checkbox = NSButton(checkboxWithTitle: "Subscribe", target: nil, action: nil)
    let popup = NSPopUpButton()
    let table = NSTableView()
    let tableScroll = NSScrollView()
    let dropZone = DropZoneView()
    let clickPad = ClickPadView()
    let status = NSTextField(labelWithString: "ready")
    var lastName = "", lastNotes = "", lastPassword = ""
    var lastFirstVisible = 1
    var lastStateData = Data()
    var lastEvent: [String: Any] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.poll() }
        if let q = quitAfter {
            Timer.scheduledTimer(withTimeInterval: q, repeats: false) { _ in NSApp.terminate(nil) }
        }
        emit(["event": "launched", "pid": Int(ProcessInfo.processInfo.processIdentifier)])
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidBecomeActive(_ notification: Notification) { writeState() }
    func applicationDidResignActive(_ notification: Notification) { writeState() }
    func windowDidMove(_ notification: Notification) { writeState() }

    // MARK: construction

    func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(); let menu = NSMenu(title: title)
            items.forEach { menu.addItem($0) }
            item.submenu = menu; main.addItem(item)
        }
        func mi(_ title: String, _ sel: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = target
            return i
        }
        add("SkyTestBench", [mi("Quit SkyTestBench", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [
            mi("Cut", #selector(NSText.cut(_:)), "x"), mi("Copy", #selector(NSText.copy(_:)), "c"),
            mi("Paste", #selector(NSText.paste(_:)), "v"), mi("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("Bench", [
            mi("Command K", #selector(menuKey(_:)), "k", target: self),
            mi("Command Shift L", #selector(menuKey(_:)), "l", [.command, .shift], target: self),
            // Layout probes: the key equivalent is a CHARACTER, so these fire only when the
            // synthesized key produces that character on the active keyboard layout.
            mi("Command Z", #selector(menuKey(_:)), "z", target: self),
            mi("Command Y", #selector(menuKey(_:)), "y", target: self),
            mi("Command Minus", #selector(menuKey(_:)), "-", target: self),
            mi("Command Slash", #selector(menuKey(_:)), "/", target: self),
        ])
        // AppKit would otherwise remap these to other physical keys on non-US layouts (⌘/ becomes ⌘ß on German).
        main.items.last?.submenu?.items.forEach { $0.allowsAutomaticKeyEquivalentLocalization = false }
        NSApp.mainMenu = main
    }

    @objc func menuKey(_ sender: NSMenuItem) {
        let names = ["Command K": "cmd+k", "Command Shift L": "cmd+shift+l", "Command Z": "cmd+z", "Command Y": "cmd+y", "Command Minus": "cmd+-", "Command Slash": "cmd+/"]
        let keys = names[sender.title] ?? sender.title
        emit(["event": "key", "keys": keys])
    }

    func buildWindow() {
        let frame = NSRect(x: winX, y: Double(primaryHeight()) - winY - winH, width: winW, height: winH)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "SkyTestBench"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setFrame(frame, display: true)
        let root = FlippedView(frame: window.contentLayoutRect)
        window.contentView = root

        var x = 16.0
        for name in ["Apple", "Banana", "Cherry"] {
            let b = NSButton(title: name, target: self, action: #selector(buttonClicked(_:)))
            b.bezelStyle = .rounded
            b.frame = NSRect(x: x, y: 14, width: 90, height: 32)
            b.setAccessibilityTitle(name)
            root.addSubview(b); buttons[name] = b
            x += 100
        }
        checkbox.target = self; checkbox.action = #selector(checkboxChanged(_:))
        checkbox.frame = NSRect(x: 330, y: 20, width: 110, height: 20)
        root.addSubview(checkbox)

        popup.addItems(withTitles: ["Mango", "Kiwi", "Plum"])
        popup.target = self; popup.action = #selector(popupChanged(_:))
        popup.frame = NSRect(x: 450, y: 16, width: 130, height: 28)
        popup.setAccessibilityLabel("Fruit")
        root.addSubview(popup)

        nameField.placeholderString = "Name"
        nameField.frame = NSRect(x: 16, y: 58, width: 260, height: 24)
        nameField.delegate = self
        nameField.setAccessibilityLabel("Name")
        root.addSubview(nameField)

        passwordField.placeholderString = "Password"
        passwordField.frame = NSRect(x: 296, y: 58, width: 200, height: 24)
        passwordField.delegate = self
        passwordField.setAccessibilityLabel("Password")
        root.addSubview(passwordField)

        notesScroll.frame = NSRect(x: 16, y: 96, width: 360, height: 110)
        notesScroll.hasVerticalScroller = true
        notesScroll.borderType = .bezelBorder
        notesView.frame = NSRect(x: 0, y: 0, width: 345, height: 110)
        notesView.minSize = NSSize(width: 0, height: 110)
        notesView.maxSize = NSSize(width: 1e7, height: 1e7)
        notesView.isVerticallyResizable = true
        notesView.autoresizingMask = [.width]
        notesView.isRichText = false
        notesView.isAutomaticQuoteSubstitutionEnabled = false
        notesView.isAutomaticDashSubstitutionEnabled = false
        notesView.isAutomaticTextReplacementEnabled = false
        notesView.isAutomaticSpellingCorrectionEnabled = false
        notesView.isAutomaticTextCompletionEnabled = false
        notesView.font = NSFont.systemFont(ofSize: 13)
        notesView.delegate = self
        notesView.setAccessibilityLabel("Notes")
        notesScroll.documentView = notesView
        root.addSubview(notesScroll)

        tableScroll.frame = NSRect(x: 392, y: 96, width: 352, height: 344)
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        col.width = 320
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 20
        table.dataSource = self; table.delegate = self
        table.setAccessibilityLabel("List")
        tableScroll.documentView = table
        root.addSubview(tableScroll)
        tableScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(tableScrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: tableScroll.contentView)

        dropZone.frame = NSRect(x: 16, y: 220, width: 220, height: 220)
        dropZone.setAccessibilityElement(true)
        dropZone.setAccessibilityRole(.group)
        dropZone.setAccessibilityLabel("Drop zone")
        dropZone.onDrag = { [weak self] from, to, n in self?.emit(["event": "drag", "from": from, "to": to, "points": n]) }
        root.addSubview(dropZone)

        clickPad.frame = NSRect(x: 252, y: 220, width: 124, height: 220)
        clickPad.setAccessibilityElement(true)
        clickPad.setAccessibilityRole(.group)
        clickPad.setAccessibilityLabel("Click pad")
        clickPad.onClick = { [weak self] count, button, at in
            self?.emit(["event": "click", "pad": true, "count": count, "button": button, "at": at])
        }
        clickPad.onKey = { [weak self] keys in self?.emit(["event": "key", "keys": keys, "pad": true]) }
        root.addSubview(clickPad)

        status.frame = NSRect(x: 16, y: 452, width: 728, height: 20)
        status.lineBreakMode = .byTruncatingTail
        status.setAccessibilityLabel("Status")
        let context = NSMenu(title: "Status")
        for title in ["Reset status", "Stamp status"] {
            let item = NSMenuItem(title: title, action: #selector(contextChosen(_:)), keyEquivalent: "")
            item.target = self
            context.addItem(item)
        }
        status.menu = context
        root.addSubview(status)
        window.makeFirstResponder(nil)
    }

    // MARK: events

    func emit(_ event: [String: Any]) {
        log.write(event)
        lastEvent = event
        let text = event.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        status.stringValue = "#\(log.count) \(text)"
        writeState()
    }

    @objc func contextChosen(_ sender: NSMenuItem) { emit(["event": "context", "item": sender.title]) }
    @objc func buttonClicked(_ sender: NSButton) {
        counts[sender.title, default: 0] += 1
        emit(["event": "button", "name": sender.title])
    }
    @objc func checkboxChanged(_ sender: NSButton) { emit(["event": "checkbox", "on": sender.state == .on]) }
    @objc func popupChanged(_ sender: NSPopUpButton) { emit(["event": "popup", "value": sender.titleOfSelectedItem ?? ""]) }

    func controlTextDidChange(_ obj: Notification) { checkText() }
    func textDidChange(_ notification: Notification) { checkText() }

    /// Logs text events for any field whose value differs from the last logged value
    /// (covers edits that arrive without a delegate callback, e.g. accessibility value sets).
    func checkText() {
        let name = nameField.stringValue, notes = notesView.string, pw = passwordField.stringValue
        if name != lastName { lastName = name; emit(["event": "text", "field": "Name", "value": name]) }
        if notes != lastNotes { lastNotes = notes; emit(["event": "text", "field": "Notes", "value": notes]) }
        if pw != lastPassword { lastPassword = pw; emit(["event": "text", "field": "Password", "length": pw.count]) }
    }

    func firstVisibleRow() -> Int {
        let r = table.rows(in: table.visibleRect)
        return r.length > 0 ? r.location + 1 : 1
    }
    @objc func tableScrolled(_ n: Notification) {
        let first = firstVisibleRow()
        if first != lastFirstVisible {
            lastFirstVisible = first
            emit(["event": "scroll", "firstVisibleRow": first])
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { 60 }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 320, height: 20))
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.frame = NSRect(x: 4, y: 2, width: 300, height: 16)
            label.autoresizingMask = [.width]
            cell.addSubview(label); cell.textField = label
        }
        cell.textField?.stringValue = "Row \(row + 1)"
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        emit(["event": "row", "selected": table.selectedRow + 1])
    }

    // MARK: state

    func poll() {
        checkText()
        writeState()
    }

    func focusedName() -> String {
        guard let fr = window.firstResponder else { return "" }
        if fr === clickPad { return "ClickPad" }
        if fr === notesView { return "Notes" }
        if fr === table { return "List" }
        if let tv = fr as? NSTextView, let d = tv.delegate as? NSView {
            if d === nameField { return "Name" }
            if d === passwordField { return "Password" }
        }
        return ""
    }

    func writeState() {
        guard window != nil else { return }
        var frames: [String: [Double]] = [
            "window": topLeft(window.frame),
            "Name": screenFrame(of: nameField), "Password": screenFrame(of: passwordField),
            "Notes": screenFrame(of: notesScroll), "Subscribe": screenFrame(of: checkbox),
            "Fruit": screenFrame(of: popup), "List": screenFrame(of: tableScroll),
            "DropZone": screenFrame(of: dropZone), "ClickPad": screenFrame(of: clickPad),
            "Status": screenFrame(of: status),
        ]
        for (name, b) in buttons { frames[name] = screenFrame(of: b) }
        var rows: [String: [Double]] = [:]
        let visible = table.visibleRect
        let range = table.rows(in: visible)
        if range.length > 0 {
            for r in range.location..<(range.location + range.length) {
                let rect = table.rect(ofRow: r).intersection(visible)
                if rect.height >= 10, let w = table.window {
                    rows[String(r + 1)] = topLeft(w.convertToScreen(table.convert(rect, to: nil)))
                }
            }
        }
        let state: [String: Any] = [
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
            "active": NSApp.isActive,
            "name": nameField.stringValue, "notes": notesView.string, "password": passwordField.stringValue,
            "subscribe": checkbox.state == .on, "fruit": popup.titleOfSelectedItem ?? "",
            "selectedRow": table.selectedRow + 1, "firstVisibleRow": firstVisibleRow(),
            "counts": counts, "focused": focusedName(), "events": log.count,
            "frames": frames, "rows": rows,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .prettyPrinted]),
              data != lastStateData else { return }
        lastStateData = data
        try? data.write(to: URL(fileURLWithPath: statePath), options: .atomic)
    }
}

try? FileManager.default.createDirectory(at: URL(fileURLWithPath: statePath).deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let bench = Bench()
app.delegate = bench
app.run()
