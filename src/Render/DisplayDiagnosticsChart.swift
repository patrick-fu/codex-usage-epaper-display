import Foundation

/// Frozen, account-independent pixels used for physical display inspection.
///
/// The chart is deliberately rasterized with integer geometry and an embedded
/// bitmap alphabet. It therefore has no font, locale, clock, account, or local
/// activity inputs that could change its bytes or disclose user data.
enum DisplayDiagnosticsChart {
    static let version = 1

    static func generate() -> DisplayPlanes {
        PlaneEncoder.encode(pixelAt: ink)
    }

    static func ink(atX x: Int, y: Int) -> InkColor {
        precondition((0..<PlaneEncoder.width).contains(x))
        precondition((0..<PlaneEncoder.height).contains(y))

        var color = baseInk(atX: x, y: y)
        for label in labels where label.contains(x: x, y: y) {
            color = label.ink
        }
        return color
    }

    private static func baseInk(atX x: Int, y: Int) -> InkColor {
        if x < 2 || x >= PlaneEncoder.width - 2 || y < 2 || y >= PlaneEncoder.height - 2 {
            if y < 2 {
                return x < PlaneEncoder.width / 2 ? .black : .red
            }
            if y >= PlaneEncoder.height - 2 {
                return x < PlaneEncoder.width / 2 ? .red : .black
            }
            if x < 2 {
                return y < PlaneEncoder.height / 2 ? .black : .red
            }
            return y < PlaneEncoder.height / 2 ? .red : .black
        }

        // Enlarged 10100101 cells make MSB-left orientation visible at arm's
        // length. The exact one-byte black/red forms below lock bit order too.
        if (54..<88).contains(y), (16..<384).contains(x) {
            let cell = (x - 16) / 46
            let withinCell = (x - 16) % 46
            if cell < 8, withinCell < 44 {
                return bitIsOne(cell) ? .paper : .black
            }
        }
        if (96..<104).contains(y), (48..<56).contains(x) {
            return bitIsOne(x - 48) ? .paper : .black
        }
        if (96..<104).contains(y), (64..<72).contains(x) {
            return bitIsOne(x - 64) ? .paper : .red
        }

        // Three isolated swatches exercise FF/FF, 00/FF, and FF/00 plane
        // regions without relying on any rendered account values.
        if (112..<168).contains(y) {
            if (16..<128).contains(x) { return .paper }
            if (144..<256).contains(x) { return .black }
            if (272..<384).contains(x) { return .red }
        }

        // Each panel has a zero-valued ink mark on a one-valued background and
        // a one-valued knockout on a zero-valued background. This exposes both
        // protocol polarities for visual inspection.
        if (202..<250).contains(y) {
            if (16..<104).contains(x) { return blackPolarityMark(x: x, y: y) }
            if (104..<192).contains(x) { return paperPolarityMark(x: x, y: y) }
            if (208..<296).contains(x) { return redPolarityMark(x: x, y: y) }
            if (296..<384).contains(x) { return paperPolarityMark(x: x, y: y) }
        }

        return .paper
    }

    private static func bitIsOne(_ bitFromLeft: Int) -> Bool {
        (0b1010_0101 & (1 << (7 - bitFromLeft))) != 0
    }

    private static func blackPolarityMark(x: Int, y: Int) -> InkColor {
        let isMark = (28..<92).contains(x) && (214..<238).contains(y)
        return isMark ? .black : .paper
    }

    private static func redPolarityMark(x: Int, y: Int) -> InkColor {
        let isMark = (220..<284).contains(x) && (214..<238).contains(y)
        return isMark ? .red : .paper
    }

    private static func paperPolarityMark(x: Int, y: Int) -> InkColor {
        let localX = x < 208 ? x - 104 : x - 296
        let isMark = (12..<76).contains(localX) && (214..<238).contains(y)
        return isMark ? .paper : (x < 208 ? .black : .red)
    }

