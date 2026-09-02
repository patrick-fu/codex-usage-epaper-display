import AppKit

final class NativeGroupedSurface: NSStackView {
    struct ChromeMetrics: Equatable {
        var cornerRadius: CGFloat
        var borderWidth: CGFloat
    }

    private let body = NSStackView()

    static func chromeMetrics(increaseContrast: Bool) -> ChromeMetrics {
        ChromeMetrics(
            cornerRadius: 10,
            borderWidth: increaseContrast ? 2 : 1
        )
    }

    init(
        title: String? = nil,
        caption: String? = nil,
        identifier: String,
        accessibilityLabel: String? = nil,
        rows: [NSView]
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        orientation = .vertical
        alignment = .leading
        spacing = 6
        detachesHiddenViews = true
        setHuggingPriority(.defaultLow, for: .horizontal)
        setHuggingPriority(.required, for: .vertical)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier(identifier)
        setAccessibilityLabel(accessibilityLabel ?? title ?? identifier)

        if let title, !title.isEmpty {
            pinWidth(
                makeHeader(
                    title,
                    identifier: "\(identifier).title",
                    font: .systemFont(ofSize: 13, weight: .semibold)
                )
            )
        }

        configureBody(identifier: identifier, rows: rows)
        pinWidth(body)

        if let caption, !caption.isEmpty {
            pinWidth(
                makeHeader(
                    caption,
                    identifier: "\(identifier).caption",
                    font: .systemFont(ofSize: 11)
                )
            )
        }

        applyChrome()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityDisplayOptionsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyChrome()
    }

    private func configureBody(identifier: String, rows: [NSView]) {
        body.identifier = NSUserInterfaceItemIdentifier("\(identifier).body")
        body.setAccessibilityIdentifier("\(identifier).body")
        body.orientation = .vertical
        body.alignment = .width
        body.spacing = 0
        body.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)
        body.wantsLayer = true
        body.clipsToBounds = true
        body.translatesAutoresizingMaskIntoConstraints = false
        body.setHuggingPriority(.defaultLow, for: .horizontal)
        body.setHuggingPriority(.required, for: .vertical)
        body.setContentCompressionResistancePriority(.required, for: .vertical)

        for (index, row) in rows.enumerated() {
            if index > 0 {
                let separator = NSBox()
                separator.boxType = .separator
                body.addArrangedSubview(separator)
            }
            body.addArrangedSubview(row)
        }
    }

    private func makeHeader(_ text: String, identifier: String, font: NSFont) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(text)
        field.font = font
        field.textColor = .secondaryLabelColor
        field.maximumNumberOfLines = 0
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    @discardableResult
    private func pinWidth(_ view: NSView) -> NSView {
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        return view
    }

    private func applyChrome() {
        let metrics = Self.chromeMetrics(
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        effectiveAppearance.performAsCurrentDrawingAppearance {
            body.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            body.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        body.layer?.borderWidth = metrics.borderWidth
        body.layer?.cornerRadius = metrics.cornerRadius
        body.layer?.cornerCurve = .continuous
    }

    @objc private func accessibilityDisplayOptionsDidChange() {
        applyChrome()
    }
}
