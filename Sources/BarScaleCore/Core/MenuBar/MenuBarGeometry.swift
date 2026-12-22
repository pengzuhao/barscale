import AppKit
import CoreGraphics
import Foundation

/// 当前屏幕的菜单栏几何指标（统一使用 CG 全局坐标 X 轴，单位 pt）
public struct MenuBarScreenMetrics: Equatable, Sendable {
    public let screenFrame: CGRect
    public let visibleFrame: CGRect
    public let menuBarHeight: CGFloat
    /// 刘海右边界 X（无刘海屏为 nil）
    public let notchRightX: CGFloat?
    /// 当前前台 App 菜单栏最右边界 X（若可通过辅助功能获取）
    public let frontmostAppMenuMaxX: CGFloat?
    /// BarScale 主按钮左边缘 X
    public let toggleMinX: CGFloat

    public init(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        menuBarHeight: CGFloat,
        notchRightX: CGFloat?,
        frontmostAppMenuMaxX: CGFloat?,
        toggleMinX: CGFloat
    ) {
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.menuBarHeight = menuBarHeight
        self.notchRightX = notchRightX
        self.frontmostAppMenuMaxX = frontmostAppMenuMaxX
        self.toggleMinX = toggleMinX
    }

    @MainActor
    public static func current(
        for screen: NSScreen,
        toggleMinX: CGFloat,
        frontmostAppMenuMaxX: CGFloat?
    ) -> MenuBarScreenMetrics {
        let menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        // macOS 12+ 原生公开 API：刘海右侧可用矩形
        let notchRightX = screen.auxiliaryTopRightArea?.minX
        return MenuBarScreenMetrics(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            menuBarHeight: menuBarHeight,
            notchRightX: notchRightX,
            frontmostAppMenuMaxX: frontmostAppMenuMaxX,
            toggleMinX: toggleMinX
        )
    }
}

public enum MenuBarGeometry {
    /// 计算主菜单栏中位于 BarScale 左侧的可用宽度（自动避开刘海和前台应用菜单）
    public static func availableInlineWidth(
        metrics: MenuBarScreenMetrics,
        safetyPadding: CGFloat = 12
    ) -> CGFloat {
        let fallbackLeftBoundary = metrics.screenFrame.minX + metrics.screenFrame.width * 0.42
        let leftCandidates: [CGFloat] = [
            metrics.notchRightX,
            metrics.frontmostAppMenuMaxX
        ].compactMap { $0 }

        let effectiveLeft = leftCandidates.max() ?? fallbackLeftBoundary
        return max(0, metrics.toggleMinX - effectiveLeft - safetyPadding)
    }

    /// 决定本次展开应该使用第二行悬浮栏还是主菜单栏原地展开
    public static func shouldUseFloatingBar(
        mode: ExpansionMode,
        metrics: MenuBarScreenMetrics,
        hiddenItemsTotalWidth: CGFloat,
        hasScreenRecordingPermission: Bool,
        hasOffscreenOrClippedHiddenItems: Bool = false
    ) -> Bool {
        switch mode {
        case .alwaysInline:
            return false
        case .alwaysFloating:
            return true
        case .auto:
            guard hasScreenRecordingPermission else {
                return false
            }
            if hasOffscreenOrClippedHiddenItems {
                return true
            }
            let available = availableInlineWidth(metrics: metrics)
            return hiddenItemsTotalWidth > available
        }
    }

    /// 按 3 个 BarScale 控制项的水平位置，判定单个菜单栏图标归属分区
    /// 真实折叠边界：hiddenControlItem 展开到 10000pt 时，其左侧全部隐藏、其右侧全部保持可见
    public static func classifySection(
        itemFrame: CGRect,
        controls: ControlItemBounds
    ) -> MenuBarSection {
        let midX = itemFrame.midX

        let visibleBoundaryX: CGFloat
        if let hiddenFrame = controls.hiddenControlFrame {
            visibleBoundaryX = min(controls.toggleFrame.minX, hiddenFrame.maxX)
        } else {
            visibleBoundaryX = controls.toggleFrame.minX
        }

        if midX >= visibleBoundaryX - 1 {
            return .visible
        }
        if let alwaysFrame = controls.alwaysHiddenControlFrame,
           midX < alwaysFrame.minX + 1 {
            return .alwaysHidden
        }
        return .hidden
    }

