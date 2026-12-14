import Foundation

/// Shows the native TCF screens; on tvOS a full-screen SwiftUI view, in tests a fake.
@MainActor
protocol NativeTcfPresenting: AnyObject {
    /// False when there is nothing to present from.
    func present(_ model: NativeTcfViewModel, from presenter: AnyObject?, onDismissedExternally: @escaping () -> Void) -> Bool
    func dismiss()
}

/// The TCF screens drawn by the SDK itself, for platforms without WebKit. Content comes from the
/// server's `/screen` route, the TC string from its `/encode` route (IAB's own library, never one
/// written here), and the consent is recorded with the same submit every other choice uses.
@MainActor
final class NativeTcfPage: TcfPageHosting {
    static let recordTimeoutNanoseconds: UInt64 = 8_000_000_000
    nonisolated static let staleList = "stale-list"
    nonisolated static let decisionFailed = TcfError.decisionFailed
    /// Encode, a stale-list retry and the record together never hold the screen longer than this.
    static let decisionTimeoutNanoseconds: UInt64 = 25_000_000_000

    var onEvent: ((TcfPageEvent) -> Void)?

    private let client: ConsentIQAPIClient
    private let languages: [String]
    private let logger: ConsentIQLogger
    private let captchaProofAccepted: Bool
    private weak var presenter: AnyObject?
    private let screenPresenter: NativeTcfPresenting?
    private var options: TcfStartOptions?
    private var task: Task<Void, Never>?
    private(set) var model: NativeTcfViewModel?
    var recordTimeoutNanoseconds = NativeTcfPage.recordTimeoutNanoseconds
    var decisionTimeoutNanoseconds = NativeTcfPage.decisionTimeoutNanoseconds
    private var decisionDeadline: Task<Void, Never>?

    init(context: TcfPageContext, client: ConsentIQAPIClient, screenPresenter: NativeTcfPresenting?) {
        self.client = client
        languages = context.languages
        logger = context.logger
        captchaProofAccepted = context.captchaProofAccepted
        presenter = context.presenter
        self.screenPresenter = screenPresenter
    }

    convenience init(context: TcfPageContext, client: ConsentIQAPIClient) {
        self.init(context: context, client: client, screenPresenter: makeDefaultNativeTcfPresenter(banner: context.banner))
    }

    func load() {
        emit(.ready)
    }

    func start(_ options: TcfStartOptions) {
        self.options = options
        task = Task { [weak self] in
            guard let self else { return }
            do {
                switch try await fetchScreen(options) {
                case .current:
                    emit(.current)
                case .show(let screen):
                    let model = NativeTcfViewModel(screen: screen, reopen: options.reopen, consent: options.consent)
                    model.onDecide = { [weak self] scope, screenNumber in self?.decide(scope, screen: screenNumber) }
                    model.onClose = { [weak self] in self?.emit(.closed) }
                    model.loadStorage = { [client] vendorId in try await client.tcfDeviceStorage(vendorId: vendorId) }
                    self.model = model
                    emit(.show)
                }
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("TCF screen could not be loaded: \(error.localizedDescription)")
                emit(.error(code: Self.code(for: error, otherwise: TcfError.startFailed)))
            }
        }
    }

    func present(reopen: Bool) {
        guard let model, let screenPresenter,
              screenPresenter.present(model, from: presenter, onDismissedExternally: { [weak self] in
                  self?.onEvent?(.dismissedExternally)
              }) else {
            onEvent?(.failed(code: TcfError.noPresenter))
            return
        }
    }

    func close() {
        onEvent = nil
        decisionDeadline?.cancel()
        task?.cancel()
        task = nil
        screenPresenter?.dismiss()
        model = nil
    }

    private func fetchScreen(_ options: TcfStartOptions) async throws -> TcfScreenResponse {
        try await client.tcfScreen(TcfScreenRequest(
            stored: JSONValue(foundation: options.stored),
            reopen: options.reopen,
            langs: languages,
            consent: options.reopen ? options.consent.forcingNecessary() : nil
        ))
    }

    private func decide(_ scope: TcfScope, screen screenNumber: Int) {
        guard let model, let options else { return }
        decisionDeadline = Task { [weak self, decisionTimeoutNanoseconds] in
            try? await Task.sleep(nanoseconds: decisionTimeoutNanoseconds)
            guard !Task.isCancelled, let self, self.task != nil else { return }
            self.task?.cancel()
            self.task = nil
            self.logger.error("TCF decision timed out")
            model.decisionFailed()
            self.emit(.error(code: Self.decisionFailed))
        }
        task = Task { [weak self] in
            defer { self?.decisionDeadline?.cancel() }
            guard let self else { return }
            do {
                let encoded = try await encode(scope, screen: screenNumber, model: model, options: options)
                guard !Task.isCancelled else { return }
                let keys = encoded.keys.mapValues(\.foundation)
                // A decision without keys would leave vendors reading nothing, so it is never recorded or applied.
                guard !keys.isEmpty else {
                    emit(.error(code: TcfError.invalidDecision))
                    return
                }
                let record = await self.record(encoded, language: model.screen.language, options: options)
                guard !Task.isCancelled else { return }
                emit(.decision(TcfDecision(
                    keys: keys,
                    stored: encoded.stored?.foundation as? [String: Any],
                    consent: encoded.consent.forcingNecessary(),
                    scope: TcfDecision.Scope(rawValue: scope.rawValue),
                    recorded: record.recorded,
                    recordStatus: record.status
                )))
            } catch let stale as StaleScreen {
                guard !Task.isCancelled else { return }
                model.refresh(with: stale.screen)
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("TCF decision could not be encoded: \(error.localizedDescription)")
                model.decisionFailed()
                emit(.error(code: Self.code(for: error, otherwise: Self.decisionFailed)))
            }
        }
    }

