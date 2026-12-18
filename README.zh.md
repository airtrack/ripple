# Ripple

[English](README.md) | **简体中文**

一款为 **macOS Tahoe (26+)** 打造的原生 BitTorrent 客户端，界面采用 Apple **Liquid Glass** 设计语言与类似 Apple Music 的可收起三栏布局，底层由 Rust 高性能 BT 引擎 [`librqbit`](https://github.com/ikatson/rqbit) 通过 UniFFI 驱动。

## 主要特性

- **Liquid Glass 三栏界面**：可收起的左侧状态筛选栏、支持搜索排序与悬浮底部玻璃状态胶囊的下载列表，以及可收起的右侧详情检查器（概览、文件、Peers、Trackers）。
- **GitHub 风格分片瓷砖矩阵**：右侧「概览」与「文件」标签页按真实分片位图实时绘制圆角瓷砖墙——支持 5 级绿色完成色阶、带斜纹浅灰块标示不下载（跳过）分片、悬停查看分片号与进度，并支持在瓷砖视图与线性进度条间一键切换。
- **下载前预览与折叠文件树**：支持本地 `.torrent` 与磁力链接下载前解析预选文件，提供带三态复选框的折叠目录树，下载过程中亦可随时增删勾选文件。
- **全局与单任务双维度配置**：
  - 全局设置（`⌘,`）：默认下载目录、DHT、uTP、UPnP、LSD、仅 IPv4、固定/随机端口、SOCKS5 代理、Peer 数/并发校验/请求窗口调优、全局限速（热生效）、分享率自动暂停、默认 Trackers、IP 黑名单与 Fastresume。
  - 单任务覆盖：自定义保存目录、单任务限速、最大 Peer 数、文件正则过滤、追加 Trackers 与添加后暂停。
- **自动校验续传与目录智能匹配**：自动对目标目录已有数据执行逐分片 SHA-1 校验续传（兼容 Ripple 移除任务保留的文件及其他 BT 客户端未完成下载）；自定义目录遵循与默认目录一致的多文件子目录规则，自动防套娃并识别已有/改名目录。
- **原生 macOS 集成**：
  - 支持 Finder 默认打开 `.torrent` 与系统 `magnet:` 协议接管，以及拖放 `.torrent`、磁力链接与 InfoHash。
  - 支持任务多选批量操作与快捷键（`Space`、`Delete`、`⌘⌫`）。
  - 关闭主窗口后后台保持运行，在 Dock 图标上实时绘制 ↓/↑ 速率角标并提供 Dock 右键实时状态菜单。
  - 支持下载完成系统通知与活跃传输期间自动防休眠。

## 项目结构

```text
ripple/
├── project.yml                  # XcodeGen 工程描述
├── scripts/
│   └── build-rust.sh            # 编译 Rust 库并生成 UniFFI Swift 绑定与 XCFramework
├── crates/
│   ├── Cargo.toml               # Rust Workspace
│   ├── ripple-engine/           # librqbit 封装与 UniFFI FFI 导出
│   └── uniffi-bindgen/          # 本地 uniffi-bindgen CLI 工具
└── swift/
    ├── Frameworks/              # 生成的 RippleEngineFFIInternal.xcframework
    ├── RippleCore/              # Swift 绑定封装、分片位图、配置模型与 TorrentStore
    ├── RippleApp/               # SwiftUI Liquid Glass 三栏 macOS 应用与 Dock 渲染
    └── RippleTests/             # RippleCore 单元测试
```

## 环境要求

- macOS 26.0+ (Tahoe)，Apple Silicon (`aarch64-apple-darwin`)
- Xcode 26+（含 macOS 26+ SDK）
- Rust 工具链（`cargo`、`rustc`）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）

## 快速构建与运行

1. 编译 Rust 引擎并生成 Swift 绑定与 XCFramework：
   ```bash
   ./scripts/build-rust.sh release
   ```
2. 生成 Xcode 工程并打开：
   ```bash
   xcodegen generate
   open Ripple.xcodeproj
   ```
3. 命令行编译与运行测试：
   ```bash
   cargo test --manifest-path crates/Cargo.toml -p ripple-engine
   xcodebuild test -project Ripple.xcodeproj -scheme Ripple -destination 'platform=macOS'
   ```
