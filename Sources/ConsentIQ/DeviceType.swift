import Foundation
#if canImport(UIKit)
import UIKit
#endif

extension ConsentDeviceType {
    /// This device's type by its interface idiom; nil where none of the three applies, such as a Mac.
    @MainActor static var current: ConsentDeviceType? {
        #if os(tvOS)
        return .tv
        #elseif os(iOS)
        // An iPhone or iPad app running on a Mac reports the pad idiom, but it is neither.
        if ProcessInfo.processInfo.isiOSAppOnMac { return nil }
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: return .mobile
        case .pad: return .tablet
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

extension ConsentSubmissionContext {
    @MainActor static var current: ConsentSubmissionContext? {
        ConsentDeviceType.current.map { ConsentSubmissionContext(deviceType: $0) }
    }
}
