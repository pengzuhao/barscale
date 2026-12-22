# 参与贡献

欢迎提交 Issue、功能建议和 Pull Request！

## 本地开发方式

无需额外脚本，直接用 Xcode 或 SwiftPM 即可开发与测试：

- **Xcode**：直接双击或执行 `open Package.swift`，选择 `BarScale` scheme 按 `⌘R` 运行、`⌘U` 执行单元测试。
- **命令行**：
  - `swift test` 运行单元测试
  - `swift build` 编译工程

## 提交规范

- 保持单一职责与最小改动，新增核心逻辑请补充对应单元测试。
- 提交前确保 `swift test` 全部通过且无 Swift 6 并发警告。
- 所有系统权限逻辑需遵守隐私最小化与无权限平滑降级原则。
