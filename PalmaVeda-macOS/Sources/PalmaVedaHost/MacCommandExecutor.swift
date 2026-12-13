import AppKit
import CoreWLAN
import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import SharedKit

/// Runs commands that already passed decryption and authentication. Typed commands only: no raw shell.
final class MacCommandExecutor {
    private var keepAwake: NSObjectProtocol?
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastClick: (time: Date, point: CGPoint, count: Int64)?
    private var scrollRemainder = CGPoint.zero
    private var dragging: CGPoint?        // a one-finger drag that grabbed something; nil while scrolling
    private var dragGesture = false       // ignore the glide that follows a drag
    private var accessibleApps = Set<pid_t>()

    func run(_ command: Command) -> Reply {
        switch command {
        case .status:
            return .status(status())
        case .power(let action):
            return power(action)
        case .keepAwake(let on):
            if on, keepAwake == nil {
                keepAwake = ProcessInfo.processInfo.beginActivity(
                    options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: "PalmaVeda keep awake")
            } else if !on, let token = keepAwake {
                ProcessInfo.processInfo.endActivity(token)
                keepAwake = nil
            }
            return .status(status())
        case .media(let key):
            return needsAccessibility { postMediaKey(key) }
        case .mouseMove(let dx, let dy):
            return needsAccessibility {
                let point = cursor()
                let screen = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
                let target = CGPoint(x: min(max(point.x + dx, screen.minX), screen.maxX - 1),
                                     y: min(max(point.y + dy, screen.minY), screen.maxY - 1))
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
            }
        case .click(let button):
            return needsAccessibility {
                let (down, up, cg): (CGEventType, CGEventType, CGMouseButton) =
                    button == .left ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
                for type in [down, up] {
                    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: cursor(), mouseButton: cg)?
                        .post(tap: .cghidEventTap)
                }
            }
        case .scroll(let dx, let dy):
            return needsAccessibility {
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?
                    .post(tap: .cghidEventTap)
            }
        case .type(let text):
            return needsAccessibility {
                for chunk in Array(text.utf16).chunked(20) {  // CGEvent carries at most 20 UTF-16 units
                    for down in [true, false] {
                        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                        event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                        event?.post(tap: .cghidEventTap)
                    }
                }
            }
        case .key(let code, let modifiers):
            return needsAccessibility {
                var flags = CGEventFlags()
                if modifiers.contains(.command) { flags.insert(.maskCommand) }
                if modifiers.contains(.option) { flags.insert(.maskAlternate) }
                if modifiers.contains(.control) { flags.insert(.maskControl) }
                if modifiers.contains(.shift) { flags.insert(.maskShift) }
                if modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                    event?.flags = flags
                    event?.post(tap: .cghidEventTap)
                }
            }
        case .pointer(let phase, let x, let y):
            return needsAccessibility { pointer(phase, x, y) }
        case .pen(let phase, let x, let y, let pressure):
            return needsAccessibility { pointer(phase, x, y, pressure: pressure) }
        case .unlock(let password):
            return needsAccessibility { unlock(password) }
        case .smoothScroll(let dx, let dy, let phase):
            return needsAccessibility { smoothScroll(dx, dy, phase) }
        case .screenSize(let level):
            DisplaySize.set(level)
            return .ok
        case .screen(false):
            DisplaySize.set(0)  // mirroring stopped: the Mac goes back to its own size
            return .ok
        case .screen, .frameAck, .keyframe:
            return .ok  // handled by HostServer
        case .listApps:
            return .apps(apps())
        case .app(let action, let bundleID):
            return app(action, bundleID)
        }
    }

    // MARK: Telemetry

    private func status() -> MacStatus {
        var battery: Int?
        var charging = false
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      let level = d[kIOPSCurrentCapacityKey] as? Int else { continue }
                battery = level
                charging = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            }
        }
        let thermal: String = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        default: "critical"
        }
        return MacStatus(cpu: cpuLoad(), memory: memoryUsed(), battery: battery, charging: charging, thermal: thermal,
                         ssid: CWWiFiClient.shared().interface()?.ssid(), keepingAwake: keepAwake != nil,
                         locked: (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false,
                         remoteHost: UserDefaults.standard.string(forKey: "remoteHost").flatMap { $0.isEmpty ? nil : $0 } ?? Self.tailscaleAddress())
    }

    /// Load since the previous call; the first call reports load since boot.
    private func cpuLoad() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)  // user + system + nice
        let total = busy + UInt64(t.2)                       // + idle
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total, busy >= last.busy else { return total == 0 ? 0 : Double(busy) / Double(total) }
        return Double(busy - last.busy) / Double(total - last.total)
    }

    private func memoryUsed() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let used = UInt64(stats.active_count + stats.wire_count + stats.compressor_page_count) * UInt64(vm_kernel_page_size)
        return Double(used) / Double(ProcessInfo.processInfo.physicalMemory)
    }

    // MARK: Power

    private func power(_ action: PowerAction) -> Reply {
        switch action {
        case .sleep: return shell("/usr/bin/pmset", ["sleepnow"])
        case .lock: return shell("/usr/bin/pmset", ["displaysleepnow"])  // locks when "require password" is immediate
        case .restart: return appleScript("tell application \"System Events\" to restart")
        case .shutdown: return appleScript("tell application \"System Events\" to shut down")
        }
    }

    private func shell(_ path: String, _ args: [String]) -> Reply {
        do {
            try Process.run(URL(fileURLWithPath: path), arguments: args)
            return .ok
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private func appleScript(_ source: String) -> Reply {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return .ok }
        return .error(error[NSAppleScript.errorMessage] as? String ?? "AppleScript failed. Allow PalmaVeda under Automation.")
    }

    // MARK: Input

    private func needsAccessibility(_ work: () -> Void) -> Reply {
        guard AXIsProcessTrusted() else { return .error("Allow PalmaVeda in System Settings > Privacy & Security > Accessibility.") }
        work()
        return .ok
    }

    /// CGEvent's coordinate space: origin top-left of the main display.
    private func cursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Absolute pointer events for mirroring; x and y are 0...1 across the main display.
    /// Moves the content the way the finger moved. Plain pixel wheel events: most Mac apps ignore synthetic
    /// trackpad-phase events (tested in TextEdit), and macOS flips these by the user's natural-scrolling setting.
    private func smoothScroll(_ dx: Double, _ dy: Double, _ phase: ScrollPhase) {
        if dragGesture {
            guard var at = dragging else { return }
            let bounds = CGDisplayBounds(CGMainDisplayID())
            at = CGPoint(x: min(max(at.x + dx, bounds.minX), bounds.maxX - 1), y: min(max(at.y + dy, bounds.minY), bounds.maxY - 1))
            let ended = phase == .ended
            CGEvent(mouseEventSource: nil, mouseType: ended ? .leftMouseUp : .leftMouseDragged, mouseCursorPosition: at, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            dragging = ended ? nil : at
            return
        }
        let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        let sign: Double = natural ? -1 : 1
        scrollRemainder.x += dx * sign
        scrollRemainder.y += dy * sign
        let x = scrollRemainder.x.rounded(.towardZero), y = scrollRemainder.y.rounded(.towardZero)
        scrollRemainder = CGPoint(x: scrollRemainder.x - x, y: scrollRemainder.y - y)  // keep fractions for smooth slow drags
        guard x != 0 || y != 0 else { return }
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)?
            .post(tap: .cghidEventTap)
    }

    /// Wakes the display, then types the password into the lock screen and presses Return.
    /// Never stored or logged on the Mac.
    private func unlock(_ password: String) {
        var activity: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("PalmaVeda unlock" as CFString, kIOPMUserActiveLocal, &activity)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for key in [UInt16(56)] {  // Shift wakes the password field without typing a character
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)?.post(tap: .cghidEventTap) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                for character in password.utf16 {
                    for down in [true, false] {
                        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                        event?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [character])
                        event?.post(tap: .cghidEventTap)
                    }
                    usleep(15_000)
                }
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.post(tap: .cghidEventTap) }
                IOPMAssertionRelease(activity)
            }
        }
    }

    /// What a finger can pick up on a touch screen: tabs, title bars and toolbars (moves the window), sliders,
    /// scroll bars, split-view dividers, Dock items and desktop icons. Everything else scrolls.
    private func canDrag(at point: CGPoint) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return false }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        if accessibleApps.insert(pid).inserted {  // Chrome and Electron apps only expose their tabs once asked
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        func value<T>(_ element: AXUIElement, _ name: String) -> T? {
            var result: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result as? T : nil
        }
        let window: AXUIElement? = value(element, kAXWindowAttribute)
        if let window {
            // The top strip of a window is its title bar / tab strip: dragging there moves tabs or the window.
            if let position: AXValue = value(window, kAXPositionAttribute) {
                var origin = CGPoint.zero
                AXValueGetValue(position, .cgPoint, &origin)
                if point.y - origin.y < 40 { return true }
            }
        } else if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder" {
            return true  // the desktop: icons and selection rectangles, nothing to scroll
        }
        let grabbable: Set<String> = ["AXSlider", "AXScrollBar", "AXValueIndicator", "AXSplitter", "AXDockItem", "AXToolbar"]
        for _ in 0..<4 {
            let role: String? = value(element, kAXRoleAttribute)
            let subrole: String? = value(element, kAXSubroleAttribute)
            if let role, grabbable.contains(role) { return true }
            if subrole == "AXTabButton" { return true }
            guard let parent: AXUIElement = value(element, kAXParentAttribute) else { return false }
            if role == "AXRadioButton", (value(parent, kAXRoleAttribute) as String?) == "AXTabGroup" { return true }
            element = parent
        }
        return false
    }

    private func pointer(_ phase: PointerPhase, _ x: Double, _ y: Double, pressure: Double? = nil) {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let point = CGPoint(x: bounds.minX + min(max(x, 0), 1) * (bounds.width - 1),
                            y: bounds.minY + min(max(y, 0), 1) * (bounds.height - 1))
        func post(_ type: CGEventType, _ button: CGMouseButton = .left, clicks: Int64 = 1) {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)
            event?.setIntegerValueField(.mouseEventClickState, value: clicks)
            if let pressure { event?.setDoubleValueField(.mouseEventPressure, value: min(max(pressure, 0), 1)) }
            event?.post(tap: .cghidEventTap)
        }
        // Quick presses in the same spot become double / triple clicks, so files open and words select.
        // Pencil sends down / up, taps send click: both count.
        func nextClickCount() -> Int64 {
            var count: Int64 = 1
            if let last = lastClick, Date().timeIntervalSince(last.time) < NSEvent.doubleClickInterval,
               hypot(last.point.x - point.x, last.point.y - point.y) < 8 {
                count = min(last.count + 1, 3)
            }
            lastClick = (Date(), point, count)
            return count
        }
        let held = lastClick?.count ?? 1
        switch phase {
        case .move:
            dragGesture = false
            post(.mouseMoved)
        case .grab:
            dragGesture = canDrag(at: point)
            if dragGesture {
                dragging = point
                lastClick = nil
                post(.leftMouseDown)
            } else {
                post(.mouseMoved)
            }
        case .down: post(.leftMouseDown, clicks: nextClickCount())
        case .drag: post(.leftMouseDragged, clicks: held)
        case .up: post(.leftMouseUp, clicks: held)
        case .rightClick:
            post(.rightMouseDown, .right)
            post(.rightMouseUp, .right)
        case .click:
            let count = nextClickCount()
            post(.leftMouseDown, clicks: count)
            post(.leftMouseUp, clicks: count)
        }
    }

    private func postMediaKey(_ key: MediaKey) {
        // NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h
        let code: Int = switch key {
        case .volumeUp: 0
        case .volumeDown: 1
        case .brightnessUp: 2
        case .brightnessDown: 3
        case .mute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
        for down in [true, false] {
            let data1 = (code << 16) | ((down ? 0xA : 0xB) << 8)
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Apps

    private func apps() -> [AppInfo] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        var result: [String: AppInfo] = [:]
        for app in running {
            guard let id = app.bundleIdentifier else { continue }
            result[id] = AppInfo(id: id, name: app.localizedName ?? id, running: true)
        }
        for folder in ["/Applications", "/System/Applications"] {
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []
            for url in urls where url.pathExtension == "app" {
                guard let id = Bundle(url: url)?.bundleIdentifier, result[id] == nil else { continue }
                result[id] = AppInfo(id: id, name: url.deletingPathExtension().lastPathComponent, running: false)
            }
        }
        return result.values.sorted { ($0.running ? 0 : 1, $0.name.lowercased()) < ($1.running ? 0 : 1, $1.name.lowercased()) }
    }

    private func app(_ action: AppAction, _ bundleID: String) -> Reply {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        switch action {
        case .launch:
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return .error("App not found") }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        case .quit: running.forEach { $0.terminate() }
        case .forceQuit: running.forEach { $0.forceTerminate() }
        case .hide: running.forEach { $0.hide() }
        case .activate: running.forEach { $0.activate() }
        }
        return running.isEmpty && action != .launch ? .error("App is not running") : .ok
    }
}

private extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

extension MacCommandExecutor {
    /// This Mac's Tailscale address (100.64.0.0/10), found by itself so nobody has to type it.
    static func tailscaleAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            guard ip >> 22 == (100 << 2 | 1) else { continue }  // 100.64.0.0/10
            return "\(ip >> 24).\(ip >> 16 & 255).\(ip >> 8 & 255).\(ip & 255)"
        }
        return nil
    }
}
