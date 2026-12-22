import AppKit
import Carbon.HIToolbox
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import SkyCore
import VideoToolbox

/// Where the time of the last `observe` went, in milliseconds.
public struct ObserveTimings: Sendable {
    public var frameMs = 0.0     // fetching the latest frame (includes stream start on first use)
    public var jpegMs = 0.0      // JPEG encoding
    public var axMs = 0.0        // accessibility outline
    public var elementCount = 0
    public var axTruncated = false
}

public struct PerceiverError: Error, CustomStringConvertible, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Continuous screen perception: a ~10 fps ScreenCaptureKit stream of the main display at point
/// resolution (own windows excluded), a coarse fingerprint for change detection, and the AX outline.
public final class ScreenPerceiver: NSObject, Perceiver, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Fingerprint grid; a cell covers ~46×48 pt on a 1470×956 display.
    public static let gridWidth = 32, gridHeight = 20
    /// A cell's mean luminance (0…255) must move by at least this much to count as a change.
    /// A blinking caret or a clock digit moves a cell by ~2–4; a button highlight or a new window by far more.
    public var changeThreshold = 6

    private let lock = Gate()
    private let queue = DispatchQueue(label: "skyclaude.capture", qos: .userInitiated)
    private let ax = AXReader()
    private var stream: SCStream?
    private var startTask: Task<Void, Error>?
    private var filter: SCContentFilter?
    private var excludesSelf = false
    private var lastExclusionCheck = 0.0
    private var streamDelivers = false

    private var latestBuffer: CVPixelBuffer?
    private var latestImage: CGImage?
    private var latestTime = Date.distantPast
    private var lastActionTime = Date.distantPast
    private var reference: [UInt8]?          // fingerprint at the last detected change
    private var lastChangeUptime = 0.0
    private var changeSeq: UInt64 = 0
    private var frames = 0
    private var _timings = ObserveTimings()
    private var _lastChange: ChangeInfo?
    private var _frameLatency = 0.0
    private var usableStamps = 0, unusableStamps = 0
    private var excludedPIDs = Set<pid_t>()
    private var lastHiddenCheck = 0.0

    /// Apps whose windows are never captured, whether frontmost or not (the caller passes its credential-manager
    /// list; this class knows no policy).
    public let hiddenBundleIDs: Set<String>

    /// Stream frames with a usable / unusable presentation time so far (diagnostics).
    public var frameStampCounts: (usable: Int, unusable: Int) { lock.lock(); defer { lock.unlock() }; return (usableStamps, unusableStamps) }

    /// Seconds between capture and arrival of the most recent frame (diagnostics).
    public var lastFrameLatency: Double { lock.lock(); defer { lock.unlock() }; return _frameLatency }

    /// Where the most recent detected change was strongest (fractions of the screen) and how strong (0…255).
    public struct ChangeInfo: Sendable { public var x: Double, y: Double; public var magnitude: Int }
    public var lastChange: ChangeInfo? { lock.lock(); defer { lock.unlock() }; return _lastChange }

    public init(hiddenBundleIDs: Set<String> = []) {
        self.hiddenBundleIDs = hiddenBundleIDs
        super.init()
    }

    /// Number of complete frames received from the stream so far.
    public var frameCount: Int { lock.lock(); defer { lock.unlock() }; return frames }
    /// Timing split of the most recent `observe`.
    public var lastTimings: ObserveTimings { lock.lock(); defer { lock.unlock() }; return _timings }
    /// True when our own process is excluded from capture (it must own at least one window to be listed).
    public var isExcludingOwnWindows: Bool { lock.lock(); defer { lock.unlock() }; return excludesSelf }
    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return stream != nil }

    /// Main display size in points.
    public static var screenSize: CGSize { CGDisplayBounds(CGMainDisplayID()).size }

    // MARK: lifecycle

    public func start() async throws {
        lock.lock()
        let task: Task<Void, Error>
        if let t = startTask { task = t } else {
            task = Task { try await self.startStream() }
            startTask = task
        }
        lock.unlock()
        do { try await task.value } catch {
            lock.lock(); startTask = nil; lock.unlock()
            throw error
        }
    }

    public func stop() {
        lock.lock()
        let s = stream
        stream = nil; startTask = nil; streamDelivers = false
        lock.unlock()
        s?.stopCapture { _ in }
    }

    private func makeConfiguration() -> SCStreamConfiguration {
        let size = ScreenPerceiver.screenSize
        let config = SCStreamConfiguration()
        config.width = Int(size.width)            // POINT resolution: image pixel == screen point
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.queueDepth = 4
        config.captureResolution = .nominal
        config.colorSpaceName = CGColorSpace.sRGB
        return config
    }

    private func makeFilter() async throws -> (SCContentFilter, Bool, Set<pid_t>) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw PerceiverError("no display available for capture")
        }
        let own = content.applications.filter { $0.processID == getpid() }
        let hidden = content.applications.filter { hiddenBundleIDs.contains($0.bundleIdentifier) }
        return (SCContentFilter(display: display, excludingApplications: own + hidden, exceptingWindows: []), !own.isEmpty,
                Set(hidden.map(\.processID)))
    }

    private func startStream() async throws {
        let (filter, excludes, hidden) = try await makeFilter()
        let config = makeConfiguration()
        lock.lock(); self.filter = filter; excludesSelf = excludes; excludedPIDs = hidden
        lastExclusionCheck = ProcessInfo.processInfo.systemUptime; lock.unlock()
        do {
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await s.startCapture()
            lock.lock(); stream = s; lock.unlock()
        } catch {
            // Stream unavailable: one-shot capture keeps observe() working.
            try await captureOneShot()
            return
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while ProcessInfo.processInfo.systemUptime < deadline {
            if frameCount > 0 { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        try await captureOneShot()
    }

    /// Re-reads the shareable content so that windows our process created after `start()` are excluded.
    public func refreshExclusion() async {
        guard let (filter, excludes, hidden) = try? await makeFilter() else { return }
        lock.lock()
        let s = stream
        self.filter = filter; excludesSelf = excludes; excludedPIDs = hidden
        lastExclusionCheck = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        try? await s?.updateContentFilter(filter)
    }

    /// One-shot capture through `SCScreenshotManager`, independent of the stream (also the fallback path).
    public func screenshot() async throws -> Frame {
        try await captureOneShot()
        lock.lock(); let image = latestImage, buffer = latestBuffer, time = latestTime; lock.unlock()
        let size = ScreenPerceiver.screenSize
        guard let jpeg = JPEGEncoder.encode(buffer: image == nil ? buffer : nil, image: image,
                                            width: Int(size.width), height: Int(size.height)) else {
            throw PerceiverError("no screen frame available")
        }
        return Frame(jpeg: jpeg, width: Int(size.width), height: Int(size.height), timestamp: time)
    }

    private func captureOneShot() async throws {
        lock.lock(); var f = filter; lock.unlock()
        if f == nil {
            let made = try await makeFilter()
            f = made.0
            lock.lock(); filter = f; excludedPIDs = made.2; lock.unlock()
        }
        let requested = Date()          // the picture is taken after this moment
        let image = try await SCScreenshotManager.captureImage(contentFilter: f!, configuration: makeConfiguration())
        let fp = Fingerprint.compute(image)
        ingest(fingerprint: fp, buffer: nil, image: image, captured: requested)
    }

    // MARK: stream callbacks

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = sampleBuffer.imageBuffer else { return }
        let fp = Fingerprint.compute(buffer)
        lock.lock(); streamDelivers = true; frames += 1; lock.unlock()
        // Fence on when the frame was composed, not when it reached us: a frame composed before an action can
        // arrive after it.
        let pts = sampleBuffer.presentationTimeStamp
        let captured = FrameClock.wallTime(presentation: pts.isValid ? pts.seconds : nil,
                                           hostNow: CMClockGetTime(CMClockGetHostTimeClock()).seconds, now: Date())
        lock.lock(); if captured == .distantPast { unusableStamps += 1 } else { usableStamps += 1 }; lock.unlock()
        ingest(fingerprint: fp, buffer: buffer, image: nil, captured: captured)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock()
        if self.stream === stream { self.stream = nil; startTask = nil; streamDelivers = false }
        lock.unlock()
    }

    private func ingest(fingerprint fp: [UInt8], buffer: CVPixelBuffer?, image: CGImage?, captured: Date) {
        lock.lock(); defer { lock.unlock() }
        // A stream frame composed earlier can arrive after a one-shot capture: never let it replace the newer picture.
        if FrameClock.shouldReplace(stored: latestTime, incoming: captured) {
            latestBuffer = buffer; latestImage = image; latestTime = captured
            _frameLatency = captured == .distantPast ? -1 : Date().timeIntervalSince(captured)
        }
        if let ref = reference {
            let (diff, cell) = Fingerprint.maxDifference(ref, fp)
            if diff >= changeThreshold {
                _lastChange = ChangeInfo(x: (Double(cell % ScreenPerceiver.gridWidth) + 0.5) / Double(ScreenPerceiver.gridWidth),
                                         y: (Double(cell / ScreenPerceiver.gridWidth) + 0.5) / Double(ScreenPerceiver.gridHeight),
                                         magnitude: diff)
                reference = fp
                lastChangeUptime = ProcessInfo.processInfo.systemUptime
                changeSeq &+= 1
            }
        } else {
            reference = fp
        }
    }

    // MARK: Perceiver

    public func observe(includeImage: Bool) async throws -> Observation {
        var timings = ObserveTimings()
        var frame: Frame? = nil
        if includeImage {
            let t0 = ProcessInfo.processInfo.systemUptime
            try await start()
            lock.lock()
            let delivering = streamDelivers
            let needsCheck = !excludesSelf && t0 - lastExclusionCheck > 3
            if needsCheck { lastExclusionCheck = t0 }
            lock.unlock()
            // A hidden app that started (or opened its first window) since the filter was built must be excluded
            // before this frame is taken.
            let hiddenChanged = await excludeNewHiddenApps(now: t0)
            if !delivering || hiddenChanged { try await captureOneShot() }
            if needsCheck { Task { await self.refreshExclusion() } }
            try await ensureFrameAfterLastAction()
            lock.lock()
            let buffer = latestBuffer, image = latestImage, time = latestTime
            lock.unlock()
            let t1 = ProcessInfo.processInfo.systemUptime
            let size = ScreenPerceiver.screenSize
            guard let jpeg = JPEGEncoder.encode(buffer: buffer, image: image, width: Int(size.width), height: Int(size.height)) else {
                throw PerceiverError("no screen frame available")
            }
            let t2 = ProcessInfo.processInfo.systemUptime
            timings.frameMs = (t1 - t0) * 1000
            timings.jpegMs = (t2 - t1) * 1000
            frame = Frame(jpeg: jpeg, width: Int(size.width), height: Int(size.height), timestamp: time)
        }
        let t3 = ProcessInfo.processInfo.systemUptime
        let snap = ax.snapshot()
        timings.axMs = (ProcessInfo.processInfo.systemUptime - t3) * 1000
        timings.elementCount = snap.elements.count
        timings.axTruncated = snap.truncated
        lock.lock(); _timings = timings; lock.unlock()
        let size = ScreenPerceiver.screenSize
        let cursor = CGEvent(source: nil)?.location ?? .zero
        return Observation(
            frame: frame, screenSize: Point(x: Double(size.width), y: Double(size.height)),
            appName: snap.appName, bundleID: snap.bundleID, windowTitle: snap.windowTitle, elements: snap.elements,
            secureInputActive: IsSecureEventInputEnabled() || snap.focusedSecure,
            cursor: Point(x: Double(cursor.x), y: Double(cursor.y)))
    }

    /// True when the capture filter was rebuilt because a hidden app is running that it did not cover yet.
    private func excludeNewHiddenApps(now: Double) async -> Bool {
        guard !hiddenBundleIDs.isEmpty else { return false }
        let running = Set(NSWorkspace.shared.runningApplications
            .filter { hiddenBundleIDs.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
        lock.lock()
        let before = excludedPIDs
        let due = !running.isSubset(of: before) && now - lastHiddenCheck > 1
        if due { lastHiddenCheck = now }
        lock.unlock()
        guard due else { return false }
        await refreshExclusion()
        lock.lock(); let after = excludedPIDs; lock.unlock()
        return after != before
    }

    // MARK: frame fence

    /// Called by the actuator after every synthesized action.
    public func noteAction() {
        lock.lock(); lastActionTime = Date(); lock.unlock()
    }

    /// Frame fence: the model must never decide on a picture taken before its own last action took effect.
    /// The stream only delivers frames when pixels change, so "no newer frame" can mean "nothing changed" or
    /// "the change has not arrived yet". Wait briefly for a frame newer than the action; if none comes, take a
    /// fresh one-shot capture so the frame is guaranteed to postdate the action.
    private func ensureFrameAfterLastAction() async throws {
        let margin = 0.05
        func isFresh() -> Bool {
            lock.lock(); defer { lock.unlock() }
            return latestTime.timeIntervalSince(lastActionTime) >= margin
        }
        if isFresh() { return }
        let deadline = Date().addingTimeInterval(0.25)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 15_000_000)
            if isFresh() { return }
        }
        lock.lock(); let sinceAction = Date().timeIntervalSince(lastActionTime); lock.unlock()
        if sinceAction < margin { try? await Task.sleep(nanoseconds: UInt64((margin - sinceAction) * 1_000_000_000)) }
        try await captureOneShot()
    }

    public func waitForSettle(quiet: Double, timeout: Double) async {
        try? await start()
        let t0 = ProcessInfo.processInfo.systemUptime
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            lock.lock(); let last = max(lastChangeUptime, t0); lock.unlock()
            if now - last >= quiet || now - t0 >= timeout { return }
            let remaining = min(quiet - (now - last), timeout - (now - t0))
            try? await Task.sleep(nanoseconds: UInt64(max(0.005, min(0.02, remaining)) * 1e9))
            if Task.isCancelled { return }
        }
    }

    public func waitForChange(timeout: Double) async -> Bool {
        try? await start()
        lock.lock(); let seq = changeSeq; lock.unlock()
        let t0 = ProcessInfo.processInfo.systemUptime
        while ProcessInfo.processInfo.systemUptime - t0 < timeout {
            lock.lock(); let changed = changeSeq != seq; lock.unlock()
            if changed { return true }
            try? await Task.sleep(nanoseconds: 15_000_000)
            if Task.isCancelled { return false }
        }
        lock.lock(); defer { lock.unlock() }
        return changeSeq != seq
    }

    // MARK: element handles for the actuator

    /// AX handle of an element id from the most recent `observe`.
    func axHandle(_ id: Int) -> AXUIElement? { ax.handle(id) }

    // MARK: live hit-test

    /// What is under a screen point right now, whichever app it belongs to: the owning app, and role/title of the
    /// nearest control (button, link, menu item …) at or above the hit element.
    ///
    /// nil means UNKNOWN — nothing answered within the accessibility timeout, or the point is only covered by
    /// windows that do not answer. It never means "nothing there"; callers must not read it as "safe".
    /// Our own windows (pill, overlay) are skipped: the answer describes what is beneath them, and when that cannot
    /// be determined the result is nil rather than a hit without role and title.
    public func elementInfo(at point: Point) -> (pid: pid_t, bundleID: String, role: String, title: String)? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let x = Float(point.x), y = Float(point.y)
        let windows = ScreenPerceiver.foreignWindows(at: CGPoint(x: point.x, y: point.y))
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, AXReader.messagingTimeout)
        var hit: AXUIElement?
        var pid: pid_t = 0
        if AXUIElementCopyElementAtPosition(system, x, y, &hit) == .success, let h = hit { AXUIElementGetPid(h, &pid) } else { hit = nil }
        if hit == nil || pid == getpid() {
            // Ask the apps that own the windows at this point, front to back; the first one that answers is on top.
            hit = nil; pid = 0
            var asked = Set<pid_t>()
            for window in windows where asked.insert(window.pid).inserted && asked.count <= 4 {
                let app = AXUIElementCreateApplication(window.pid)
                AXUIElementSetMessagingTimeout(app, AXReader.messagingTimeout)
                var found: AXUIElement?
                if AXUIElementCopyElementAtPosition(app, x, y, &found) == .success, let found {
                    hit = found; pid = window.pid
                    break
                }
            }
            guard hit != nil else { return nil }
        } else if let owner = windows.first, owner.pid != pid,
                  NSRunningApplication(processIdentifier: pid)?.activationPolicy != .regular {
            // The element is served by a helper process (web content, an open/save panel service): the app is the
            // one that owns the window.
            pid = owner.pid
        }
        guard pid != 0 else { return nil }
        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        func title(of el: AXUIElement) -> String {
            for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute] {
                if let s = axString(axAttr(el, attr)).map(flattenedForDisplay), !s.isEmpty { return String(s.prefix(120)) }
            }
            return ""
        }
        var role = "", text = ""
        var current = hit
        var hops = 0
        while let el = current, hops < 6 {
            AXUIElementSetMessagingTimeout(el, AXReader.messagingTimeout)
            let raw = axString(axAttr(el, kAXRoleAttribute)) ?? ""
            let own = title(of: el)
            if hops == 0 { role = AXReader.roleNames[raw] ?? raw; text = own }
            if ScreenPerceiver.controlRoles.contains(raw) {
                role = AXReader.roleNames[raw] ?? raw
                if !own.isEmpty { text = own }           // else keep the text of the label that was hit inside it
                break
            }
            current = axElement(axAttr(el, kAXParentAttribute))
            hops += 1
        }
        return (pid, bundleID, role, text)
    }

    private static let controlRoles: Set<String> = ["AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXPopUpButton",
                                                    "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXTab"]

    /// Owners of the visible windows of other processes that contain the point, front to back.
    static func foreignWindows(at point: CGPoint) -> [(pid: pid_t, name: String)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var out: [(pid: pid_t, name: String)] = []
        for info in list {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != getpid(),
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict), bounds.contains(point),
                  ((info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0 else { continue }
            out.append((pid, info[kCGWindowOwnerName as String] as? String ?? ""))
        }
        return out
    }

    /// Owner of the frontmost window of another process at the point; nil when there is none (unknown).
    static func topWindowOwner(at point: CGPoint) -> (pid: pid_t, name: String)? { foreignWindows(at: point).first }

    /// The app the element ids of the most recent `observe` were read from.
    var axSnapshotOwner: (pid: pid_t, name: String) { ax.snapshotOwner }
}

