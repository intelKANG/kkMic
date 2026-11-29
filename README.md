# kkMic

[![Latest Release](https://img.shields.io/github/v/release/intelKANG/kkMic?style=flat-square&label=Release&color=007AFF)](https://github.com/intelKANG/kkMic/releases/latest)
![macOS 13.0+](https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon & Intel](https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-555555?style=flat-square)
![Apple Notarized](https://img.shields.io/badge/Apple-Notarized-34C759?style=flat-square&logo=apple&logoColor=white)
[![Driver License: GPL-3.0](https://img.shields.io/badge/Driver-GPL--3.0-blue?style=flat-square)](THIRD_PARTY_NOTICES.md)

[核心功能](#核心功能) · [兼容性](#兼容性) · [安装与快速上手](#安装与快速上手) · [常见问题](#常见问题与卸载) · [English Overview](#english-overview)

> **可能是你能找到最好用的 Google TV / Chromecast 语音遥控器 macOS 配套软件。**

`kkMic` 将 Google TV / Chromecast 蓝牙语音遥控器变成 Mac 的**无线语音麦克风**与**可编程桌面控制器**。原生整合蓝牙 LE（ATVV）语音通道、`kkMic` 虚拟声卡驱动与系统级快捷键映射，搭配常用语音输入软件与笔记工具，开箱即用。

---

## 核心功能

- **混合手势无线语音输入**：按遥控器语音键即可说话打字，原生同时支持**短按切换**与**按住说话、松开结束**两种交互，无需在输入法中来回切换模式；针对遥控器休眠唤醒与冷启动做了首帧就绪保护，减少漏录。
- **离线自动回退备用麦克风**：遥控器断开或休眠时自动切回 Mac 内置或指定的备用麦克风，保持语音输入随时可用。
- **14 键 × 3 种手势自由定制**：除语音键外，遥控器其余 14 个按键均支持**单击、双击、长按**独立配置，互不冲突——可映射系统快捷键、启动应用或打开文件、输入预设文本、以及方向左右键快速切换应用。
- **一键快速笔记**：按下一个预设按键即可唤起 **Apple 备忘录** 或 **闪念笔记（SnapNote）**，自动新建带 `#标签` 的笔记并将光标定位至正文，衔接语音记录灵感。
- **实时电量与 6 套收音提示音**：实时读取遥控器蓝牙电量（低于 15% 自动提醒），内置 6 套轻柔收音提示音（清脆、水滴、木鱼、风铃、未来、轻叩），在开始、结束与取消收音时提供清晰反馈。
- **Apple 官方公证与一键干净卸载**：已通过 Apple Developer ID 签名与官方公证，支持应用内检查与自动更新；内置一键彻底卸载，自动移除虚拟声卡驱动与本地配置，不留系统残留。

---

## 兼容性

| 维度 | 支持范围 |
| --- | --- |
| **操作系统** | macOS 13.0（Ventura）及以上，原生支持 **Apple Silicon** 与 **Intel** Mac |
| **遥控器硬件** | **Google TV / Chromecast 语音遥控器**（支持标准蓝牙 LE ATVV 语音协议） |
| **语音输入软件（已完整适配测试）** | **豆包输入法**、**微信输入法**、**Vokie**、**Typeless**（支持其语音输入功能） |
| **其他语音输入软件（通用兼容）** | **闪电说**、**macOS 系统听写（Dictation）**，以及其他支持选择麦克风（`kkMic`）与快捷键触发的语音输入应用 |
| **快速笔记软件** | **Apple 备忘录**（系统内置）、**闪念笔记（SnapNote）**（MCP 接口） |

---

## 安装与快速上手

1. **下载安装包**：前往 [GitHub Releases](https://github.com/intelKANG/kkMic/releases/latest) 下载经过 Apple 官方公证的最新 `kkMic.app.zip`。
2. **安装到应用程序**：解压后将 **`kkMic.app`** 拖入「应用程序（`/Applications`）」。
3. **启动并完成应用内引导**：打开 `kkMic`，按照界面内置的引导依次完成虚拟麦克风驱动安装、系统权限授权、蓝牙遥控器配对与语音输入法设置即可使用。

> 后续可随时在「连接」页点击**「上手引导」**重温配对与输入法配置，或在「通用」页开启自动更新。

---

## 界面预览

![kkMic 连接页](docs/screenshots/connection.png)

<details>
<summary>查看更多界面截图（按键自定义 / 快速笔记 / 通用设置）</summary>

### 按键自定义
![kkMic 按键映射](docs/screenshots/mappings.png)

### 快速笔记
![kkMic 快速笔记](docs/screenshots/snapnote.png)

### 通用设置
![kkMic 通用与权限](docs/screenshots/general.png)

</details>

---

## 常见问题与卸载

- **停用或卸载 `kkMic` 后语音输入法没有声音怎么办？**
  打开你使用的语音输入软件设置，将麦克风设备从 `kkMic` 改回**「系统默认」**即可。
- **如何彻底卸载 `kkMic`？**
  打开 `kkMic` 进入「通用」页面，在「驱动与卸载」中点击**「卸载…」**，即可一键移除虚拟麦克风驱动、清理应用配置并将应用移至废纸篓。
- **遇到问题或有功能建议？**
  欢迎前往 [GitHub Issues](https://github.com/intelKANG/kkMic/issues) 提交反馈。

---

## 技术文档与开源鸣谢

- **技术原理与实现笔记**：了解虚拟声卡设备发现、混合手势状态机与蓝牙语音唤醒等底层设计，详见 [docs/TECHNICAL_NOTES.md](docs/TECHNICAL_NOTES.md)。
- **源码构建与开发指南**：面向开发者的编译、测试与打包说明详见 [DEVELOPMENT.md](DEVELOPMENT.md)。
- **开源鸣谢**：
  - [BlackHole](https://github.com/ExistentialAudio/BlackHole)（GNU GPL v3）：内置 `kkMic` 虚拟麦克风驱动基于 BlackHole 源码构建。
  - [vRemoter](https://github.com/VincentKingHsu/vRemoter)：提供 Chromecast 语音遥控器与 ATVV 协议参考。
  - 完整第三方开源许可声明详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## English Overview

**kkMic** is a native **Google TV / Chromecast Voice Remote for Mac** companion app that turns your **Chromecast Voice Remote on macOS** into a wireless **virtual microphone** and programmable **macOS Bluetooth voice remote** controller.

Designed for hands-free voice typing and fast desktop control, `kkMic` integrates a native **ATVV macOS driver** bridge (Bluetooth LE voice streaming), a bundled `kkMic` **virtual microphone for macOS** (CoreAudio HAL), and a low-latency button mapper—making it a reliable **voice dictation remote** for everyday Mac workflows.

### Key Features

- **Hybrid Tap & Hold Voice Input**: Trigger voice dictation with either a quick tap-to-toggle or hold-to-talk gesture on the remote's microphone button, with cold-start wake protection.
- **Automatic Fallback Microphone**: Seamlessly falls back to your built-in Mac mic or another selected microphone whenever the remote is asleep or disconnected.
- **14 Programmable Buttons × 3 Gestures**: Assign independent single-tap, double-tap, and long-press actions (shortcuts, apps, files, text snippets, or app switching) across 14 buttons.
- **One-Key Quick Note**: Launch Apple Notes or SnapNote with an automatic `#tag` and focus the note body ready for voice dictation.
- **Live Battery & 6 Sound Cues**: Real-time Bluetooth battery indicator (with low-battery alerts) and 6 gentle audio cues for start, stop, and cancel feedback.
- **Apple Notarized & Clean Uninstall**: Developer ID signed and notarized by Apple for macOS 13.0+ (Apple Silicon & Intel), with built-in updates and one-click clean removal of both the virtual audio driver and app.

### Quick Start

1. Download the latest notarized `kkMic.app.zip` from [GitHub Releases](https://github.com/intelKANG/kkMic/releases/latest).
2. Unzip and drag **`kkMic.app`** into `/Applications`.
3. Launch `kkMic` and follow the built-in onboarding to install the virtual mic driver, grant macOS permissions, pair your remote, and configure your preferred voice dictation app (such as macOS Dictation, Vokie, Typeless, Doubao Input Method, WeChat Input Method, or FlashSpeak / 闪电说).
