import AppKit
import BarScaleCore

@MainActor
private func startBarScale() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // 激活策略（前台显示 Dock / 后台隐藏 Dock）由 AppDelegate 按用户配置动态应用
    app.run()
}

startBarScale()
