import SwiftUI

enum Glide {
    static let duration = 0.18

    static func reduced(_ system: Bool) -> Bool {
        #if DEBUG
        if HeadlessMode.isOn && UserDefaults.standard.bool(forKey: "debugReduceMotion") { return true }
        #endif
        return system
    }

    static func animation(reduceMotion: Bool) -> Animation? {
        reduced(reduceMotion) ? nil : .timingCurve(0.2, 0.7, 0.25, 1, duration: duration)
    }
}