    /// A vendor list that changed since the screen was fetched is fetched again and the same toggles
    /// sent once more; the server drops any vendor the new list no longer has.
    private func encode(
        _ scope: TcfScope,
        screen screenNumber: Int,
        model: NativeTcfViewModel,
        options: TcfStartOptions
    ) async throws -> TcfEncodeResponse {
        func request(version: Int) -> TcfEncodeRequest {
            TcfEncodeRequest(
                scope: scope,
                screen: screenNumber,
                vendorListVersion: version,
                choices: scope == .custom ? model.choices : nil,
                consent: scope == .custom ? model.consent.forcingNecessary() : nil,
                language: model.screen.language
            )
        }
        do {
            return try await client.tcfEncode(request(version: model.screen.vendorListVersion))
        } catch let error as ConsentIQAPIError where Self.isCode(error, Self.staleList) {
            logger.debug("TCF vendor list changed; fetching it again")
            guard case .show(let fresh) = try await fetchScreen(options) else { throw error }
            // The viewer chose from what was shown; a list that now reads differently is shown again.
            guard fresh.describesSameChoices(as: model.screen) else { throw StaleScreen(screen: fresh) }
            return try await client.tcfEncode(request(version: fresh.vendorListVersion))
        }
    }

    /// Records the decision as every other submit does, bounded so a slow network never holds the
    /// screen open. On tvOS no captcha can be shown, so a captcha refusal is final.
    private func record(
        _ encoded: TcfEncodeResponse,
        language: String,
        options: TcfStartOptions
    ) async -> (recorded: Bool, status: Int?) {
        // No subject, no record: an empty id would pool every anonymous device under one subject.
        guard !options.subjectId.isEmpty else { return (true, nil) }
        let submission = ConsentSubmission(
            propertyKey: client.propertyKey,
            subjectId: options.subjectId,
            cookieConsents: encoded.consent.forcingNecessary(),
            consentMethod: .sdk,
            identityToken: options.subjectSource == .site ? options.identityToken : nil,
            subjectSource: options.subjectSource,
            tcString: encoded.tcString,
            addtlConsent: encoded.addtlConsent,
            language: language.lowercased(),
            context: ConsentSubmissionContext.current
        )
        let client = client
        let proofFirst = await client.sendsProofFirst(accepted: captchaProofAccepted)
        // The bound cancels the submit's URLSession task. A request already sent may still be recorded
        // after it; the SDK has then dropped the decision as unrecorded and asks again next launch, and
        // the newer answer replaces that record.
        let outcome = await withBound(recordTimeoutNanoseconds) { () -> RecordOutcome in
            do {
                _ = try await client.submitConsent(submission, proofFirst: proofFirst)
                return RecordOutcome(status: nil, failure: nil)
            } catch let error as ConsentIQAPIError {
                return RecordOutcome(
                    status: error.statusCode,
                    failure: error.isCaptchaRefusal
                        ? ConsentIQLogger.captchaUnavailableRefusal
                        : "TCF consent not recorded: \(error.localizedDescription)"
                )
            } catch {
                return RecordOutcome(status: nil, failure: "TCF consent not recorded: \(error.localizedDescription)")
            }
        } ?? RecordOutcome(status: nil, failure: "TCF consent not recorded: no answer in time")
        if let failure = outcome.failure {
            logger.error(failure)
            return (false, outcome.status)
        }
        return (true, nil)
    }

    private struct StaleScreen: Error {
        let screen: TcfScreenModel
    }

    private struct RecordOutcome: Sendable {
        let status: Int?
        let failure: String?
    }

    private func emit(_ message: TcfMessage) {
        onEvent?(.native(message))
    }

    nonisolated static func isCode(_ error: ConsentIQAPIError, _ code: String) -> Bool {
        error.statusCode == 409 && (error.message == code || error.errorCode == code)
    }

    private static func code(for error: Error, otherwise: String) -> String {
        guard let error = error as? ConsentIQAPIError else { return otherwise }
        return isCode(error, TcfError.tcfOff) ? TcfError.tcfOff : otherwise
    }
}

/// The work's result, or nil when it is still running after `nanoseconds`. The caller is released at
/// the deadline even when the work cannot be interrupted (an App Attest registration in flight); the
/// work is cancelled and its late result dropped.
func withBound<T: Sendable>(_ nanoseconds: UInt64, _ work: @escaping @Sendable () async -> T) async -> T? {
    let gate = BoundGate<T>()
    let worker = WorkerBox()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            gate.set(continuation)
            let task = Task { _ = gate.finish(await work()) }
            worker.set(task)
            Task {
                try? await Task.sleep(nanoseconds: nanoseconds)
                if gate.finish(nil) { task.cancel() }
            }
        }
    } onCancel: {
        // The caller gave up (the decision's deadline): the submit's request is cancelled with it.
        worker.cancel()
        gate.finish(nil)
    }
}

private final class WorkerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var cancelled = false

    func set(_ task: Task<Void, Never>) {
        lock.lock(); defer { lock.unlock() }
        self.task = task
        if cancelled { task.cancel() }
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        task?.cancel()
    }
}

/// Resumes its continuation once, from whichever of the work and the deadline finishes first.
private final class BoundGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    func set(_ continuation: CheckedContinuation<T?, Never>) {
        lock.lock(); defer { lock.unlock() }
        self.continuation = continuation
    }

    @discardableResult
    func finish(_ value: T?) -> Bool {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
        return continuation != nil
    }
}

#if !os(tvOS)
@MainActor
func makeDefaultNativeTcfPresenter(banner: BannerConfig?) -> NativeTcfPresenting? { nil }
#endif
