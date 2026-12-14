#if os(tvOS)
import SwiftUI
import UIKit

final class NativeTcfHostingController: UIHostingController<NativeTcfScreen> {
    var isFinishing = false
    var onDismissedExternally: (() -> Void)?
    weak var model: NativeTcfViewModel?

    // UIKit dismisses a presented controller on Menu when SwiftUI does not take the press, which would
    // let a first prompt, or one waiting on its decision, close without a choice.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .menu }), let model, !model.menuIsHandled {
            return
        }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .menu }), let model, !model.menuIsHandled {
            return
        }
        super.pressesEnded(presses, with: event)
    }

    // A full-screen presentation never reports to a presentation delegate, so an app dismissing it is caught here.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard !isFinishing, isBeingDismissed || presentingViewController == nil else { return }
        isFinishing = true
        onDismissedExternally?()
    }
}

@MainActor
final class TvNativeTcfPresenter: NativeTcfPresenting {
    private let banner: BannerConfig?
    private var controller: NativeTcfHostingController?

    init(banner: BannerConfig?) {
        self.banner = banner
    }

    func present(_ model: NativeTcfViewModel, from presenter: AnyObject?, onDismissedExternally: @escaping () -> Void) -> Bool {
        guard let host = Presentation.topmost(from: (presenter as? UIViewController) ?? Presentation.topViewController()),
              host.viewIfLoaded?.window != nil else { return false }
        let controller = NativeTcfHostingController(rootView: NativeTcfScreen(model: model, banner: banner))
        controller.modalPresentationStyle = .fullScreen
        controller.onDismissedExternally = onDismissedExternally
        controller.model = model
        self.controller = controller
        host.present(controller, animated: true)
        // UIKit refuses some presentations (one already in flight, a detached host) with only a console warning.
        return controller.presentingViewController != nil
    }

    func dismiss() {
        guard let controller else { return }
        self.controller = nil
        controller.isFinishing = true
        if controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true)
        }
    }
}

@MainActor
func makeDefaultNativeTcfPresenter(banner: BannerConfig?) -> NativeTcfPresenting? {
    TvNativeTcfPresenter(banner: banner)
}
#endif
