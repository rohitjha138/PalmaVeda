import UIKit

/// iPhone 11 and newer is enforced by the iOS 26 minimum (iOS 26 dropped everything older).
/// M-series-only iPads are checked here: Apple's `ipad-minimum-performance-m1` key also blocks iPhones.
enum DeviceSupport {
    // shortcut: list of non-M iPads that run iPadOS 26+, add new A-chip iPads here when Apple releases them
    private static let nonMSeriesIPads: Set<String> = [
        "iPad8,1", "iPad8,2", "iPad8,3", "iPad8,4", "iPad8,5", "iPad8,6", "iPad8,7", "iPad8,8",  // Pro A12X
        "iPad8,9", "iPad8,10", "iPad8,11", "iPad8,12",                                          // Pro A12Z
        "iPad11,1", "iPad11,2",                                                                 // mini 5
        "iPad11,3", "iPad11,4",                                                                 // Air 3
        "iPad11,6", "iPad11,7", "iPad12,1", "iPad12,2", "iPad13,18", "iPad13,19",              // iPad 8, 9, 10
        "iPad15,7", "iPad15,8",                                                                 // iPad A16
        "iPad13,1", "iPad13,2",                                                                 // Air 4
        "iPad14,1", "iPad14,2", "iPad16,1", "iPad16,2",                                         // mini 6, mini A17 Pro
    ]

    static var isSupported: Bool {
        UIDevice.current.userInterfaceIdiom != .pad || !nonMSeriesIPads.contains(model)
    }

    static var model: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
