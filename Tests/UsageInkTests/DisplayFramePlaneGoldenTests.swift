import CoreGraphics
import XCTest
@testable import UsageInk

final class DisplayFramePlaneGoldenTests: XCTestCase {
    func testValidFixturePlaneDigestAndStructuralPixels() throws {
        let frame = try DisplayFrameComposer.compose(DisplayFrameFixtures.input())
        assertPlaneShape(frame)
        assertTitleAndTickerRules(frame)
        assertHeroProgress(frame, percent: 19, fill: .red)
        XCTAssertTrue(
            DisplayFrameFixtures.contains(.red, in: QuotaFocusLayout.heroRect, frame: frame)
        )
        assertDigest(frame, black: DisplayFramePlaneGoldens.validBlackSHA256, red: DisplayFramePlaneGoldens.validRedSHA256, label: "valid")
    }

    func testStaleFixturePlaneDigestKeepsValuesAndPaintsBadges() throws {
        let frame = try DisplayFrameComposer.compose(
            DisplayFrameFixtures.input(account: DisplayFrameFixtures.staleAccount())
        )
        assertPlaneShape(frame)
        assertTitleAndTickerRules(frame)
        assertHeroProgress(frame, percent: 19, fill: .red)
        XCTAssertTrue(
            DisplayFrameFixtures.contains(.black, in: QuotaFocusLayout.heroBadgeRect, frame: frame)
        )
        let ticker = QuotaFocusLayout.tickerCellRects(count: 3)[0]
        XCTAssertTrue(
            DisplayFrameFixtures.contains(
                .black,
                in: QuotaFocusLayout.tickerBadgeRect(in: ticker),
                frame: frame
            )
        )
        XCTAssertEqual(
            DisplayFrameFixtures.ink(atX: Int(ticker.maxX) - 2, y: Int(QuotaFocusLayout.tickerBadgeRect(in: ticker).midY), frame: frame),
            .paper
        )
        assertDigest(frame, black: DisplayFramePlaneGoldens.staleBlackSHA256, red: DisplayFramePlaneGoldens.staleRedSHA256, label: "stale")
    }