// MARK: - Fingerprint

enum Fingerprint {
    /// Mean luminance per grid cell, sampling every second pixel.
    static func compute(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        return compute(base: base.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidth(buffer),
                       height: CVPixelBufferGetHeight(buffer), bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
    }

    static func compute(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        return data.withUnsafeMutableBytes { raw -> [UInt8] in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return [] }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return compute(base: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), width: w, height: h, bytesPerRow: w * 4)
        }
    }

    static func compute(base: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) -> [UInt8] {
        let gw = ScreenPerceiver.gridWidth, gh = ScreenPerceiver.gridHeight
        guard width >= gw * 2, height >= gh * 2 else { return [] }
        var sums = [UInt32](repeating: 0, count: gw * gh)
        var counts = [UInt32](repeating: 0, count: gw * gh)
        var colCell = [Int](repeating: 0, count: width)
        for x in 0..<width { colCell[x] = x * gw / width }
        sums.withUnsafeMutableBufferPointer { sums in
            counts.withUnsafeMutableBufferPointer { counts in
                colCell.withUnsafeBufferPointer { colCell in
                    var y = 0
                    while y < height {
                        let row = base + y * bytesPerRow
                        let rowCell = (y * gh / height) * gw
                        var x = 0
                        while x < width {
                            let p = row + x * 4   // BGRA
                            let lum = (UInt32(p[0]) + UInt32(p[1]) * 2 + UInt32(p[2])) >> 2
                            let c = rowCell + colCell[x]
                            sums[c] &+= lum
                            counts[c] &+= 1
                            x += 2
                        }
                        y += 2
                    }
                }
            }
        }
        return (0..<(gw * gh)).map { UInt8(counts[$0] > 0 ? sums[$0] / counts[$0] : 0) }
    }

    /// Largest per-cell difference and the index of that cell.
    static func maxDifference(_ a: [UInt8], _ b: [UInt8]) -> (Int, Int) {
        guard a.count == b.count else { return (255, 0) }
        var m = 0, cell = 0
        for i in 0..<a.count {
            let d = abs(Int(a[i]) - Int(b[i]))
            if d > m { m = d; cell = i }
        }
        return (m, cell)
    }
}

// MARK: - JPEG

enum JPEGEncoder {
    static func encode(buffer: CVPixelBuffer?, image: CGImage?, width: Int, height: Int, quality: Double = 0.7) -> Data? {
        var cg = image
        if cg == nil, let buffer { VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &cg) }
        guard var img = cg else { return nil }
        if img.width != width || img.height != height {
            // Guarantee image pixel == screen point even if the system hands us another scale.
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let scaled = ctx.makeImage() else { return nil }
            img = scaled
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
