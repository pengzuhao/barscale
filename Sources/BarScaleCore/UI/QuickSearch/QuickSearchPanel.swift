import AppKit
import SwiftUI

/// 纯函数模糊搜索与排序引擎，方便单元测试
public enum MenuBarItemSearch {
    public static func filter(
        items: [MenuBarItemInfo],
        query: String
    ) -> [MenuBarItemInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            return items
        }

        let scored: [(item: MenuBarItemInfo, score: Int)] = items.compactMap { item in
            let owner = item.ownerName.lowercased()
            let title = item.title.lowercased()
            let bundle = (item.bundleIdentifier ?? "").lowercased()
            let sectionLabel = item.section.displayName.lowercased()

            if owner == trimmed || title == trimmed {
                return (item, 100)
            }
            if owner.hasPrefix(trimmed) || title.hasPrefix(trimmed) {
                return (item, 80)
            }
            if owner.contains(trimmed) || title.contains(trimmed) {
                return (item, 60)
            }
            if bundle.contains(trimmed) || sectionLabel.contains(trimmed) {
                return (item, 40)
            }
            if isSubsequence(trimmed, in: owner) || isSubsequence(trimmed, in: title) {
                return (item, 20)
            }
            return nil
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.displayTitle.localizedCaseInsensitiveCompare(rhs.item.displayTitle) == .orderedAscending
            }
            .map(\.item)
    }

    private static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        var needleIdx = needle.startIndex
        for ch in haystack {
            if needleIdx < needle.endIndex && ch == needle[needleIdx] {
                needleIdx = needle.index(after: needleIdx)
            }
        }
        return needleIdx == needle.endIndex
    }
}

@MainActor
public final class QuickSearchViewModel: ObservableObject {
    @Published public var query: String = "" {
        didSet {
            selectedIndex = 0
        }
    }
    @Published public var allItems: [MenuBarItemInfo] = []
    @Published public var images: [CGWindowID: NSImage] = [:]
    @Published public var selectedIndex: Int = 0

    public var filteredItems: [MenuBarItemInfo] {
        MenuBarItemSearch.filter(items: allItems, query: query)
    }

    public var onSelectItem: ((MenuBarItemInfo) -> Void)?
    public var onDismiss: (() -> Void)?

    public func moveSelection(delta: Int) {
        let count = filteredItems.count
        guard count > 0 else {
            selectedIndex = 0
            return
        }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    public func confirmSelection() {
        let items = filteredItems
        guard selectedIndex >= 0, selectedIndex < items.count else { return }
        onSelectItem?(items[selectedIndex])
    }
}

/// Spotlight 风格菜单栏图标快速搜索面板
@MainActor
public final class QuickSearchPanelController: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    private let viewModel: QuickSearchViewModel
    private var keyMonitor: Any?

    public var isVisible: Bool { panel.isVisible }

    public var onSelectItem: ((MenuBarItemInfo) -> Void)? {
        didSet { viewModel.onSelectItem = onSelectItem }
    }

    public override init() {
        self.viewModel = QuickSearchViewModel()

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        let hosting = NSHostingView(rootView: QuickSearchContentView(viewModel: viewModel))
        panel.contentView = hosting
        self.panel = panel

        super.init()
        panel.delegate = self
        viewModel.onDismiss = { [weak self] in
            self?.hide()
        }
    }

    public func show(items: [MenuBarItemInfo], images: [CGWindowID: NSImage], on screen: NSScreen) {
        viewModel.allItems = items
        viewModel.images = images
        viewModel.query = ""
        viewModel.selectedIndex = 0

        let frame = screen.visibleFrame
        let size = NSSize(width: 460, height: 360)
        let origin = NSPoint(
            x: round(frame.midX - size.width / 2),
            y: round(frame.maxY - size.height - 96)
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    public func updateImages(_ images: [CGWindowID: NSImage]) {
        viewModel.images = images
    }

    public func hide() {
        removeKeyMonitor()
        panel.orderOut(nil)
    }

    public func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            switch event.keyCode {
            case 125: // Down Arrow
                self.viewModel.moveSelection(delta: 1)
                return nil
            case 126: // Up Arrow
                self.viewModel.moveSelection(delta: -1)
                return nil
            case 36: // Return
                self.viewModel.confirmSelection()
                return nil
            case 53: // Escape
                self.hide()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

private struct QuickSearchContentView: View {
    @ObservedObject var viewModel: QuickSearchViewModel
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("搜索菜单栏图标名称或应用…", text: $viewModel.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isSearchFocused)

                if !viewModel.query.isEmpty {
                    Button {
                        viewModel.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            let filtered = viewModel.filteredItems
            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("没有匹配的菜单栏图标")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text("提示：请确认已授予「辅助功能」权限以扫描全部菜单栏项")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                                QuickSearchRow(
                                    item: item,
                                    image: viewModel.images[item.windowID],
                                    isSelected: index == viewModel.selectedIndex
                                )
                                .id(index)
                                .onTapGesture {
                                    viewModel.selectedIndex = index
                                    viewModel.onSelectItem?(item)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: viewModel.selectedIndex) { _, newValue in
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            Divider()

            HStack {
                Text("↑↓ 选择   ↩ 触发点击   Esc 关闭")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(viewModel.filteredItems.count) 项")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(NativeVisualEffectView(material: .hudWindow, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .onAppear {
            isSearchFocused = true
        }
    }
}

private struct QuickSearchRow: View {
    let item: MenuBarItemInfo
    let image: NSImage?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(0.06))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 20, maxHeight: 18)
                } else {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 28, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let bundle = item.bundleIdentifier {
                    Text(bundle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(item.section.shortLabel)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(Color.primary.opacity(0.08))
                )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}
