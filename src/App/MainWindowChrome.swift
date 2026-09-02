import AppKit

@MainActor
enum MainWindowChrome {
    static let toolbarIdentifier = NSToolbar.Identifier("usageink.main")
    static let searchItemIdentifier = NSToolbarItem.Identifier("main.search")
    static let refreshItemIdentifier = NSToolbarItem.Identifier("main.refresh")
    static let readingColumnMaxWidth: CGFloat = 720
    static let readingColumnMinInset: CGFloat = 28
    static let sidebarMinimumThickness: CGFloat = 180
    static let sidebarMaximumThickness: CGFloat = 280

    static func searchCorpus(for section: MainWindowSection) -> String {
        switch section {
        case .overview:
            return "概览 overview Codex Account 本机活动 Bound Display"
        case .display:
            return "显示器 display Find and Bind Unbind Wakeup Panel Trust"
        case .contentStyle:
            return "内容与样式 content contentStyle Display Style Title modules Save Discard"
        case .sources:
            return "数据来源 sources Codex Account 本机活动 Rebuild Refresh"
        case .settings:
            return "设置 settings Auto Custom executable Reset Rebuild Save"
        case .diagnostics:
            return "显示器诊断 diagnostics firmware 固件 FDS wakeup unavailable ready"
        case .about:
            return "关于 about Privacy Distribution Limitations Release Ready"
        }
    }

    static func section(_ section: MainWindowSection, matches query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return true
        }
        let haystack = "\(section.title) \(section.rawValue) \(searchCorpus(for: section))".lowercased()
        return haystack.contains(trimmed.lowercased())
    }

    static func makeEmptyState() -> NSTextField {
        let field = NSTextField(labelWithString: "无匹配页面")
        field.identifier = NSUserInterfaceItemIdentifier("main.search.empty")
        field.setAccessibilityIdentifier("main.search.empty")
        field.setAccessibilityLabel("无匹配页面")
        field.textColor = .secondaryLabelColor
        field.font = .systemFont(ofSize: 13)
        field.isHidden = true
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }

    static func makeSidebarSurface() -> NSView {
        let surface: NSView
        if #available(macOS 26.0, *) {
            surface = NSView()
        } else {
            let effect = NSVisualEffectView()
            effect.material = .sidebar
            effect.blendingMode = .behindWindow
            effect.state = .active
            surface = effect
        }
        surface.translatesAutoresizingMaskIntoConstraints = false
        surface.identifier = NSUserInterfaceItemIdentifier("main.sidebar.surface")
        return surface
    }

    static func pinReadingColumn(_ column: NSView, in host: NSView) {
        column.translatesAutoresizingMaskIntoConstraints = false
        column.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let preferredWidth = column.widthAnchor.constraint(equalToConstant: readingColumnMaxWidth)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(
                greaterThanOrEqualTo: host.leadingAnchor,
                constant: readingColumnMinInset
            ),
            column.trailingAnchor.constraint(
                lessThanOrEqualTo: host.trailingAnchor,
                constant: -readingColumnMinInset
            ),
            column.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: readingColumnMaxWidth),
            preferredWidth,
            column.topAnchor.constraint(equalTo: host.topAnchor),
            column.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}
