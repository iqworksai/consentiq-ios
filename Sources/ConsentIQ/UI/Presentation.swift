#if canImport(UIKit)
import UIKit

@MainActor
enum Presentation {
    static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }?
            .keyWindow
    }

    static func topViewController() -> UIViewController? {
        topmost(from: keyWindow()?.rootViewController)
    }

    static func topmost(from root: UIViewController?) -> UIViewController? {
        var top = root
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
#endif
