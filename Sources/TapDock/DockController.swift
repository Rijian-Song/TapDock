// TapDock
// Copyright (c) 2026 Rijian Song
// Copyright (c) 2026 L2M Group Ltd.
// Released under the MIT License. See LICENSE.
//
// Clicking the Dock icon of the already-frontmost app hides or minimizes it.
// A second click is left to the Dock, which shows or restores the app.
// Trackpad "Tap to Click" combined with three-finger drag synthesizes extra
// clicks during an app switch; the gate below drops those before they fire.

import ApplicationServices
import Cocoa
import os

/// Pure timing rules for Dock clicks. Kept free of Accessibility calls so the
/// trackpad guards stay obvious and independent of AppKit state.
enum DockClickGate {
    /// After an app becomes active, ignore a Dock re-click this long.
    /// A three-finger drag often ends with a click on the icon that just activated.
    static let appSwitchCooldown: TimeInterval = 0.40

    /// After TapDock accepts a Dock click, ignore another one this long.
    static let dockActionDebounce: TimeInterval = 0.45

    /// Let the original mouse-down reach the Dock, then confirm the target.
    static let confirmationDelay: TimeInterval = 0.15

    enum Block: String {
        case repeatedClick
        case debounced
        case appSwitchCooldown
    }

    static func block(
        clickCount: Int,
        now: Date,
        lastDockActionAt: Date?,
        lastAppActivatedAt: Date
    ) -> Block? {
        if clickCount > 1 {
            return .repeatedClick
        }
        if let lastDockActionAt, now.timeIntervalSince(lastDockActionAt) < dockActionDebounce {
            return .debounced
        }
        if now.timeIntervalSince(lastAppActivatedAt) < appSwitchCooldown {
            return .appSwitchCooldown
        }
        return nil
    }

    /// The delayed callback acts only when focus has not moved on and the
    /// activation stamp captured at mouse-down is still current.
    static func confirmationStillValid(
        scheduledStamp: Date,
        currentStamp: Date,
        targetStillFrontmost: Bool
    ) -> Bool {
        scheduledStamp == currentStamp && targetStillFrontmost
    }
}

@MainActor
final class DockController: NSObject {
    static let shared = DockController()

    override init() {
        super.init()
    }

    /// Set from `NSWorkspace.didActivateApplicationNotification` when the frontmost PID changes.
    private(set) var lastAppActivatedAt = Date()
    private(set) var lastActivatedPID: pid_t = 0