    /// 计算将图标拖入目标分区时的精确落点 X（基于三个控制项的实时真实坐标，绝不硬编码偏移）
    /// 前提：拖拽前两个分隔符均已切为宽跑道（如 28pt），保证 `alwaysFrame.midX` 与 `hiddenFrame.midX` 之间有充足安全间隙
    public static func dragTargetX(
        for targetSection: MenuBarSection,
        sourceSection: MenuBarSection,
        controls: ControlItemBounds,
        safeMinX: CGFloat,
        safeMaxX: CGFloat,
        nudgeOffset: CGFloat = 0
    ) -> CGFloat {
        let rawX: CGFloat
        switch targetSection {
        case .visible:
            // 明确落到 toggle 按钮右侧，保证在常驻区
            rawX = controls.toggleFrame.maxX + 14 + nudgeOffset

        case .hidden:
            // 必须严格落在 alwaysHiddenControlItem.midX 右侧 且 hiddenControlItem.midX 左侧
            let rightBound = controls.hiddenControlFrame?.minX ?? controls.toggleFrame.minX
            if let alwaysFrame = controls.alwaysHiddenControlFrame {
                let leftBound = alwaysFrame.maxX
                if rightBound > leftBound + 6 {
                    // 折叠区已有图标或有宽空隙：落在间隙中点（或按来源方向微调偏向内侧）
                    let mid = (leftBound + rightBound) / 2
                    rawX = mid + nudgeOffset
                } else {
                    // 折叠区为空，两个宽分隔符紧邻：正中缝隙处距离左右两个 midX 均 >= 14pt
                    let seam = (leftBound + rightBound) / 2
                    let directionalBias: CGFloat = (sourceSection == .alwaysHidden) ? 3 : -3
                    rawX = seam + directionalBias + nudgeOffset
                }
            } else {
                rawX = rightBound - 14 + nudgeOffset
            }

        case .alwaysHidden:
            if let alwaysFrame = controls.alwaysHiddenControlFrame {
                rawX = alwaysFrame.minX - 16 - nudgeOffset
            } else {
                rawX = controls.toggleFrame.minX - 60 - nudgeOffset
            }
        }

        return min(max(rawX, safeMinX), safeMaxX)
    }

    /// 计算第二行悬浮栏在 AppKit 屏幕坐标系（左下角原点）中的锚定位置
    public static func floatingPanelOrigin(
        panelSize: CGSize,
        toggleFrameAppKit: CGRect,
        screenVisibleFrame: CGRect,
        gapBelowMenuBar: CGFloat = 6,
        horizontalMargin: CGFloat = 10
    ) -> CGPoint {
        let y = screenVisibleFrame.maxY - panelSize.height - gapBelowMenuBar

        let idealX = toggleFrameAppKit.midX - panelSize.width / 2
        let minX = screenVisibleFrame.minX + horizontalMargin
        let maxX = max(minX, screenVisibleFrame.maxX - panelSize.width - horizontalMargin)
        let clampedX = min(max(idealX, minX), maxX)

        return CGPoint(x: round(clampedX), y: round(y))
    }

    /// 计算悬浮栏所需行列布局尺寸（超宽自动折行）
    public static func floatingPanelLayout(
        itemCount: Int,
        maxRowWidth: CGFloat,
        cellWidth: CGFloat = 34,
        cellHeight: CGFloat = 30,
        spacing: CGFloat = 6,
        horizontalPadding: CGFloat = 12,
        verticalPadding: CGFloat = 8
    ) -> (columns: Int, rows: Int, size: CGSize) {
        guard itemCount > 0 else {
            return (1, 1, CGSize(width: 180, height: 46))
        }

        let usableWidth = max(cellWidth, maxRowWidth - horizontalPadding * 2)
        let maxCols = max(1, Int(floor((usableWidth + spacing) / (cellWidth + spacing))))
        let columns = min(itemCount, maxCols)
        let rows = Int(ceil(Double(itemCount) / Double(columns)))

        let contentWidth = CGFloat(columns) * cellWidth + CGFloat(max(0, columns - 1)) * spacing
        let contentHeight = CGFloat(rows) * cellHeight + CGFloat(max(0, rows - 1)) * spacing

        let totalSize = CGSize(
            width: ceil(contentWidth + horizontalPadding * 2),
            height: ceil(contentHeight + verticalPadding * 2)
        )
        return (columns, rows, totalSize)
    }
}
