import UIKit
import UniformTypeIdentifiers

/// Share Extension entry point: receives a web URL, web page or link text from
/// any app's share sheet and forwards it to Imbellis through the `imbellis://download`
/// URL scheme. The containing app then analyzes the link on its Home tab.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let iconView = UIImageView(image: UIImage(named: "icon") ?? UIImage(systemName: "water.waves"))
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let openButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)

    private var sharedURLString: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
        extractSharedURL()
    }

    private func configureView() {
        view.backgroundColor = .systemGroupedBackground

        let accent = UIColor.systemBlue

        if iconView.image?.renderingMode == .alwaysTemplate || iconView.image?.cgImage == nil {
            iconView.tintColor = accent
            iconView.contentMode = .scaleAspectFit
        } else {
            iconView.contentMode = .scaleAspectFill
            iconView.layer.cornerRadius = 16
            iconView.layer.cornerCurve = .continuous
            iconView.clipsToBounds = true
            iconView.layer.borderWidth = 0.5
            iconView.layer.borderColor = UIColor.separator.cgColor
        }
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 68),
            iconView.heightAnchor.constraint(equalToConstant: 68),
        ])

        titleLabel.text = "Imbellis"
        titleLabel.textColor = .label
        titleLabel.font = .systemFont(ofSize: 32, weight: .bold)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.text = "Looking for a link to download…"
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 4
        detailLabel.textAlignment = .center
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        spinner.color = accent
        spinner.hidesWhenStopped = true
        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false

        var config = UIButton.Configuration.filled()
        config.title = "Open in Imbellis"
        config.image = UIImage(systemName: "arrow.up.right.square")
        config.imagePadding = 6
        config.cornerStyle = .capsule
        config.baseBackgroundColor = .systemBlue
        config.baseForegroundColor = .white
        openButton.configuration = config
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)
        openButton.isHidden = true

        var copyConfig = UIButton.Configuration.tinted()
        copyConfig.title = "Copy link"
        copyConfig.image = UIImage(systemName: "doc.on.doc")
        copyConfig.imagePadding = 6
        copyConfig.cornerStyle = .capsule
        copyConfig.baseForegroundColor = accent
        copyConfig.baseBackgroundColor = accent
        copyButton.configuration = copyConfig
        copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
        copyButton.isHidden = true

        var closeConfig = UIButton.Configuration.plain()
        closeConfig.title = "Cancel"
        closeConfig.baseForegroundColor = .secondaryLabel
        closeButton.configuration = closeConfig
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.isHidden = true

        let buttonStack = UIStackView(arrangedSubviews: [openButton, copyButton, closeButton])
        buttonStack.axis = .vertical
        buttonStack.spacing = 10
        buttonStack.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, detailLabel, spinner, buttonStack])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            buttonStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
            openButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 42),
        ])
    }

    // MARK: Link extraction

    private func extractSharedURL() {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            finishWithoutURL()
            return
        }
        // Prefer a URL attachment, then a web page URL, then plain text.
        let preferredTypes = [UTType.url.identifier, UTType.plainText.identifier, UTType.text.identifier]
        for identifier in preferredTypes {
            if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(identifier) }) {
                provider.loadItem(forTypeIdentifier: identifier, options: nil) { [weak self] item, _ in
                    let candidate = Self.urlString(from: item)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        if let candidate {
                            self.accept(urlString: candidate)
                        } else {
                            self.tryNextProvider(providers, after: provider)
                        }
                    }
                }
                return
            }
        }
        finishWithoutURL()
    }

    private func tryNextProvider(_ providers: [NSItemProvider], after provider: NSItemProvider) {
        guard let index = providers.firstIndex(where: { $0 === provider }), index + 1 < providers.count else {
            finishWithoutURL()
            return
        }
        let next = providers[index + 1]
        let types = [UTType.url.identifier, UTType.plainText.identifier, UTType.text.identifier]
        for type in types where next.hasItemConformingToTypeIdentifier(type) {
            next.loadItem(forTypeIdentifier: type, options: nil) { [weak self] item, _ in
                let candidate = Self.urlString(from: item)
                DispatchQueue.main.async {
                    if let candidate {
                        self?.accept(urlString: candidate)
                    } else {
                        self?.tryNextProvider(providers, after: next)
                    }
                }
            }
            return
        }
        finishWithoutURL()
    }

    private static func urlString(from item: NSSecureCoding?) -> String? {
        if let url = item as? URL { return url.absoluteString }
        if let url = item as? NSURL { return url.absoluteString }
        if let string = item as? String { return firstURL(in: string) }
        if let string = item as? NSString { return firstURL(in: string as String) }
        // Some providers return a dictionary with a "url" entry.
        if let dict = item as? [String: Any], let url = dict["url"] as? String { return firstURL(in: url) }
        return nil
    }

    private static func firstURL(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pattern = #"https?://[^\s<>"']+"#
        if let range = trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            var candidate = String(trimmed[range])
            let trailing = CharacterSet(charactersIn: ".,;:!?)]}\"'")
            while let last = candidate.unicodeScalars.last, trailing.contains(last) {
                candidate.unicodeScalars.removeLast()
            }
            if !candidate.isEmpty { return candidate }
        }
        // Bare domain fallback.
        let bare = #"(?:www\.)?[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+(?:/[^\s<>"']*)?"#
        if let range = trimmed.range(of: bare, options: .regularExpression) {
            return "https://" + String(trimmed[range])
        }
        return nil
    }

    private func accept(urlString: String) {
        guard let target = Self.firstURL(in: urlString), let url = URL(string: target) else {
            finishWithoutURL()
            return
        }
        sharedURLString = target
        spinner.stopAnimating()
        detailLabel.text = target
        titleLabel.text = "Open in Imbellis?"
        // Try once automatically; if the system declines, offer the buttons.
        attemptOpen(url, showFallbackOnFailure: true)
    }

    private func finishWithoutURL() {
        spinner.stopAnimating()
        titleLabel.text = "No link found"
        detailLabel.text = "Share a web page, a URL, or text containing a link to send it to Imbellis."
        openButton.isHidden = true
        copyButton.isHidden = true
        closeButton.isHidden = false
    }

    private func deepLink(for target: String) -> URL? {
        var components = URLComponents()
        components.scheme = "imbellis"
        components.host = "download"
        components.queryItems = [URLQueryItem(name: "url", value: target)]
        return components.url
    }

    private func attemptOpen(_ targetURL: URL, showFallbackOnFailure: Bool) {
        guard let link = deepLink(for: targetURL.absoluteString) else {
            if showFallbackOnFailure { showManualButtons() }
            return
        }
        // Preferred: ask the extension context to open the containing app.
        extensionContext?.open(link) { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                if success {
                    self.complete(success: true)
                } else if !self.openViaResponderChain(link) {
                    if showFallbackOnFailure { self.showManualButtons() }
                }
            }
        }
    }

    /// Share extensions historically cannot call UIApplication.open directly.
    /// Walking the responder chain to the host UIApplication's openURL: works on
    /// iOS for sideloaded builds; if the selector is unavailable we fall back to
    /// the visible Open/Copy buttons.
    @discardableResult
    private func openViaResponderChain(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current !== self, current.responds(to: selector) {
                current.perform(selector, with: url)
                complete(success: true)
                return true
            }
            responder = current.next
        }
        return false
    }

    private func showManualButtons() {
        spinner.stopAnimating()
        titleLabel.text = "Open in Imbellis"
        if let value = sharedURLString { detailLabel.text = value }
        openButton.isHidden = false
        copyButton.isHidden = false
        closeButton.isHidden = false
    }

    private func complete(success: Bool) {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: { _ in
            if success { self.dismiss(animated: false) }
        })
    }

    // MARK: Actions

    @objc private func openTapped() {
        guard let value = sharedURLString, let target = URL(string: value) else { return }
        attemptOpen(target, showFallbackOnFailure: false)
    }

    @objc private func copyTapped() {
        guard let value = sharedURLString else { return }
        UIPasteboard.general.string = value
        detailLabel.text = "Link copied. Open Imbellis and tap the clipboard button on Home."
        copyButton.isHidden = true
        openButton.isHidden = true
    }

    @objc private func closeTapped() {
        extensionContext?.cancelRequest(withError: NSError(domain: "com.dan1165.imbellis.share", code: 0))
    }
}
