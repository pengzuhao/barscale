import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// 基于 macOS 15+ ScreenCaptureKit 的双路菜单栏图标抓图与缓存引擎：
/// - 优先捕获独立 SCWindow（macOS 15–25 及独立状态项窗口）
/// - 兼容回退按显示区域 sourceRect 精确裁切菜单栏（适配 macOS 26/27 MenuBarAgent 合成状态栏）
/// - 屏外全透明帧自动回退最近在屏缓存或应用图标，保证零空白块
@MainActor
public final class IconCaptureEngine {
    private var cache: [String: NSImage] = [:]

    public init() {}

    /// 读取已缓存的图像（0ms 即时渲染用）
    public func cachedImage(for item: MenuBarItemInfo) -> NSImage? {
        cache[item.stableKey]
    }

    /// 获取图标的兜底展示图像（缓存帧 -> App 图标 -> 系统默认图标）
    public func fallbackImage(for item: MenuBarItemInfo) -> NSImage {
        if let cached = cache[item.stableKey] {
            return cached
        }
        if let appIcon = NSRunningApplication(processIdentifier: item.ownerPID)?.icon {
            let copy = appIcon.copy() as? NSImage ?? appIcon
            copy.size = NSSize(width: 18, height: 18)
            return copy
        }
        let symbol = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: item.ownerName)
            ?? NSImage(size: NSSize(width: 18, height: 18))
        symbol.isTemplate = true
        return symbol
    }

    /// 批量捕获一组菜单栏图标的实时图像，自动处理屏外空帧回退
    public func captureImages(
        for items: [MenuBarItemInfo],
        scaleFactor: CGFloat
    ) async -> [CGWindowID: NSImage] {
        var result: [CGWindowID: NSImage] = [:]

        for item in items {
            result[item.windowID] = fallbackImage(for: item)
        }

        guard CGPreflightScreenCaptureAccess(), !items.isEmpty else {
            return result
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: false
            )
            let scWindowsByID = Dictionary(
                uniqueKeysWithValues: content.windows.map { ($0.windowID, $0) }
            )
            // macOS 26/27 MenuBarAgent 独立菜单栏窗口（透明背景，不含桌面壁纸底色）
            let menuBarHostWindows = content.windows.filter { win in
                win.windowLayer == 24 &&
                win.frame.height >= 20 &&
                win.frame.height <= 48 &&
                (win.owningApplication?.applicationName == "MenuBarAgent" || win.title == "Menubar")
            }
            let displays = content.displays
            let effectiveScale = max(1.0, scaleFactor)

            for item in items {
                // 路径 A：命中独立 SCWindow（windowID 非 AX 合成 ID）
                if item.hasRealWindowID, let scWindow = scWindowsByID[item.windowID] {
                    let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                    let config = SCStreamConfiguration()
                    config.width = max(1, Int(ceil(item.frame.width * effectiveScale)))
                    config.height = max(1, Int(ceil(item.frame.height * effectiveScale)))
                    config.scalesToFit = false
                    config.showsCursor = false
                    config.backgroundColor = .clear

                    if let cgImage = try? await SCScreenshotManager.captureImage(
                        contentFilter: filter,
                        configuration: config
                    ), !Self.isCompletelyTransparent(cgImage) {
                        let nsImage = NSImage(
                            cgImage: cgImage,
                            size: NSSize(width: item.frame.width, height: item.frame.height)
                        )
                        cache[item.stableKey] = nsImage
                        result[item.windowID] = nsImage
                        continue
                    }
                }

                // 路径 B1：从 MenuBarAgent 独立窗口按 sourceRect 裁切（无桌面壁纸色块渗透）
                if let hostWindow = menuBarHostWindows.first(where: { $0.frame.intersects(item.frame) }) {
                    let localRect = CGRect(
                        x: item.frame.origin.x - hostWindow.frame.origin.x,
                        y: item.frame.origin.y - hostWindow.frame.origin.y,
                        width: item.frame.width,
                        height: item.frame.height
                    ).intersection(CGRect(origin: .zero, size: hostWindow.frame.size))

                    if localRect.width >= 4, localRect.height >= 10 {
                        let filter = SCContentFilter(desktopIndependentWindow: hostWindow)
                        let config = SCStreamConfiguration()
                        config.sourceRect = localRect
                        config.width = max(1, Int(ceil(localRect.width * effectiveScale)))
                        config.height = max(1, Int(ceil(localRect.height * effectiveScale)))
                        config.scalesToFit = false
                        config.showsCursor = false
                        config.backgroundColor = .clear

                        if let cgImage = try? await SCScreenshotManager.captureImage(
                            contentFilter: filter,
                            configuration: config
                        ), !Self.isCompletelyTransparent(cgImage) {
                            let nsImage = NSImage(
                                cgImage: cgImage,
                                size: NSSize(width: localRect.width, height: localRect.height)
                            )
                            cache[item.stableKey] = nsImage
                            result[item.windowID] = nsImage
                            continue
                        }
                    }
                }

                // 路径 B2：若独立宿主窗口未渲染该图标，则按 display sourceRect 裁切兜底
                if let targetDisplay = displays.first(where: { $0.frame.intersects(item.frame) }) {
                    let localRect = CGRect(
                        x: item.frame.origin.x - targetDisplay.frame.origin.x,
                        y: item.frame.origin.y - targetDisplay.frame.origin.y,
                        width: item.frame.width,
                        height: item.frame.height
                    ).intersection(CGRect(origin: .zero, size: targetDisplay.frame.size))

                    if localRect.width >= 4, localRect.height >= 10 {
                        let filter = SCContentFilter(display: targetDisplay, excludingWindows: [])
                        let config = SCStreamConfiguration()
                        config.sourceRect = localRect
                        config.width = max(1, Int(ceil(localRect.width * effectiveScale)))
                        config.height = max(1, Int(ceil(localRect.height * effectiveScale)))
                        config.scalesToFit = false
                        config.showsCursor = false

                        if let cgImage = try? await SCScreenshotManager.captureImage(
                            contentFilter: filter,
                            configuration: config
                        ), !Self.isCompletelyTransparent(cgImage) {
                            let nsImage = NSImage(
                                cgImage: cgImage,
                                size: NSSize(width: localRect.width, height: localRect.height)
                            )
                            cache[item.stableKey] = nsImage
                            result[item.windowID] = nsImage
                        }
                    }
                }
            }
        } catch {
            // 权限撤销或系统临时不可用时静默保留兜底图像
        }

        return result
    }

    /// 检测截图是否为全透明空帧（部分屏外窗口在暂停绘制时会返回空白透明位图）
    nonisolated public static func isCompletelyTransparent(_ image: CGImage) -> Bool {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return true }

        let sampleW = min(width, 16)
        let sampleH = min(height, 16)
        var bytes = [UInt8](repeating: 0, count: sampleW * sampleH * 4)

        guard let context = CGContext(
            data: &bytes,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        for index in stride(from: 3, to: bytes.count, by: 4) {
            if bytes[index] > 8 {
                return false
            }
        }
        return true
    }
}
