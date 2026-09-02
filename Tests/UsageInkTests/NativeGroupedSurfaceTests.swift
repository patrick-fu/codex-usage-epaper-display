import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class NativeGroupedSurfaceTests: XCTestCase {
    func testSurfaceExposesTitleCaptionRowsAndPassthroughIdentifiers() throws {
        let leading = labeledRow("Plan", identifier: "sources.card.account.plan")
        let trailing = labeledRow("Plus", identifier: "sources.card.account.quota")
        let surface = NativeGroupedSurface(
            title: "账户",
            caption: "不会登录或修改 Codex 账户。",
            identifier: "sources.card.account",
            accessibilityLabel: "Codex Account",
            rows: [leading, trailing]
        )

        XCTAssertTrue(surface is NSStackView)
        XCTAssertEqual(surface.identifier?.rawValue, "sources.card.account")
        XCTAssertEqual(surface.accessibilityIdentifier(), "sources.card.account")
        XCTAssertEqual(surface.accessibilityRole(), .group)
        XCTAssertEqual(surface.accessibilityLabel(), "Codex Account")

        let title = try XCTUnwrap(find("sources.card.account.title", in: surface) as? NSTextField)
        XCTAssertEqual(title.stringValue, "账户")
        XCTAssertEqual(title.accessibilityIdentifier(), "sources.card.account.title")
        XCTAssertEqual(title.accessibilityLabel(), "账户")
        XCTAssertEqual(title.textColor, .secondaryLabelColor)

        let caption = try XCTUnwrap(find("sources.card.account.caption", in: surface) as? NSTextField)
        XCTAssertEqual(caption.stringValue, "不会登录或修改 Codex 账户。")
        XCTAssertEqual(caption.accessibilityIdentifier(), "sources.card.account.caption")
        XCTAssertEqual(caption.accessibilityLabel(), "不会登录或修改 Codex 账户。")
        XCTAssertEqual(caption.textColor, .secondaryLabelColor)

        let body = try XCTUnwrap(find("sources.card.account.body", in: surface))
        XCTAssertEqual(body.accessibilityIdentifier(), "sources.card.account.body")
        XCTAssertFalse(body.isAccessibilityElement())

        XCTAssertIdentical(find("sources.card.account.plan", in: surface), leading)
        XCTAssertEqual(leading.accessibilityIdentifier(), "sources.card.account.plan")
        XCTAssertEqual(leading.accessibilityLabel(), "Plan")
        XCTAssertIdentical(find("sources.card.account.quota", in: surface), trailing)
    }

    func testOmittedTitleAndCaptionDoNotOccupyLayout() {
        let row = labeledRow("可用", identifier: "row.status")
        let surface = NativeGroupedSurface(identifier: "settings.store", rows: [row])

        XCTAssertNil(find("settings.store.title", in: surface))
        XCTAssertNil(find("settings.store.caption", in: surface))
        XCTAssertEqual(surface.accessibilityLabel(), "settings.store")
        XCTAssertNotNil(find("settings.store.body", in: surface))
        XCTAssertNotNil(find("row.status", in: surface))
    }

    func testNativeSeparatorsJoinRowsWithoutTrailingLine() {
        let rows = [
            labeledRow("Account", identifier: "row.account"),
            labeledRow("Plan", identifier: "row.plan"),
            labeledRow("Quota", identifier: "row.quota"),
        ]
        let surface = NativeGroupedSurface(identifier: "group.account", rows: rows)
        let boxes = separatorBoxes(in: surface)
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes.map(\.boxType), [.separator, .separator])

        let single = NativeGroupedSurface(
            identifier: "group.single",
            rows: [labeledRow("Only", identifier: "row.only")]
        )
        XCTAssertTrue(separatorBoxes(in: single).isEmpty)
    }

    func testOnlyBodyCarriesOpaqueSystemChrome() throws {
        let surface = laidOut(
            NativeGroupedSurface(
                title: "本机活动",
                identifier: "sources.card.activity",
                rows: [labeledRow("Today", identifier: "row.today")]
            )
        )
        let body = try XCTUnwrap(find("sources.card.activity.body", in: surface))
        XCTAssertFalse(containsGlassOrBlur(body))
        XCTAssertFalse(containsGlassOrBlur(surface))
        XCTAssertFalse(surface.wantsLayer)
        XCTAssertNotNil(body.layer)
        XCTAssertNil(surface.layer?.backgroundColor)
        XCTAssertEqual(body.layer?.backgroundColor?.alpha ?? 0, 1, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(body.layer?.borderWidth ?? 0, 1)
        XCTAssertGreaterThan(body.layer?.cornerRadius ?? 0, 0)

        body.effectiveAppearance.performAsCurrentDrawingAppearance {
            XCTAssertEqual(body.layer?.backgroundColor, NSColor.controlBackgroundColor.cgColor)
            XCTAssertEqual(body.layer?.borderColor, NSColor.separatorColor.cgColor)
        }
    }

    func testIncreaseContrastThickensBodyBorder() {
        let regular = NativeGroupedSurface.chromeMetrics(increaseContrast: false)
        let increaseContrast = NativeGroupedSurface.chromeMetrics(increaseContrast: true)

        XCTAssertEqual(regular.borderWidth, 1)
        XCTAssertEqual(increaseContrast.borderWidth, 2)
        XCTAssertEqual(regular.cornerRadius, increaseContrast.cornerRadius)

        let surface = laidOut(
            NativeGroupedSurface(
                identifier: "group.live",
                rows: [labeledRow("Status", identifier: "row.status")]
            )
        )
        let body = find("group.live.body", in: surface)
        let expected = NativeGroupedSurface.chromeMetrics(
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        XCTAssertEqual(body?.layer?.borderWidth, expected.borderWidth)
        XCTAssertEqual(body?.layer?.backgroundColor?.alpha ?? 0, 1, accuracy: 0.01)
    }

    func testBodyFollowsEffectiveAppearance() throws {
        let surface = laidOut(
            NativeGroupedSurface(
                identifier: "group.appearance",
                rows: [labeledRow("Status", identifier: "row.status")]
            )
        )
        let body = try XCTUnwrap(find("group.appearance.body", in: surface))

        surface.appearance = NSAppearance(named: .aqua)
        surface.viewDidChangeEffectiveAppearance()
        let light = try XCTUnwrap(body.layer?.backgroundColor)

        surface.appearance = NSAppearance(named: .darkAqua)
        surface.viewDidChangeEffectiveAppearance()
        let dark = try XCTUnwrap(body.layer?.backgroundColor)

        XCTAssertNotEqual(light, dark)
        body.effectiveAppearance.performAsCurrentDrawingAppearance {
            XCTAssertEqual(body.layer?.backgroundColor, NSColor.controlBackgroundColor.cgColor)
        }
    }

    func testAccessibilityDisplayChangeRestoresBodySystemChrome() throws {
        let surface = laidOut(
            NativeGroupedSurface(
                identifier: "group.accessibility",
                rows: [labeledRow("Status", identifier: "row.status")]
            )
        )
        let body = try XCTUnwrap(find("group.accessibility.body", in: surface))
        body.layer?.backgroundColor = NSColor.clear.cgColor
        body.layer?.borderWidth = 0

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared
        )

        let expected = NativeGroupedSurface.chromeMetrics(
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        XCTAssertEqual(body.layer?.borderWidth, expected.borderWidth)
        XCTAssertFalse(surface.wantsLayer)
        XCTAssertNil(surface.layer?.backgroundColor)
        XCTAssertEqual(body.layer?.backgroundColor?.alpha ?? 0, 1, accuracy: 0.01)
        XCTAssertFalse(containsGlassOrBlur(body))
    }

    func testAccessibilityObserverDoesNotRetainSurfaceAfterRelease() {
        weak var releasedSurface: NativeGroupedSurface?

        autoreleasepool {
            var surface: NativeGroupedSurface? = NativeGroupedSurface(
                identifier: "group.release",
                rows: [labeledRow("Status", identifier: "row.status")]
            )
            releasedSurface = surface
            surface = nil
        }

        XCTAssertNil(releasedSurface)
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared
        )
    }

    func testHeightFollowsContentAndDropsIntoStackView() {
        let compact = laidOut(
            NativeGroupedSurface(
                title: "设置",
                identifier: "group.compact",
                rows: [labeledRow("Auto", identifier: "row.auto")]
            ),
            width: 420
        )
        let wrapped = laidOut(
            NativeGroupedSurface(
                title: "设置",
                caption: String(repeating: "说明文字 ", count: 24),
                identifier: "group.wrapped",
                rows: [
                    wrappingRow(String(repeating: "很长的行内容 ", count: 18), identifier: "row.long"),
                    labeledRow("Save", identifier: "row.save"),
                ]
            ),
            width: 240
        )
        XCTAssertGreaterThan(compact.frame.height, 0)
        XCTAssertGreaterThan(wrapped.frame.height, compact.frame.height)

        let page = NSStackView()
        page.orientation = .vertical
        page.alignment = .leading
        page.translatesAutoresizingMaskIntoConstraints = false
        let nested = NativeGroupedSurface(
            identifier: "group.nested",
            rows: [labeledRow("Rebuild", identifier: "row.rebuild")]
        )
        page.addArrangedSubview(nested)
        XCTAssertEqual(nested.superview, page)
        XCTAssertFalse(nested.translatesAutoresizingMaskIntoConstraints)
    }

    private func labeledRow(_ text: String, identifier: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(text)
        return field
    }

    private func wrappingRow(_ text: String, identifier: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(text)
        field.preferredMaxLayoutWidth = 200
        return field
    }

    private func laidOut(_ surface: NativeGroupedSurface, width: CGFloat = 420) -> NativeGroupedSurface {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 900))
        host.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(surface)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: width),
            surface.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            surface.topAnchor.constraint(equalTo: host.topAnchor),
        ])
        host.layoutSubtreeIfNeeded()
        return surface
    }

    private func find(_ identifier: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == identifier || view.accessibilityIdentifier() == identifier {
            return view
        }
        if let stack = view as? NSStackView {
            for child in stack.arrangedSubviews {
                if let found = find(identifier, in: child) { return found }
            }
        }
        for child in view.subviews {
            if let found = find(identifier, in: child) { return found }
        }
        return nil
    }

    private func separatorBoxes(in view: NSView) -> [NSBox] {
        var boxes: [NSBox] = []
        if let box = view as? NSBox, box.boxType == .separator {
            boxes.append(box)
        }
        for child in view.subviews {
            boxes.append(contentsOf: separatorBoxes(in: child))
        }
        return boxes
    }

    private func containsGlassOrBlur(_ view: NSView) -> Bool {
        let glass = NSClassFromString("NSGlassEffectView")
        if let glass, view.isKind(of: glass) { return true }
        if view is NSVisualEffectView { return true }
        if view.layer?.backgroundFilters?.isEmpty == false { return true }
        if view.layer?.filters?.isEmpty == false { return true }
        return view.subviews.contains(where: containsGlassOrBlur)
    }
}
