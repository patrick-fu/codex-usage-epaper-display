import AppKit

@MainActor
enum EPDPreviewRenderer {
    static func image(for input: DisplayFrameInput) -> NSImage? {
        guard let frame = try? DisplayFrameComposer.compose(input) else {
            return nil
        }
        return image(for: frame)
    }

    static func image(for frame: DisplayFrame) -> NSImage? {
        guard frame.blackPlane.count == PlaneEncoder.planeByteCount,
              frame.redPlane.count == PlaneEncoder.planeByteCount else {
            return nil
        }
        let black = [UInt8](frame.blackPlane)
        let red = [UInt8](frame.redPlane)
        var rgba = [UInt8](repeating: 255, count: PlaneEncoder.width * PlaneEncoder.height * 4)
        for y in 0..<PlaneEncoder.height {
            for x in 0..<PlaneEncoder.width {
                let byteIndex = y * PlaneEncoder.bytesPerRow + x / 8
                let mask: UInt8 = 1 << (7 - (x % 8))
                let offset = (y * PlaneEncoder.width + x) * 4
                let color: (UInt8, UInt8, UInt8)
                if red[byteIndex] & mask == 0 {
                    color = (196, 33, 38)
                } else if black[byteIndex] & mask == 0 {
                    color = (25, 24, 22)
                } else {
                    color = (247, 244, 235)
                }
                rgba[offset] = color.0
                rgba[offset + 1] = color.1
                rgba[offset + 2] = color.2
                rgba[offset + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cgImage = CGImage(
                width: PlaneEncoder.width,
                height: PlaneEncoder.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: PlaneEncoder.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: PlaneEncoder.width, height: PlaneEncoder.height))
    }

    static func accessibilityLabel(for input: DisplayFrameInput) -> String {
        let title = DisplayChromeBuilder.displayedTitle(
            modules: input.preferences.modules,
            title: input.preferences.title
        )
        let plan: String?
        let fields: [DisplayField]
        let footerUpdated: String?
        let footerStatus: String?
        let unavailableMark: String?
        switch input.preferences.displayStyle {
        case .quotaFocus:
            let model = QuotaFocusModelBuilder.build(input)
            plan = model.plan
            fields = [model.hero].compactMap { $0 } + model.ticker
            footerUpdated = model.footerUpdated
            footerStatus = model.footerStatus
            unavailableMark = model.unavailableMark
        case .balanced:
            let model = BalancedModelBuilder.build(input)
            plan = model.plan
            fields = model.entries
            footerUpdated = model.footerUpdated
            footerStatus = model.footerStatus
            unavailableMark = model.unavailableMark
        case .activityFocus:
            let model = ActivityFocusModelBuilder.build(input)
            plan = model.plan
            fields = [model.primary].compactMap { $0 } + model.secondary + model.quotas
            footerUpdated = model.footerUpdated
            footerStatus = model.footerStatus
            unavailableMark = model.unavailableMark
        }

        var parts = [title]
        if let plan {
            parts.append(plan)
        }
        parts.append(contentsOf: fields.map(fieldAccessibilityText))
        if fields.isEmpty, let unavailableMark {
            parts.append(unavailableMark)
        }
        if let footerUpdated {
            parts.append(footerUpdated)
        }
        if let footerStatus {
            parts.append(footerStatus)
        }
        return parts.joined(separator: "，")
    }

    private static func fieldAccessibilityText(_ field: DisplayField) -> String {
        var parts = [field.label, field.displayedValue]
        if let secondaryText = field.secondaryText {
            parts.append(secondaryText)
        }
        if let badge = field.badge {
            parts.append(badge)
        }
        return parts.joined(separator: " ")
    }
}