    private static let labels: [BitmapLabel] = [
        BitmapLabel(text: "DISPLAY DIAGNOSTIC V1", x: 16, y: 12, scale: 2, ink: .black),
        BitmapLabel(text: "MSB LEFT 10100101", x: 16, y: 34, scale: 2, ink: .black),
        BitmapLabel(text: "RAW", x: 16, y: 95, scale: 1, ink: .black),
        BitmapLabel(text: "PAPER", x: 53, y: 137, scale: 1, ink: .black),
        BitmapLabel(text: "BLACK", x: 181, y: 137, scale: 1, ink: .paper),
        BitmapLabel(text: "RED", x: 319, y: 137, scale: 1, ink: .paper),
        BitmapLabel(text: "BLACK 0 1", x: 16, y: 184, scale: 1, ink: .black),
        BitmapLabel(text: "RED 0 1", x: 208, y: 184, scale: 1, ink: .black),
        BitmapLabel(text: "SYNTHETIC V1 NO ACCOUNT DATA", x: 16, y: 270, scale: 1, ink: .black),
    ]
}

private struct BitmapLabel: Sendable {
    let text: String
    let x: Int
    let y: Int
    let scale: Int
    let ink: InkColor

    func contains(x pixelX: Int, y pixelY: Int) -> Bool {
        guard pixelX >= x, pixelY >= y else { return false }
        let localX = (pixelX - x) / scale
        let localY = (pixelY - y) / scale
        guard localY < 7 else { return false }
        let glyphIndex = localX / 6
        guard glyphIndex < text.utf8.count, localX % 6 < 5 else { return false }
        let byte = text.utf8[text.utf8.index(text.utf8.startIndex, offsetBy: glyphIndex)]
        return (BitmapAlphabet.rows(for: byte)[localY] & (1 << (4 - localX % 6))) != 0
    }
}

private enum BitmapAlphabet {
    /// Five-column, seven-row uppercase glyphs. Each row uses its low five bits.
    static func rows(for ascii: UInt8) -> [UInt8] {
        switch ascii {
        case 32: return [0, 0, 0, 0, 0, 0, 0]
        case 48: return [14, 17, 19, 21, 25, 17, 14]
        case 49: return [4, 12, 4, 4, 4, 4, 14]
        case 65: return [14, 17, 17, 31, 17, 17, 17]
        case 66: return [30, 17, 17, 30, 17, 17, 30]
        case 67: return [14, 17, 16, 16, 16, 17, 14]
        case 68: return [30, 17, 17, 17, 17, 17, 30]
        case 69: return [31, 16, 16, 30, 16, 16, 31]
        case 70: return [31, 16, 16, 30, 16, 16, 16]
        case 71: return [14, 17, 16, 23, 17, 17, 15]
        case 72: return [17, 17, 17, 31, 17, 17, 17]
        case 73: return [14, 4, 4, 4, 4, 4, 14]
        case 74: return [7, 2, 2, 2, 2, 18, 12]
        case 75: return [17, 18, 20, 24, 20, 18, 17]
        case 76: return [16, 16, 16, 16, 16, 16, 31]
        case 77: return [17, 27, 21, 21, 17, 17, 17]
        case 78: return [17, 25, 21, 19, 17, 17, 17]
        case 79: return [14, 17, 17, 17, 17, 17, 14]
        case 80: return [30, 17, 17, 30, 16, 16, 16]
        case 81: return [14, 17, 17, 17, 21, 18, 13]
        case 82: return [30, 17, 17, 30, 20, 18, 17]
        case 83: return [15, 16, 16, 14, 1, 1, 30]
        case 84: return [31, 4, 4, 4, 4, 4, 4]
        case 85: return [17, 17, 17, 17, 17, 17, 14]
        case 86: return [17, 17, 17, 17, 17, 10, 4]
        case 87: return [17, 17, 17, 21, 21, 21, 10]
        case 88: return [17, 17, 10, 4, 10, 17, 17]
        case 89: return [17, 17, 10, 4, 4, 4, 4]
        case 90: return [31, 1, 2, 4, 8, 16, 31]
        default: return [31, 17, 2, 4, 4, 0, 4]
        }
    }
}
