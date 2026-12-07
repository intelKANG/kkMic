# kkMic

[![Latest Release](https://img.shields.io/github/v/release/intelKANG/kkMic?style=flat-square&label=Release&color=007AFF)](https://github.com/intelKANG/kkMic/releases/latest)
![macOS 13.0+](https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon & Intel](https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-555555?style=flat-square)
![Apple Notarized](https://img.shields.io/badge/Apple-Notarized-34C759?style=flat-square&logo=apple&logoColor=white)
[![Driver License: GPL-3.0](https://img.shields.io/badge/Driver-GPL--3.0-blue?style=flat-square)](THIRD_PARTY_NOTICES.md)

[核心功能](#核心功能) · [安装](#安装) · [兼容性](#兼容性) · [更多截图](#更多截图)

> **可能是你能找到最好用的 Google TV / Chromecast 语音遥控器 macOS 配套软件。**

将 Google TV / Chromecast 语音遥控器变成 Mac 的**无线语音麦克风**与**桌面快捷控制器**，内置虚拟麦克风驱动，开箱即用。

![kkMic 连接页](docs/screenshots/connection.png)

---

## 核心功能

- **无线语音输入**：支持短按切换与按住说话两种手势；同时支持「单击切换」与「按住说话」两种热键触发模式；针对杰理 `0x011B` 遥控器自动将中间「确认键」设为 0.38s 极速收音键（不影响旧款遥控器）；遥控器离线时自动切回备用麦克风。
- **全 15 键三手势自定义**：包括语音键与左右方向键在内全部 15 个按键均可自由配置**单击 / 双击 / 长按**——内置 62 项动作（应用/桌面切换、媒体与亮度、滚动、视频倍速按住直通、URL Scheme、短语输入）及常用应用一键启动。
- **免快捷键自动聚焦输入框**：打开 Codex、ChatGPT、Claude、Cursor、微信等应用时，通过 macOS 辅助功能直接定位主对话输入框，无需配置或发送聚焦快捷键；同时提供独立的「聚焦输入框」按键动作。
- **一键快速笔记**：按下预设键自动新建 **Apple 备忘录** 或 **闪念笔记（SnapNote）** 并写入 `#标签`，直接口述记灵感。
- **其他特性**：支持多只遥控器同时连接与自动切换、短报文遥控器蓝牙日志全键恢复、中英双语界面、实时电量显示、Apple 官方公证、应用内自动更新与一键完整卸载（含虚拟驱动与蓝牙日志描述文件）。

---

## 安装

1. 前往 [GitHub Releases](https://github.com/intelKANG/kkMic/releases/latest) 下载 `kkMic-1.2.0.dmg`（或 `kkMic.app.zip`）
2. 打开安装包并将 **`kkMic.app`** 拖入「应用程序（`/Applications`）」
3. 打开 `kkMic`，按应用内引导完成驱动安装、权限授权与蓝牙配对即可

---

## 兼容性

| 项目 | 支持范围 |
| --- | --- |
| **系统** | macOS 13.0+（Apple Silicon & Intel），支持中文 / English 双语界面 |
| **遥控器** | Google TV / Chromecast 语音遥控器（`G9N9N` / `GY3LE`）及 Android TV ATVV 语音遥控器（含 `0x011B` / 短报文兼容批次） |
| **语音输入软件** | 已完整适配 **微信输入法**（支持按住说话与单击模式）、**豆包输入法**、**Vokie**、**Typeless**；兼容 **Wispr Flow**、**Superwhisper**、**macOS 听写** 等自选麦克风语音软件 |
| **快速笔记** | **Apple 备忘录**、**闪念笔记（SnapNote）** |

---

## 更多截图

<details>
<summary>展开查看：按键自定义 / 快速笔记 / 通用设置</summary>

### 按键自定义
![kkMic 按键映射](docs/screenshots/mappings.png)

### 快速笔记
![kkMic 快速笔记](docs/screenshots/snapnote.png)

### 通用设置
![kkMic 通用与权限](docs/screenshots/general.png)

</details>

---

## 常见问题与鸣谢

- **停用或卸载后语音输入法没声音**：在语音软件设置中将麦克风改回「系统默认」即可。
- **卸载方式**：在应用内「通用 → 驱动与卸载」可单独卸载虚拟麦克风驱动、单独移除蓝牙日志描述文件，或点击「卸载…」一键完整清理应用、驱动与系统配置。
- **文档与反馈**：[技术实现笔记](docs/TECHNICAL_NOTES.md) · [开发与构建指南](DEVELOPMENT.md) · [问题反馈 (Issues)](https://github.com/intelKANG/kkMic/issues)
- **开源鸣谢**：内置虚拟麦克风驱动基于 [BlackHole](https://github.com/ExistentialAudio/BlackHole)（GPL-3.0）；协议参考 [vRemoter](https://github.com/VincentKingHsu/vRemoter)。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
