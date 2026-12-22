import AppKit
import CoreGraphics
import Foundation

/// 运行时与构建期通用的原生极简工程风 App 图标绘制器（无外部图片依赖）
public enum AppIconRenderer {
    /// 生成指定像素边长的 BarScale 图标（适配 macOS 圆形/圆角矩形 Dock 视觉规范）
    public static func renderCGImage(pixelSize: Int) -> CGImage? {
        let size = max(16, pixelSize)
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let s = CGFloat(size)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // 1. 圆角矩形底座（符合 macOS 图标内边距比例 ~82%）
        let inset = s * 0.085
        let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let cornerRadius = cardRect.width * 0.225
        let cardPath = CGPath(
            roundedRect: cardRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )

        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        let colors = [
            CGColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1.0),
            CGColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 1.0)
        ] as CFArray
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
                end: CGPoint(x: cardRect.midX, y: cardRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // 2. 顶部极简菜单栏胶囊条
        let barW = cardRect.width * 0.72
        let barH = cardRect.height * 0.21
        let barRect = CGRect(
            x: cardRect.midX - barW / 2,
            y: cardRect.minY + cardRect.height * 0.56,
            width: barW,
            height: barH
        )
        let barPath = CGPath(
            roundedRect: barRect,
            cornerWidth: barH * 0.45,
            cornerHeight: barH * 0.45,
            transform: nil
        )
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
        ctx.addPath(barPath)
        ctx.fillPath()

        // 菜单栏内右侧常驻点 + 分隔线 + 折叠箭头
        let dotR = barH * 0.20
        let dotY = barRect.midY
        for idx in 0..<2 {
            let dotX = barRect.maxX - barH * 0.65 - CGFloat(idx) * (dotR * 3.1)
            ctx.setFillColor(CGColor(red: 0.94, green: 0.96, blue: 1.0, alpha: 0.92))
            ctx.fillEllipse(in: CGRect(x: dotX - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
        }

        // 中间分隔竖线
        let divX = barRect.minX + barW * 0.48
        ctx.setStrokeColor(CGColor(red: 0.45, green: 0.76, blue: 1.0, alpha: 0.95))
        ctx.setLineWidth(max(1.5, s * 0.022))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: divX, y: barRect.minY + barH * 0.24))
        ctx.addLine(to: CGPoint(x: divX, y: barRect.maxY - barH * 0.24))
        ctx.strokePath()

        // 左侧折叠指向箭头 (<)
        let chevX = barRect.minX + barW * 0.27
        let chevSize = barH * 0.26
        ctx.setStrokeColor(CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 0.95))
        ctx.setLineWidth(max(1.5, s * 0.026))
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: chevX + chevSize * 0.55, y: dotY + chevSize))
        ctx.addLine(to: CGPoint(x: chevX - chevSize * 0.55, y: dotY))
        ctx.addLine(to: CGPoint(x: chevX + chevSize * 0.55, y: dotY - chevSize))
        ctx.strokePath()

        // 3. 下方第二行悬浮栏胶囊示意
        let subW = cardRect.width * 0.56
        let subH = cardRect.height * 0.19
        let subRect = CGRect(
            x: cardRect.midX - subW / 2,
            y: cardRect.minY + cardRect.height * 0.24,
            width: subW,
            height: subH
        )
        let subPath = CGPath(
            roundedRect: subRect,
            cornerWidth: subH * 0.45,
            cornerHeight: subH * 0.45,
            transform: nil
        )
        ctx.setFillColor(CGColor(red: 0.30, green: 0.64, blue: 1.0, alpha: 0.22))
        ctx.addPath(subPath)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 0.45, green: 0.76, blue: 1.0, alpha: 0.55))
        ctx.setLineWidth(max(1.0, s * 0.012))
        ctx.addPath(subPath)
        ctx.strokePath()

        // 悬浮栏中的 3 个折叠图标点
        let subDotR = subH * 0.18
        for idx in -1...1 {
            let x = subRect.midX + CGFloat(idx) * (subW * 0.24)
            ctx.setFillColor(CGColor(red: 0.85, green: 0.93, blue: 1.0, alpha: 0.92))
            ctx.fillEllipse(in: CGRect(x: x - subDotR, y: subRect.midY - subDotR, width: subDotR * 2, height: subDotR * 2))
        }

        // 外框微弱高光描边
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
        ctx.setLineWidth(max(1.0, s * 0.01))
        ctx.addPath(cardPath)
        ctx.strokePath()

        return ctx.makeImage()
    }

    @MainActor
    public static func makeApplicationIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 512, height: 512))
        for px in [128, 256, 512] {
            if let cg = renderCGImage(pixelSize: px) {
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = NSSize(width: CGFloat(px) / 2, height: CGFloat(px) / 2)
                image.addRepresentation(rep)
            }
        }
        return image
    }
}
