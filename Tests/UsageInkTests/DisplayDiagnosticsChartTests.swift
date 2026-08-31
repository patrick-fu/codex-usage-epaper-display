import CryptoKit
import Foundation
import XCTest
@testable import UsageInk

final class DisplayDiagnosticsChartTests: XCTestCase {
    func testVersionOnePlanesHaveFrozenBytes() {
        let planes = DisplayDiagnosticsChart.generate()
        let repeated = DisplayDiagnosticsChart.generate()

        XCTAssertEqual(DisplayDiagnosticsChart.version, 1)
        XCTAssertEqual(repeated, planes)
        XCTAssertEqual(planes.blackPlane.count, 15_000)
        XCTAssertEqual(planes.redPlane.count, 15_000)
        XCTAssertEqual(hexSHA256(planes.blackPlane), DisplayDiagnosticsChartGolden.blackSHA256)
        XCTAssertEqual(hexSHA256(planes.redPlane), DisplayDiagnosticsChartGolden.redSHA256)
    }

    func testAsymmetricEdgesReachEveryCornerAndBothSideBoundaries() {
        assertInk(.black, x: 0, y: 0)
        assertInk(.red, x: 399, y: 0)
        assertInk(.red, x: 0, y: 299)
        assertInk(.black, x: 399, y: 299)

        assertInk(.black, x: 0, y: 75)
        assertInk(.red, x: 0, y: 225)
        assertInk(.red, x: 399, y: 75)
        assertInk(.black, x: 399, y: 225)
    }

    func testRawA5PatternsProveMSBLeftForBothPlanePolarities() {
        let planes = DisplayDiagnosticsChart.generate()
        for y in 96..<104 {
            XCTAssertEqual(byte(in: planes.blackPlane, x: 48, y: y), 0xA5)
            XCTAssertEqual(byte(in: planes.redPlane, x: 48, y: y), 0xFF)
            XCTAssertEqual(byte(in: planes.blackPlane, x: 64, y: y), 0xFF)
            XCTAssertEqual(byte(in: planes.redPlane, x: 64, y: y), 0xA5)
        }
    }

    func testPaperBlackAndRedSwatchesRemainIndependent() {
        let planes = DisplayDiagnosticsChart.generate()
        assertEncoded(.paper, x: 32, y: 120, black: 1, red: 1, planes: planes)
        assertEncoded(.black, x: 160, y: 120, black: 0, red: 1, planes: planes)
        assertEncoded(.red, x: 288, y: 120, black: 1, red: 0, planes: planes)
    }

    func testPolarityPanelsContainInkOnPaperAndPaperOnInk() {
        assertInk(.black, x: 40, y: 220)
        assertInk(.paper, x: 116, y: 220)
        assertInk(.black, x: 190, y: 220)

        assertInk(.red, x: 232, y: 220)
        assertInk(.paper, x: 308, y: 220)
        assertInk(.red, x: 382, y: 220)
    }

    func testGeneratorHasNoExternalInputOrRenderingAndPersistenceDependencies() throws {
        let sourceURL = RepoRoot.url().appendingPathComponent("src/Render/DisplayDiagnosticsChart.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        for forbidden in [
            "AppKit", "CoreGraphics", "CoreText", "NSFont", "CTFont",
            "FileManager", "Logger", "os_log", "UserDefaults", "Date(",
            "UsageObservation", "LocalActivity", "Codex",
        ] {
            XCTAssertFalse(source.contains(forbidden), "forbidden dependency: \(forbidden)")
        }
    }

    private func assertEncoded(
        _ expected: InkColor,
        x: Int,
        y: Int,
        black: UInt8,
        red: UInt8,
        planes: DisplayPlanes,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(DisplayDiagnosticsChart.ink(atX: x, y: y), expected, file: file, line: line)
        XCTAssertEqual(bit(in: planes.blackPlane, x: x, y: y), black, file: file, line: line)
        XCTAssertEqual(bit(in: planes.redPlane, x: x, y: y), red, file: file, line: line)
    }

    private func assertInk(
        _ expected: InkColor,
        x: Int,
        y: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(DisplayDiagnosticsChart.ink(atX: x, y: y), expected, file: file, line: line)
    }

    private func byte(in plane: Data, x: Int, y: Int) -> UInt8 {
        plane[y * PlaneEncoder.bytesPerRow + x / 8]
    }

    private func bit(in plane: Data, x: Int, y: Int) -> UInt8 {
        (byte(in: plane, x: x, y: y) >> (7 - x % 8)) & 1
    }

    private func hexSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private enum DisplayDiagnosticsChartGolden {
    static let blackSHA256 = "4e4c431df3906e4a2b25fd7a218da28197291b30f2f26e330902156f8716abdf"
    static let redSHA256 = "55cf62da5b986465e53110bd08cf42a9c1b20f953351df95e9f95f38f85aac46"
}
