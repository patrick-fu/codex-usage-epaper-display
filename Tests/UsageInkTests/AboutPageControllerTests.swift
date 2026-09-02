import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class AboutPageControllerTests: XCTestCase {
    func testBuildInfoParsesBundleKeysAndUsesExplicitUnknownFallbacks() {
        let parsed = AboutBuildInfo(infoDictionary: [
            "CFBundleShortVersionString": " 0.1.0 ",
            "CFBundleVersion": 42,
        ])

        XCTAssertEqual(parsed.shortVersion, "0.1.0")
        XCTAssertEqual(parsed.buildVersion, "42")
        XCTAssertEqual(parsed.displayText, "Version 0.1.0 · Build 42")

        let missing = AboutBuildInfo(infoDictionary: [
            "CFBundleShortVersionString": " \n ",
            "CFBundleVersion": NSObject(),
        ])
        XCTAssertNil(missing.shortVersion)
        XCTAssertNil(missing.buildVersion)
        XCTAssertEqual(missing.displayText, "Version unknown · Build unknown")

        let partial = AboutBuildInfo(shortVersion: "1.2.3", buildVersion: nil)
        XCTAssertEqual(partial.displayText, "Version 1.2.3 · Build unknown")
    }

    func testPageExposesStableAccessibilityContractAndCanonicalDisclosure() throws {
        let controller = AboutPageController(
            buildInfo: AboutBuildInfo(shortVersion: "0.1.0", buildVersion: "7")
        )

        XCTAssertEqual(controller.rootView.identifier?.rawValue, "section.about")
        XCTAssertEqual(text("section.about.title", in: controller), "UsageInk")
        XCTAssertEqual(text("about.build", in: controller), "Version 0.1.0 · Build 7")
        XCTAssertEqual(
            text("about.product.purpose", in: controller),
            "将 Codex Account 与本机活动组合为 EPD RAM-only 预览"
        )
        XCTAssertEqual(
            text("about.product.target", in: controller),
            "EPD-nRF5 · 4.2 英寸 400×300 · UC8176 BWR"
        )

        let privacy = text("about.disclosure.privacy", in: controller)
        let distribution = text("about.disclosure.distribution", in: controller)
        let limitations = text("about.disclosure.limitations", in: controller)
        XCTAssertEqual(
            [privacy, distribution, limitations].joined(separator: "\n\n"),
            ReleaseDisclosures.bilingualText
        )
        XCTAssertEqual(controller.disclosureText, ReleaseDisclosures.bilingualText)
        XCTAssertTrue(privacy.contains("Bound Display is physically visible public output"))
        XCTAssertTrue(privacy.contains("绑定显示器是物理可见的公开输出"))
        XCTAssertTrue(distribution.contains("Local non-release builds"))
        XCTAssertTrue(distribution.contains("本地非发布构建"))
        XCTAssertTrue(limitations.contains("This build does not claim Release Ready"))
        XCTAssertTrue(limitations.contains("此构建不宣称 Release Ready"))

        for identifier in [
            "section.about", "section.about.title", "about.scroll", "about.build",
            "about.card.product", "about.product.purpose", "about.product.target",
            "about.product.boundary", "about.action.disclosure", "about.card.privacy",
            "about.disclosure.privacy", "about.card.distribution",
            "about.disclosure.distribution", "about.card.limitations",
            "about.disclosure.limitations",
        ] {
            let view = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            XCTAssertEqual(view.accessibilityIdentifier(), identifier)
            XCTAssertFalse((view.accessibilityLabel() ?? "").isEmpty, identifier)
        }

        let rendered = allText(in: controller.rootView)
        XCTAssertFalse(rendered.contains("MIT"))
        XCTAssertFalse(rendered.contains("github.com"))
        XCTAssertFalse(rendered.contains("此构建已签名"))
    }

    func testDisclosureActionStaysInsidePageAndRevealsDisclosure() throws {
        let controller = AboutPageController(
            buildInfo: AboutBuildInfo(shortVersion: "0.1.0", buildVersion: "1")
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = controller.rootView
        window.layoutIfNeeded()

        let scroll = try XCTUnwrap(find("about.scroll", in: controller.rootView) as? NSScrollView)
        let privacy = try XCTUnwrap(
            find("about.disclosure.privacy", in: controller.rootView) as? NSTextField
        )
        let button = try XCTUnwrap(
            find("about.action.disclosure", in: controller.rootView) as? NSButton
        )
        let documentHeight = try XCTUnwrap(scroll.documentView).bounds.height
        scroll.contentView.scroll(to: NSPoint(x: 0, y: documentHeight))
        scroll.reflectScrolledClipView(scroll.contentView)
        let before = scroll.contentView.bounds.origin.y

        button.performClick(nil)

        XCTAssertLessThan(scroll.contentView.bounds.origin.y, before)
        XCTAssertTrue(scroll.documentVisibleRect.intersects(privacy.frameInDocument))
        XCTAssertTrue(
            window.firstResponder === privacy
                || privacy.currentEditor() === window.firstResponder
                || privacy.isAccessibilityFocused()
        )
    }

    func testFullPageScrollFitsMainWindowWidthAndCardsAdaptToDarkAppearance() throws {
        let controller = AboutPageController(
            buildInfo: AboutBuildInfo(shortVersion: "0.1.0", buildVersion: "1")
        )
        controller.rootView.frame = NSRect(x: 0, y: 0, width: 840, height: 820)
        controller.rootView.layoutSubtreeIfNeeded()

        let scroll = try XCTUnwrap(find("about.scroll", in: controller.rootView) as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let cards = [
            "about.card.product", "about.card.privacy",
            "about.card.distribution", "about.card.limitations",
        ].compactMap { find($0, in: controller.rootView) }

        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertFalse(scroll.hasHorizontalScroller)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentView.bounds.height)
        for card in cards {
            XCTAssertGreaterThan(card.frame.width, 0)
            XCTAssertLessThanOrEqual(card.frame.maxX, document.bounds.maxX)
        }

        let card = try XCTUnwrap(cards.first)
        let body = try XCTUnwrap(find("about.card.product.body", in: card))
        let light = try XCTUnwrap(body.layer?.backgroundColor)
        controller.rootView.appearance = NSAppearance(named: .darkAqua)
        controller.rootView.viewDidChangeEffectiveAppearance()
        controller.rootView.layoutSubtreeIfNeeded()
        let dark = try XCTUnwrap(body.layer?.backgroundColor)
        XCTAssertNotEqual(light, dark)
    }

    func testContentColumnCapsAt720AndStaysCenteredWithWideWindows() throws {
        let controller = AboutPageController(
            buildInfo: AboutBuildInfo(shortVersion: "0.1.0", buildVersion: "1")
        )
        let cards = [
            "about.card.product", "about.card.privacy",
            "about.card.distribution", "about.card.limitations",
        ]

        for width in [1440.0, 1080.0] {
            controller.rootView.frame = NSRect(x: 0, y: 0, width: width, height: 820)
            controller.rootView.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(find("about.scroll", in: controller.rootView) as? NSScrollView)
            let document = try XCTUnwrap(scroll.documentView)

            for identifier in cards {
                let card = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
                let frame = card.convert(card.bounds, to: document)
                XCTAssertLessThanOrEqual(frame.width, 720.5, identifier)
                XCTAssertEqual(frame.midX, document.bounds.midX, accuracy: 0.5, identifier)
                XCTAssertGreaterThanOrEqual(frame.minX, 28, identifier)
                XCTAssertGreaterThanOrEqual(document.bounds.maxX - frame.maxX, 28, identifier)
            }
        }
    }

    func testCardsUseGroupedInsetSurfaceAndKeepStableRowContract() throws {
        let controller = AboutPageController(
            buildInfo: AboutBuildInfo(shortVersion: "0.1.0", buildVersion: "1")
        )

        for identifier in [
            "about.card.product", "about.card.privacy",
            "about.card.distribution", "about.card.limitations",
        ] {
            let card = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            XCTAssertTrue(card is NativeGroupedSurface)
            XCTAssertNotNil(find("\(identifier).body", in: card))
        }

        let purpose = try XCTUnwrap(find("about.product.purpose", in: controller.rootView))
        XCTAssertEqual(purpose.accessibilityRole(), .staticText)
        XCTAssertEqual(purpose.accessibilityIdentifier(), "about.product.purpose")
    }

    private func text(_ identifier: String, in controller: AboutPageController) -> String {
        guard let field = find(identifier, in: controller.rootView) as? NSTextField else {
            XCTFail("Missing text field \(identifier)")
            return ""
        }
        return field.stringValue
    }

    private func find(_ identifier: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == identifier { return view }
        for child in view.subviews {
            if let found = find(identifier, in: child) { return found }
        }
        if let document = (view as? NSScrollView)?.documentView {
            return find(identifier, in: document)
        }
        return nil
    }

    private func allText(in view: NSView) -> String {
        var values: [String] = []
        if let field = view as? NSTextField { values.append(field.stringValue) }
        for child in view.subviews { values.append(allText(in: child)) }
        if let document = (view as? NSScrollView)?.documentView {
            values.append(allText(in: document))
        }
        return values.joined(separator: "\n")
    }
}

private extension NSView {
    var frameInDocument: NSRect {
        guard let document = enclosingScrollView?.documentView else { return frame }
        return convert(bounds, to: document)
    }
}
