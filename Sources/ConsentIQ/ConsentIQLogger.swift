import Foundation
import os

struct ConsentIQLogger {
    static let prefix = "[ConsentIQ]"
    static let captchaWarning = "This property requires a captcha, which this platform cannot show. "
        + "Only submits App Attest proves come from this app can be recorded; otherwise turn off "
        + "\"Require captcha\" for this property in the ConsentIQ dashboard."
    static let captchaUnavailableRefusal = "Consent not recorded: the property requires a captcha, which "
        + "this platform cannot show, and the submit carried no App Attest proof ConsentIQ accepted "
        + "(unsupported device, or the app's identifiers are not set on the property)"
    static let captchaFailedWarning = "Captcha check failed; consent not submitted"

    private static let logger = Logger(subsystem: "ai.iqworks.consentiq", category: "sdk")

    var debugEnabled: Bool
    var sink: ((String) -> Void)?

    init(debugEnabled: Bool = false, sink: ((String) -> Void)? = nil) {
        self.debugEnabled = debugEnabled
        self.sink = sink
    }

    func debug(_ message: @autoclosure () -> String) {
        guard debugEnabled else { return }
        let line = "\(Self.prefix) \(message())"
        Self.logger.debug("\(line, privacy: .private)")
        sink?(line)
    }

    func warning(_ message: String) {
        let line = "\(Self.prefix) \(message)"
        Self.logger.warning("\(line, privacy: .public)")
        sink?(line)
    }

    func error(_ message: String) {
        let line = "\(Self.prefix) \(message)"
        Self.logger.error("\(line, privacy: .public)")
        sink?(line)
    }
}
