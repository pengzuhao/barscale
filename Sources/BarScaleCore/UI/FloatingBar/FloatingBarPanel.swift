import AppKit
import SwiftUI

/// 第二行悬浮栏面板的状态模型
@MainActor
public final class FloatingBarViewModel: ObservableObject {
    @Published public var items: [MenuBarItemInfo] = []
    @Published public var images: [CGWindowID: NSImage] = [:]
    @Published public var sectionTitle: String = "折叠区"
    @Published public var hasScreenRecordingPermission: Bool = false

    public var onItemClicked: ((MenuBarItemInfo, NSEvent.ModifierFlags, Bool) -> Void)?
    public var onOpenPermissions: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
}

/// 菜单栏正下方的原生毛玻璃第二行悬浮栏（支持多行自动折行、左右键及 Option 点击代理）
@MainActor
public final class FloatingBarPanelController: NSObject {
    private let panel: NSPanel
    private let viewModel: FloatingBarViewModel
    private let hostingView: NSHostingView<FloatingBarContentView>
    private var refreshTask: Task<Void, Never>?

    public var isVisible: Bool { panel.isVisible }
    public var panelFrame: CGRect { panel.frame }

    public var onItemClicked: ((MenuBarItemInfo, NSEvent.ModifierFlags, Bool) -> Void)? {
        didSet { viewModel.onItemClicked = onItemClicked }
    }

    public var onOpenPermissions: (() -> Void)? {
        didSet { viewModel.onOpenPermissions = onOpenPermissions }
    }

    public var onOpenSettings: (() -> Void)? {
        didSet { viewModel.onOpenSettings = onOpenSettings }
    }

    public override init() {
        self.viewModel = FloatingBarViewModel()
        self.hostingView = NSHostingView(rootView: FloatingBarContentView(viewModel: viewModel))

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 48),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.contentView = hostingView
        self.panel = panel

        super.init()
    }

    public func show(
        items: [MenuBarItemInfo],
        images: [CGWindowID: NSImage],
        section: MenuBarSection,
        hasScreenRecording: Bool,
        anchorToggleFrameAppKit: CGRect,
        screen: NSScreen
    ) {
        viewModel.items = items
        viewModel.images = images
        viewModel.sectionTitle = section.displayName
        viewModel.hasScreenRecordingPermission = hasScreenRecording

        let maxRowWidth = max(240, screen.visibleFrame.width * 0.82)
        let layout = MenuBarGeometry.floatingPanelLayout(
            itemCount: max(items.count, 1),
            maxRowWidth: maxRowWidth
        )
        let extraBannerHeight: CGFloat = hasScreenRecording ? 0 : 28
        let panelSize = CGSize(
            width: max(layout.size.width, hasScreenRecording ? 180 : 300),
            height: layout.size.height + extraBannerHeight
        )

        let origin = MenuBarGeometry.floatingPanelOrigin(
            panelSize: panelSize,
            toggleFrameAppKit: anchorToggleFrameAppKit,
            screenVisibleFrame: screen.visibleFrame
        )

        panel.setFrame(NSRect(origin: origin, size: panelSize), display: true)
        panel.orderFrontRegardless()
    }

    public func updateImages(_ images: [CGWindowID: NSImage]) {
        viewModel.images = images
    }

    public func hide() {
        refreshTask?.cancel()
        refreshTask = nil
        panel.orderOut(nil)
    }

    public func startPeriodicRefresh(action: @escaping @MainActor () async -> Void) {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.2))
                guard let self, self.isVisible, !Task.isCancelled else { break }
                await action()
            }
        }
    }
}

private struct FloatingBarContentView: View {
    @ObservedObject var viewModel: FloatingBarViewModel

    private let columns = [
        GridItem(.adaptive(minimum: 34, maximum: 44), spacing: 6)
    ]

    var body: some View {
        VStack(spacing: 4) {
            if !viewModel.hasScreenRecordingPermission {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text("未授屏幕录制权限，当前显示应用占位图标")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("去授权") {
                        viewModel.onOpenPermissions?()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 10, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }

            if viewModel.items.isEmpty {
                HStack(spacing: 6) {
                    Text("\(viewModel.sectionTitle)暂无图标")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Button("整理布局") {
                        viewModel.onOpenSettings?()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            } else {
                LazyVGrid(columns: columns, alignment: .center, spacing: 6) {
                    ForEach(viewModel.items) { item in
                        FloatingIconTile(
                            item: item,
                            image: viewModel.images[item.windowID],
                            onClick: { modifiers, isRightClick in
                                viewModel.onItemClicked?(item, modifiers, isRightClick)
                            }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .background(NativeVisualEffectView(material: .popover, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }
}

private struct FloatingIconTile: View {
    let item: MenuBarItemInfo
    let image: NSImage?
    let onClick: (NSEvent.ModifierFlags, Bool) -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.12) : Color.clear)

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 28, maxHeight: 22)
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 34, height: 30)
        .overlay(
            MouseClickCatcher { modifiers, isRightClick in
                onClick(modifiers, isRightClick)
            }
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .help(item.displayTitle)
    }
}

/// 精确捕获左键/右键与修饰键的透明 AppKit 覆盖层
private struct MouseClickCatcher: NSViewRepresentable {
    let onClick: (NSEvent.ModifierFlags, Bool) -> Void

    func makeNSView(context: Context) -> ClickCatcherNSView {
        let view = ClickCatcherNSView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: ClickCatcherNSView, context: Context) {
        nsView.onClick = onClick
    }
}

private final class ClickCatcherNSView: NSView {
    var onClick: ((NSEvent.ModifierFlags, Bool) -> Void)?

    override func mouseUp(with event: NSEvent) {
        onClick?(event.modifierFlags, false)
    }

    override func rightMouseUp(with event: NSEvent) {
        onClick?(event.modifierFlags, true)
    }
}