    func testBalancedTypicalFixturePlaneDigestAndMargins() throws {
        var preferences = DisplayPreferences.default
        preferences.displayStyle = .balanced
        let frame = try DisplayFrameComposer.compose(DisplayFrameFixtures.input(preferences: preferences))
        assertPlaneShape(frame)
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: 15, y: 150, frame: frame), .paper)
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: 16, y: Int(BalancedLayout.titleRuleRect.minY), frame: frame), .black)
        XCTAssertTrue(DisplayFrameFixtures.contains(.red, in: BalancedLayout.bodyRect, frame: frame))
        assertDigest(
            frame,
            black: DisplayFramePlaneGoldens.balancedValidBlackSHA256,
            red: DisplayFramePlaneGoldens.balancedValidRedSHA256,
            label: "balanced-valid"
        )
    }

    func testActivityFocusTypicalFixturePlaneDigestAndQuotaPlacement() throws {
        var preferences = DisplayPreferences.default
        preferences.displayStyle = .activityFocus
        let frame = try DisplayFrameComposer.compose(DisplayFrameFixtures.input(preferences: preferences))
        assertPlaneShape(frame)
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: 13, y: 150, frame: frame), .paper)
        let quotas = ActivityFocusLayout.quotaRects(count: 2)
        XCTAssertTrue(DisplayFrameFixtures.contains(.red, in: quotas[1], frame: frame))
        XCTAssertFalse(
            DisplayFrameFixtures.contains(
                .red,
                in: ActivityFocusLayout.primaryRect(hasSecondary: true, hasQuotas: true),
                frame: frame
            )
        )
        assertDigest(
            frame,
            black: DisplayFramePlaneGoldens.activityValidBlackSHA256,
            red: DisplayFramePlaneGoldens.activityValidRedSHA256,
            label: "activity-valid"
        )
    }

    func testUnavailableFixtureHasNoQuotaProgressAndNoRedAccent() throws {
        var preferences = DisplayPreferences.default
        preferences.modules.quota = false
        let frame = try DisplayFrameComposer.compose(
            DisplayFrameFixtures.input(
                preferences: preferences,
                account: DisplayFrameFixtures.unavailableAccount(),
                local: DisplayFrameFixtures.unavailableLocal()
            )
        )
        assertPlaneShape(frame)
        assertTitleAndTickerRules(frame)
        XCTAssertFalse(
            DisplayFrameFixtures.contains(.red, in: QuotaFocusLayout.contentRect, frame: frame)
        )
        let inset = QuotaFocusLayout.heroProgressTrackRect.insetBy(dx: 1, dy: 1)
        XCTAssertFalse(DisplayFrameFixtures.contains(.black, in: inset, frame: frame))
        XCTAssertFalse(DisplayFrameFixtures.contains(.red, in: inset, frame: frame))
        XCTAssertEqual(frame.redPlane, Data(repeating: 0xFF, count: 15_000))
        assertDigest(frame, black: DisplayFramePlaneGoldens.unavailableBlackSHA256, red: DisplayFramePlaneGoldens.unavailableRedSHA256, label: "unavailable")
    }

    private func assertPlaneShape(_ frame: DisplayFrame) {
        XCTAssertEqual(frame.blackPlane.count, 15_000)
        XCTAssertEqual(frame.redPlane.count, 15_000)
    }

    private func assertDigest(
        _ frame: DisplayFrame,
        black: String,
        red: String,
        label: String
    ) {
        let blackHex = DisplayFrameFixtures.sha256Hex(frame.blackPlane)
        let redHex = DisplayFrameFixtures.sha256Hex(frame.redPlane)
        XCTAssertEqual(blackHex, black, "\(label) black=\(blackHex) red=\(redHex)")
        XCTAssertEqual(redHex, red, "\(label) black=\(blackHex) red=\(redHex)")
    }

    private func assertTitleAndTickerRules(_ frame: DisplayFrame) {
        let titleY = Int(QuotaFocusLayout.titleRuleRect.minY)
        for x in 14..<386 {
            XCTAssertEqual(
                DisplayFrameFixtures.ink(atX: x, y: titleY, frame: frame),
                .black,
                "title rule x=\(x)"
            )
        }
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: 0, y: titleY, frame: frame), .paper)
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: 399, y: titleY, frame: frame), .paper)

        for y in Int(QuotaFocusLayout.tickerTopRuleRect.minY)..<Int(QuotaFocusLayout.tickerTopRuleRect.maxY) {
            for x in 14..<386 {
                XCTAssertEqual(
                    DisplayFrameFixtures.ink(atX: x, y: y, frame: frame),
                    .black,
                    "ticker top rule y=\(y) x=\(x)"
                )
            }
        }
        for y in Int(QuotaFocusLayout.tickerBottomRuleRect.minY)..<Int(QuotaFocusLayout.tickerBottomRuleRect.maxY) {
            for x in 14..<386 {
                XCTAssertEqual(
                    DisplayFrameFixtures.ink(atX: x, y: y, frame: frame),
                    .black,
                    "ticker bottom rule y=\(y) x=\(x)"
                )
            }
        }
    }

    private func assertHeroProgress(_ frame: DisplayFrame, percent: Int, fill: InkColor) {
        let track = QuotaFocusLayout.heroProgressTrackRect
        XCTAssertEqual(
            DisplayFrameFixtures.ink(atX: Int(track.minX), y: Int(track.minY), frame: frame),
            .black
        )
        XCTAssertEqual(
            DisplayFrameFixtures.ink(atX: Int(track.maxX) - 1, y: Int(track.minY), frame: frame),
            .black
        )
        let innerWidth = Int(track.width - 2) * percent / 100
        let fillX = Int(track.minX) + 1
        let fillY = Int(track.minY) + 1
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: fillX, y: fillY, frame: frame), fill)
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: fillX + innerWidth - 1, y: fillY, frame: frame), fill)
        XCTAssertEqual(DisplayFrameFixtures.ink(atX: fillX + innerWidth, y: fillY, frame: frame), .paper)
    }
}

enum DisplayFramePlaneGoldens {
    // SHA-256 of the 15,000-byte planes from DisplayFrameComposer for the
    // frozen DisplayFrameFixtures at composedAt=1704067200, TZ=+8.
    // Independent geometry contracts in this file audit rules, progress, badge,
    // red threshold, and polarity; these digests lock the remaining bytes.
    static let validBlackSHA256 = "54310ae8e971dd5c9a358af1b0f8013e1ab0e63c4a0c31aad72130ba20c36541"
    static let validRedSHA256 = "81a62c47f4f7ca04b2b31b5563adfab0a55155c1f487dd72b014a9f2ab3390d4"
    static let staleBlackSHA256 = "c497f235fc457bd6517f81e9031004a5dacb25b43c2097a82d65231df7ef697f"
    static let staleRedSHA256 = "81a62c47f4f7ca04b2b31b5563adfab0a55155c1f487dd72b014a9f2ab3390d4"
    static let unavailableBlackSHA256 = "74f8daf673ff1f02a5c6dd0730b1490b38fb7f68f287d666ec5a5d7f934655b1"
    static let unavailableRedSHA256 = "bfc5b164e72195f43728bf37b07bce2be21f37d3169c62437c342ce397a9826f"
    static let balancedValidBlackSHA256 = "f005c64ccbc0bca8bea50251108e4ab79bc4f770e76182279caf694fb29e8d10"
    static let balancedValidRedSHA256 = "51314cb737a6bd47b1401e65f4ff30a36bb494dd495cd41381b30a32c0c224c4"
    static let activityValidBlackSHA256 = "17585188cacc51e694e025e6c0a61468fc646d861d656db5aa1b14c89e6baa0a"
    static let activityValidRedSHA256 = "a753e7909d602fe4665c2a79f9889b781d2a301d048dd22d400e9d7dd75301d6"
}
