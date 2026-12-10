import AppKit

/// With the lid closed and no monitor, a Mac has no screen to mirror. This adds a software-only screen
/// at that moment and removes it when a real one comes back (lid opened, monitor plugged in).
/// Uses macOS's private CGVirtualDisplay, the same one DeskPad and BetterDisplay use.
// shortcut: private API, may change in a future macOS; checked at runtime and simply does nothing then.
@MainActor
final class LidClosedScreen {
    private var display: NSObject?
    private var displayID: CGDirectDisplayID = 0
    private var observer: NSObjectProtocol?

    var enabled = false {
        didSet { update() }
    }

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    private func update() {
        let real = Self.activeDisplays().filter { $0 != displayID }
        if enabled, real.isEmpty, display == nil {
            (display, displayID) = Self.make() ?? (nil, 0)
        } else if !enabled || !real.isEmpty, display != nil {
            display = nil  // releasing it removes the screen
            displayID = 0
        }
    }

    private static func activeDisplays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// 1440x1000 points at 2x: the shape of an 11-inch iPad, so it fills the iPad's screen.
    static func make(width: Int = 1440, height: Int = 1000) -> (NSObject, CGDirectDisplayID)? {
        guard let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let displayClass = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
              let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let modeClass = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type else { return nil }

        let descriptor = descriptorClass.init()
        descriptor.setValue(DispatchQueue.main, forKey: "queue")
        descriptor.setValue("PalmaVeda", forKey: "name")
        descriptor.setValue(width * 2, forKey: "maxPixelsWide")
        descriptor.setValue(height * 2, forKey: "maxPixelsHigh")
        descriptor.setValue(NSValue(size: NSSize(width: 250, height: 174)), forKey: "sizeInMillimeters")
        descriptor.setValue(0x5056, forKey: "vendorID")
        descriptor.setValue(0x0001, forKey: "productID")
        descriptor.setValue(0x0001, forKey: "serialNum")

        typealias InitDisplay = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<NSObject>?
        typealias InitMode = @convention(c) (AnyObject, Selector, UInt, UInt, Double) -> Unmanaged<NSObject>?
        typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        let initDisplay = NSSelectorFromString("initWithDescriptor:")
        let initMode = NSSelectorFromString("initWithWidth:height:refreshRate:")
        let apply = NSSelectorFromString("applySettings:")
        guard displayClass.instancesRespond(to: initDisplay), modeClass.instancesRespond(to: initMode),
              displayClass.instancesRespond(to: apply),
              let display = unsafeBitCast(displayClass.instanceMethod(for: initDisplay), to: InitDisplay.self)(
                  allocate(displayClass), initDisplay, descriptor)?.takeRetainedValue(),
              let mode = unsafeBitCast(modeClass.instanceMethod(for: initMode), to: InitMode.self)(
                  allocate(modeClass), initMode, UInt(width), UInt(height), 60)?.takeRetainedValue()
        else { return nil }

        let settings = settingsClass.init()
        settings.setValue([mode], forKey: "modes")
        settings.setValue(1, forKey: "hiDPI")
        guard unsafeBitCast(display.method(for: apply), to: Apply.self)(display, apply, settings),
              let id = display.value(forKey: "displayID") as? UInt32, id != 0 else { return nil }
        return (display, id)
    }

    /// `+alloc`, handed to an init that consumes it.
    private static func allocate(_ type: NSObject.Type) -> AnyObject {
        typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        let alloc = NSSelectorFromString("alloc")
        return unsafeBitCast(method_getImplementation(class_getClassMethod(type, alloc)!), to: Alloc.self)(type, alloc)
            .takeUnretainedValue()  // the init's +1 result balances alloc's +1
    }
}
