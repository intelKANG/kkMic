# kkMic

[![Latest Release](https://img.shields.io/github/v/release/intelKANG/kkMic?style=flat-square&label=Release&color=007AFF)](https://github.com/intelKANG/kkMic/releases/latest)
![macOS 13.0+](https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon & Intel](https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-555555?style=flat-square)
![Apple Notarized](https://img.shields.io/badge/Apple-Notarized-34C759?style=flat-square&logo=apple&logoColor=white)
[![Driver License: GPL-3.0](https://img.shields.io/badge/Driver-GPL--3.0-blue?style=flat-square)](THIRD_PARTY_NOTICES.md)

[核心功能](#核心功能) · [安装](#安装) · [兼容性](#兼容性) · [更多截图](#更多截图) · [English](#english-overview)

> **可能是你能找到最好用的 Google TV / Chromecast 语音遥控器 macOS 配套软件。**

将 Google TV / Chromecast 语音遥控器变成 Mac 的**无线语音麦克风**与**桌面快捷控制器**，内置虚拟麦克风驱动，开箱即用。

![kkMic 连接页](docs/screenshots/connection.png)

---

## 核心功能

- **无线语音输入**：按语音键即可说话打字，原生同时支持**短按切换**与**按住说话、松开结束**；遥控器休眠或离线时自动切回备用麦克风。
- **全键三手势自定义**：其余 14 个按键均支持**单击 / 双击 / 长按**独立配置——系统快捷键、启动应用、输入文本、方向键切换应用。
- **一键快速笔记**：按下预设键自动新建 **Apple 备忘录** 或 **闪念笔记（SnapNote）** 并写入 `#标签`，直接口述记灵感。
- **其他特性**：支持实时电量显示、Apple 官方公证、应用内自动更新与一键卸载。

---

## 安装

1. 前往 [GitHub Releases](https://github.com/intelKANG/kkMic/releases/latest) 下载 `kkMic.app.zip`
2. 解压后将 **`kkMic.app`** 拖入「应用程序（`/Applications`）」
3. 打开 `kkMic`，按应用内引导完成驱动安装、权限授权与蓝牙配对即可

---

## 兼容性

| 项目 | 支持范围 |
| --- | --- |
| **系统** | macOS 13.0+（Apple Silicon & Intel） |
| **遥控器** | Google TV / Chromecast 语音遥控器（蓝牙 LE ATVV） |
| **语音输入软件** | 已完整适配 **豆包输入法**、**微信输入法**、**Vokie**、**Typeless**；通用兼容 **闪电说**、**macOS 听写** 及其他支持自选麦克风的语音软件 |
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
- **卸载方式**：在应用内「通用 → 驱动与卸载」点击「卸载…」，可一键移除驱动与配置。
- **文档与反馈**：[技术实现笔记](docs/TECHNICAL_NOTES.md) · [开发与构建指南](DEVELOPMENT.md) · [问题反馈 (Issues)](https://github.com/intelKANG/kkMic/issues)
- **开源鸣谢**：内置虚拟麦克风驱动基于 [BlackHole](https://github.com/ExistentialAudio/BlackHole)（GPL-3.0）；协议参考 [vRemoter](https://github.com/VincentKingHsu/vRemoter)。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## English Overview

**kkMic** is a native **Google TV / Chromecast Voice Remote for Mac** companion app that turns your remote into a wireless **virtual microphone for macOS** and programmable **macOS Bluetooth voice remote**. Built with a native **ATVV macOS driver** bridge and bundled CoreAudio virtual mic, it works out of the box as a low-latency **voice dictation remote**.

- **Wireless Voice Dictation**: Supports both tap-to-toggle and hold-to-talk on the remote mic button, with automatic fallback to your Mac's backup mic when offline.
- **14 Keys × 3 Gestures**: Assign independent single-tap, double-tap, and long-press actions (shortcuts, apps, text snippets, app switching).
- **One-Key Quick Note**: Launch Apple Notes or SnapNote with an automatic `#tag` ready for dictation.
- **Native & Signed**: Apple Notarized for macOS 13.0+ (Apple Silicon & Intel), with live battery display, in-app updates, and clean uninstall.

**Install**: Download `kkMic.app.zip` from [Releases](https://github.com/intelKANG/kkMic/releases/latest), drag **`kkMic.app`** to `/Applications`, and follow the in-app setup guide.