    private var lastDockActionAt: Date?
    private var mouseMonitor: Any?
    private var isObservingActivation = false
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.rijian-song.TapDock",
        category: "dock"
    )

    private let finderBundleID = "com.apple.finder"

    private let excludedBundleIDs: Set<String> = [
        "com.apple.dock",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.WindowManager",
        "com.apple.loginwindow",
        "com.apple.Spotlight",
        "com.apple.screencaptureui"
    ]

    func start() {
        if let front = NSWorkspace.shared.frontmostApplication {
            lastActivatedPID = front.processIdentifier
        }
        lastAppActivatedAt = Date()

        if !isObservingActivation {
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(appDidActivate(_:)),
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil
            )
            isObservingActivation = true
        }
        reinstallMouseMonitor()
    }

    /// Installs the global click monitor. Safe to call again after Accessibility
    /// is granted; a monitor created earlier does not begin receiving events.
    func reinstallMouseMonitor() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        // The handler runs on the main thread, but it is Sendable and not
        // MainActor-isolated. assumeIsolated is the bridge, and it does not escape.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { event in
            MainActor.assumeIsolated {
                // Read the front app's window state first, from WindowServer.
                // With Tap to Click the Dock restores a minimized window within
                // ~20 ms; an Accessibility query to the app then blocks until
                // the restore finishes and reports the window as already open.
                let snapshot = DockController.shared.frontSnapshot()
                DockController.shared.handleGlobalClick(
                    snapshot: snapshot,
                    clickCount: event.clickCount,
                    mouseLocation: NSEvent.mouseLocation
                )
            }
        }
        if mouseMonitor == nil {
            logger.info("global click monitor was not installed")
        }
    }

    func stop() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        mouseMonitor = nil
        if isObservingActivation {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            isObservingActivation = false
        }
    }

    @objc private func appDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        let pid = app.processIdentifier
        // Same-app re-activation (some apps emit it on a Dock click) must not
        // move the stamp, or the confirmation delay would cancel a real hide.
        guard pid != lastActivatedPID else { return }
        lastActivatedPID = pid
        lastAppActivatedAt = Date()
    }

    /// Front app and whether it had a normal window on screen at mouse-down.
    struct FrontSnapshot {
        let app: NSRunningApplication
        let hasWindowOnScreen: Bool
    }

    fileprivate func frontSnapshot() -> FrontSnapshot? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        return FrontSnapshot(app: front, hasWindowOnScreen: hasWindowOnScreen(front.processIdentifier))
    }

    /// WindowServer's view, so it never waits on a busy app. Minimized,
    /// hidden and other-Space windows are off screen; Finder's desktop is
    /// not a layer-0 window. No Screen Recording permission is needed.
    private func hasWindowOnScreen(_ pid: pid_t) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return true
        }
        return list.contains { info in
            (info[kCGWindowOwnerPID as String] as? Int) == Int(pid)
                && (info[kCGWindowLayer as String] as? Int) == 0
                && ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0
        }
    }

    private func handleGlobalClick(snapshot: FrontSnapshot?, clickCount: Int, mouseLocation: CGPoint) {
        guard AppModel.shared.isEnabled else { return }
        guard let snapshot else { return }
        let front = snapshot.app
        guard canTuck(front) else { return }
        guard let item = dockItem(at: mouseLocation) else { return }
        guard dockItem(item, matches: front) else { return }

        let now = Date()
        if let reason = DockClickGate.block(
            clickCount: clickCount,
            now: now,
            lastDockActionAt: lastDockActionAt,
            lastAppActivatedAt: lastAppActivatedAt
        ) {
            switch reason {
            case .repeatedClick:
                logger.info("dock click ignored: clickCount=\(clickCount, privacy: .public)")
            case .debounced:
                let age = Self.seconds(from: lastDockActionAt ?? now, to: now)
                logger.info("dock click ignored: recent dock action \(age, privacy: .public)s ago")
            case .appSwitchCooldown:
                let age = Self.seconds(from: lastAppActivatedAt, to: now)
                logger.info("dock click ignored: app just activated \(age, privacy: .public)s ago")
            }
            return
        }

        // Hidden apps and fully minimized windows should come back, not tuck
        // away again. The Dock click itself performs that restore. Marking the
        // action time keeps a trackpad's extra click from undoing it.
        if shouldLeaveRestoreToSystem(front, hasWindowOnScreen: snapshot.hasWindowOnScreen) {
            lastDockActionAt = now
            logger.info("dock click left to the system so the app can show or restore")
            return
        }

        let pid = front.processIdentifier
        let stamp = lastAppActivatedAt
        lastDockActionAt = now
        let delay = DockClickGate.confirmationDelay
        let pidNumber = Int(pid)
        logger.info("dock re-click on active app pid=\(pidNumber, privacy: .public)")

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                DockController.shared.confirmAndPerform(pid: pid, activationStamp: stamp)
            }
        }
    }

    private func confirmAndPerform(pid: pid_t, activationStamp: Date) {
        guard AppModel.shared.isEnabled else { return }
        // Re-verify both conditions from the 0.15s delayed callback:
        // the activation stamp is unchanged, and the target is still frontmost.
        if lastAppActivatedAt != activationStamp {
            logger.info("dock re-click aborted: activation occurred after mouseDown (switch/restore)")
            return
        }
        let stillFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        guard DockClickGate.confirmationStillValid(
            scheduledStamp: activationStamp,
            currentStamp: lastAppActivatedAt,
            targetStillFrontmost: stillFrontmost
        ) else {
            logger.info("dock re-click aborted: target is no longer the frontmost app")
            return
        }
        guard let app = NSRunningApplication(processIdentifier: pid), canTuck(app) else { return }
        // Window state was judged at mouse-down. Re-reading it now would see a
        // window the Dock has just restored and tuck it straight back.
        if app.isHidden {
            logger.info("dock re-click aborted: the app is already tucked away")
            return
        }
        performAction(on: app)
    }

    private func shouldLeaveRestoreToSystem(_ app: NSRunningApplication, hasWindowOnScreen: Bool) -> Bool {
        if app.isHidden { return true }
        // Nothing on screen at mouse-down: every window is minimized, or Finder
        // has none open. The Dock click restores or opens one; let it.
        // Finder never quits and owns the desktop, so this applies in either mode.
        if !hasWindowOnScreen && (AppModel.shared.actionMode == .minimize || app.bundleIdentifier == finderBundleID) {
            return true
        }
        return false
    }

    private func performAction(on app: NSRunningApplication) {
        switch AppModel.shared.actionMode {
        case .hide:
            if hide(app) {
                logger.info("hide returned yes")
            } else {
                logger.info("hide returned no")
            }
        case .minimize:
            if minimize(app) {
                logger.info("minimize returned yes")
            } else {
                logger.info("minimize returned no")
            }
        }
    }

    private func canTuck(_ app: NSRunningApplication) -> Bool {
        if app.processIdentifier == NSRunningApplication.current.processIdentifier { return false }
        if app.activationPolicy != .regular { return false }
        if let bundleID = app.bundleIdentifier, excludedBundleIDs.contains(bundleID) { return false }
        return true
    }

    private func hide(_ app: NSRunningApplication) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let error = AXUIElementSetAttributeValue(element, kAXHiddenAttribute as CFString, kCFBooleanTrue)
        if error == .success { return true }
        let code = Int(error.rawValue)
        logger.info("accessibility hide failed (\(code, privacy: .public)); using application hide")
        return app.hide()
    }

    private func minimize(_ app: NSRunningApplication) -> Bool {
        guard let windows = appWindows(app), !windows.isEmpty else {
            logger.info("minimize found no windows; using application hide")
            return app.hide()
        }
        var any = false
        for window in windows {
            let error = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            if error == .success { any = true }
        }
        return any
    }

    /// The app's real windows. Finder lists its desktop in AXWindows as an
    /// AXScrollArea that can never be minimized; counting it made Finder look
    /// "not fully minimized" forever, so a restoring Dock click was followed by
    /// another minimize. Returns nil when the window list cannot be read.
    private func appWindows(_ app: NSRunningApplication) -> [AXUIElement]? {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var windowsRaw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windowsRaw) == .success,
              let windows = windowsRaw as? [AXUIElement] else {
            return nil
        }
        return windows.filter { window in
            var roleRaw: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &roleRaw)
            return (roleRaw as? String) == (kAXWindowRole as String)
        }
    }

    private func dockItem(at cocoaPoint: CGPoint) -> AXUIElement? {
        guard let axPoint = accessibilityPoint(fromCocoa: cocoaPoint) else { return nil }
        let system = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(axPoint.x), Float(axPoint.y), &element) == .success,
              let element else { return nil }
        var subroleRaw: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRaw)
        guard (subroleRaw as? String) == "AXApplicationDockItem" else { return nil }
        return element
    }

    private func dockItem(_ item: AXUIElement, matches app: NSRunningApplication) -> Bool {
        var urlRaw: CFTypeRef?
        AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &urlRaw)
        if let clicked = canonicalPath(from: urlRaw),
           let bundle = app.bundleURL,
           clicked == canonicalPath(bundle) {
            return true
        }
        var titleRaw: CFTypeRef?
        AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRaw)
        if let title = titleRaw as? String,
           let name = app.localizedName,
           !title.isEmpty,
           title == name {
            return true
        }
        return false
    }

    /// Cocoa mouse location is bottom-left of the display whose origin is (0, 0).
    /// Accessibility positions are top-left of that same display, including
    /// negative coordinates for screens arranged to the left or below.
    private func accessibilityPoint(fromCocoa point: CGPoint) -> CGPoint? {
        guard let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) else { return nil }
        return CGPoint(x: point.x, y: primary.frame.maxY - point.y)
    }

    private func canonicalPath(from raw: CFTypeRef?) -> String? {
        guard let raw else { return nil }
        if let url = raw as? URL, url.isFileURL {
            return canonicalPath(url)
        }
        if let text = raw as? String {
            if text.hasPrefix("file:"), let url = URL(string: text), url.isFileURL {
                return canonicalPath(url)
            }
            if text.hasPrefix("/") {
                return canonicalPath(URL(fileURLWithPath: text))
            }
        }
        return nil
    }

    private func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func seconds(from start: Date, to end: Date) -> String {
        String(format: "%.3f", end.timeIntervalSince(start))
    }
}
