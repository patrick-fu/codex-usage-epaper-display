import AppKit
import Foundation

struct AboutBuildInfo: Equatable {
    let shortVersion: String?
    let buildVersion: String?

    init(shortVersion: String?, buildVersion: String?) {
        self.shortVersion = Self.normalized(shortVersion)
        self.buildVersion = Self.normalized(buildVersion)
    }

    init(infoDictionary: [String: Any]?) {
        shortVersion = Self.value(
            for: "CFBundleShortVersionString",
            in: infoDictionary
        )
        buildVersion = Self.value(for: "CFBundleVersion", in: infoDictionary)
    }

    init(bundle: Bundle) {
        self.init(infoDictionary: bundle.infoDictionary)
    }

    var displayText: String {
        "Version \(shortVersion ?? "unknown") · Build \(buildVersion ?? "unknown")"
    }

    private static func value(for key: String, in dictionary: [String: Any]?) -> String? {
        guard let raw = dictionary?[key] else { return nil }
        if let value = raw as? String { return normalized(value) }
        if let value = raw as? NSNumber { return normalized(value.stringValue) }
        return nil
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

@MainActor
final class AboutPageController: NSObject {
    let rootView = NSView()
    let buildInfo: AboutBuildInfo
    let disclosureText = ReleaseDisclosures.bilingualText

    private let disclosureStart = AboutDisclosureField()
    private weak var pageScroll: NSScrollView?

    init(buildInfo: AboutBuildInfo = AboutBuildInfo(bundle: .main)) {
        self.buildInfo = buildInfo
        super.init()
        build()
    }

    private func build() {
        rootView.identifier = NSUserInterfaceItemIdentifier("section.about")
        rootView.setAccessibilityIdentifier("section.about")
        rootView.setAccessibilityLabel("关于 UsageInk")

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("about.scroll")
        scroll.setAccessibilityIdentifier("about.scroll")
        scroll.setAccessibilityLabel("关于 UsageInk 页面内容")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        pageScroll = scroll
        rootView.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: rootView.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])

        let eyebrow = Self.label(
            "关于",
            identifier: "about.eyebrow",
            accessibilityLabel: "关于"
        )
        eyebrow.font = .systemFont(ofSize: 13, weight: .semibold)
        eyebrow.textColor = .secondaryLabelColor

        let title = Self.label(
            "UsageInk",
            identifier: "section.about.title",
            accessibilityLabel: "UsageInk"
        )
        title.font = .systemFont(ofSize: 28, weight: .semibold)

        let build = Self.label(
            buildInfo.displayText,
            identifier: "about.build",
            accessibilityLabel: "UsageInk \(buildInfo.displayText)"
        )
        build.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        build.textColor = .secondaryLabelColor

        let intro = NSTextField(
            wrappingLabelWithString: "把 Codex Account 与这台 Mac 上的本机活动整理为电子纸视图。版本信息来自当前应用包；缺失值会明确显示 unknown。"
        )
        intro.identifier = NSUserInterfaceItemIdentifier("about.intro")
        intro.setAccessibilityIdentifier("about.intro")
        intro.setAccessibilityLabel(intro.stringValue)
        intro.textColor = .secondaryLabelColor
        intro.maximumNumberOfLines = 3

        let disclosureButton = NSButton(
            title: "查看完整披露",
            target: self,
            action: #selector(revealDisclosure)
        )
        disclosureButton.identifier = NSUserInterfaceItemIdentifier("about.action.disclosure")
        disclosureButton.setAccessibilityIdentifier("about.action.disclosure")
        disclosureButton.setAccessibilityLabel("查看完整披露")
        disclosureButton.setAccessibilityHelp("在此页面滚动到隐私与公开输出披露。")
        disclosureButton.bezelStyle = .rounded

        let header = NSStackView(views: [eyebrow, title, build, intro, disclosureButton])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 7

        let productCard = makeProductCard()
        let privacyCard = makeDisclosureCard(
            identifier: "about.card.privacy",
            title: "隐私与公开输出 / Privacy & public output",
            text: [ReleaseDisclosures.englishPrivacy, ReleaseDisclosures.chinesePrivacy]
                .joined(separator: "\n\n"),
            textIdentifier: "about.disclosure.privacy",
            textField: disclosureStart
        )
        let distributionCard = makeDisclosureCard(
            identifier: "about.card.distribution",
            title: "分发 / Distribution",
            text: [ReleaseDisclosures.englishInstall, ReleaseDisclosures.chineseInstall]
                .joined(separator: "\n\n"),
            textIdentifier: "about.disclosure.distribution"
        )
        let limitationsCard = makeDisclosureCard(
            identifier: "about.card.limitations",
            title: "限制 / Limitations",
            text: [ReleaseDisclosures.englishLimitations, ReleaseDisclosures.chineseLimitations]
                .joined(separator: "\n\n"),
            textIdentifier: "about.disclosure.limitations"
        )

        let content = NSStackView(
            views: [header, productCard, privacyCard, distributionCard, limitationsCard]
        )
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 18
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -32),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -28),
            header.widthAnchor.constraint(equalTo: content.widthAnchor),
            intro.widthAnchor.constraint(equalTo: header.widthAnchor),
            productCard.widthAnchor.constraint(equalTo: content.widthAnchor),
            privacyCard.widthAnchor.constraint(equalTo: content.widthAnchor),
            distributionCard.widthAnchor.constraint(equalTo: content.widthAnchor),
            limitationsCard.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
    }

    private func makeProductCard() -> NSView {
        let card = AboutPageCard()
        card.identifier = NSUserInterfaceItemIdentifier("about.card.product")
        card.setAccessibilityIdentifier("about.card.product")
        card.setAccessibilityLabel("UsageInk 产品信息")

        let heading = NSTextField(labelWithString: "产品")
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        let rows = [
            Self.productRow(
                label: "用途",
                value: "将 Codex Account 与本机活动组合为 EPD RAM-only 预览",
                identifier: "about.product.purpose"
            ),
            Self.productRow(
                label: "Target",
                value: "EPD-nRF5 · 4.2 英寸 400×300 · UC8176 BWR",
                identifier: "about.product.target"
            ),
            Self.productRow(
                label: "产品边界",
                value: "本机 macOS 应用 · 绑定显示器为物理可见的公开输出",
                identifier: "about.product.boundary"
            ),
        ]
        let stack = NSStackView(views: [heading] + rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
        ])
        for row in rows {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return card
    }

    private func makeDisclosureCard(
        identifier: String,
        title: String,
        text: String,
        textIdentifier: String,
        textField: NSTextField? = nil
    ) -> NSView {
        let card = AboutPageCard()
        card.identifier = NSUserInterfaceItemIdentifier(identifier)
        card.setAccessibilityIdentifier(identifier)
        card.setAccessibilityLabel(title)

        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        let disclosure = textField ?? NSTextField(wrappingLabelWithString: "")
        disclosure.stringValue = text
        disclosure.identifier = NSUserInterfaceItemIdentifier(textIdentifier)
        disclosure.setAccessibilityIdentifier(textIdentifier)
        disclosure.setAccessibilityLabel(title)
        disclosure.font = .systemFont(ofSize: 12)
        disclosure.textColor = .secondaryLabelColor
        disclosure.maximumNumberOfLines = 0
        disclosure.isSelectable = true
        disclosure.lineBreakMode = .byWordWrapping
        disclosure.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [heading, disclosure])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            disclosure.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return card
    }

    private static func productRow(label: String, value: String, identifier: String) -> NSView {
        let labelField = NSTextField(labelWithString: label)
        labelField.font = .systemFont(ofSize: 12, weight: .semibold)
        labelField.textColor = .secondaryLabelColor
        labelField.setContentHuggingPriority(.required, for: .horizontal)
        labelField.widthAnchor.constraint(equalToConstant: 78).isActive = true

        let valueField = NSTextField(wrappingLabelWithString: value)
        valueField.identifier = NSUserInterfaceItemIdentifier(identifier)
        valueField.setAccessibilityIdentifier(identifier)
        valueField.setAccessibilityLabel("\(label)：\(value)")
        valueField.maximumNumberOfLines = 3
        valueField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [labelField, valueField])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        return row
    }

    private static func label(
        _ text: String,
        identifier: String,
        accessibilityLabel: String
    ) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(accessibilityLabel)
        return field
    }

    @objc private func revealDisclosure() {
        disclosureStart.scrollToVisible(disclosureStart.bounds)
        _ = rootView.window?.makeFirstResponder(disclosureStart)
        disclosureStart.setAccessibilityFocused(true)
        NSAccessibility.post(element: disclosureStart, notification: .focusedUIElementChanged)
        pageScroll?.flashScrollers()
    }
}

private final class AboutDisclosureField: NSTextField {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        isSelectable = true
        isBezeled = false
        drawsBackground = false
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
    }

    convenience init() {
        self.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
}

private final class AboutPageCard: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
        layer?.borderWidth = 1
        layer?.cornerRadius = 12
    }
}
