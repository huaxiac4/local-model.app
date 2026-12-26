<div align="center">

# LocalModelManager (`local-model.app`)

**专为 macOS（Apple Silicon）打造的原生本地大模型桌面与菜单栏管理器**

完全脱离 DSH 独立运行 · 原生 SwiftUI + Liquid Glass · 统一纳管 **oMLX** 与 **llama.cpp**

[![Release](https://img.shields.io/github/v/release/huaxiac4/local-model.app?color=d96b27&style=flat-square)](https://github.com/huaxiac4/local-model.app/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-13.0%2B%20(Apple%20Silicon)-1e9e63?style=flat-square&logo=apple)](#系统要求)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B%20%7C%20SwiftUI-f05138?style=flat-square&logo=swift)](#从源码构建与打包)
[![Engines](https://img.shields.io/badge/Engines-oMLX%20%7C%20llama.cpp-0ea5b0?style=flat-square)](#核心特性)
[![License](https://img.shields.io/badge/License-MIT-5c6575?style=flat-square)](LICENSE)

[立即下载 v1.0.0](https://github.com/huaxiac4/local-model.app/releases/latest) · [界面预览](#界面预览) · [核心特性](#核心特性) · [快速开始](#快速开始) · [性能实测参考](#长上下文性能实测参考) · [常见问题](#常见问题)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/models-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/models-light.png">
  <img alt="LocalModelManager 主界面预览" src="docs/models-light.png" width="100%">
</picture>

</div>

---

## 项目简介

`LocalModelManager` 是一个轻量、零外部运行时依赖的 macOS 原生应用，完整继承并超越 `dsh-local-model-manager` 的全部能力，无需依赖 DeepSeek Harness（DSH）或任何 Electron/浏览器壳即可独立运行。

界面架构参考 [Crvesoft/CookLLM](https://github.com/Crvesoft/CookLLM) 的高秩序桌面工作台设计，并融合 **Apple SwiftUI Liquid Glass** 质感（在 macOS 26+ 自动启用原生 `.glassEffect` 液态玻璃材质，macOS 13–15 优雅降级为 `.ultraThinMaterial`）。

---

## 实机界面预览（浅色 / 深色双主题）

### 顶部菜单栏快捷面板
常驻 macOS 状态栏，显示运行模型数量、统一内存与可用余量进度条、实时 `tok/s` 与内存占用，随时一键启动/停止模型或打开主工作台。

<div align="center">
  <img src="docs/menubar-dark.png" alt="菜单栏快捷面板" width="420" />
</div>

### 1. 模型仓库（Models）
支持网格/列表双视图切换、实时吞吐与内存占用展示、展开查看预填/解码/KV 命中率/MTP 接受率与会话统计、重启/复制连接/清缓存/删除实例等快捷操作。

| 浅色模式 (Light) | 深色模式 (Dark) |
| :---: | :---: |
| <img src="docs/models-light.png" alt="模型仓库 浅色模式" width="100%" /> | <img src="docs/models-dark.png" alt="模型仓库 深色模式" width="100%" /> |

### 2. 运行预设（Profiles）
按 `oMLX` / `llama.cpp` 引擎分组展示所有实例的端口、并发、SSD 缓存上限、MTP 推测解码、日志级别与监听地址参数胶囊，一键编辑或启停。

| 浅色模式 (Light) | 深色模式 (Dark) |
| :---: | :---: |
| <img src="docs/profiles-light.png" alt="运行预设 浅色模式" width="100%" /> | <img src="docs/profiles-dark.png" alt="运行预设 深色模式" width="100%" /> |

### 3. 监控日志与性能分析（Analytics & Logs）
集成当前性能汇总卡（Decode / Prefill / KV 命中率 / MTP 接受率）、Decode/Prefill 双面积对比趋势图、4 连实时网格面积监控卡以及可点击复制的 `LIVE` API 徽章。

| 浅色模式 (Light) | 深色模式 (Dark) |
| :---: | :---: |
| <img src="docs/analytics-light.png" alt="监控日志 浅色模式" width="100%" /> | <img src="docs/analytics-dark.png" alt="监控日志 深色模式" width="100%" /> |

### 4. 系统设置（Settings）
统一管理模型扫描目录、外观主题（跟随系统 / 浅色 / 深色）、独立配置文件路径、从 DSH 一键导入历史配置以及本机环境检测报告。

| 浅色模式 (Light) | 深色模式 (Dark) |
| :---: | :---: |
| <img src="docs/settings-light.png" alt="系统设置 浅色模式" width="100%" /> | <img src="docs/settings-dark.png" alt="系统设置 深色模式" width="100%" /> |

---

## 核心特性

| 维度 | 能力说明 |
| :--- | :--- |
| **原生双形态体验** | 顶部状态栏 `MenuBarExtra` 快捷面板（显示运行数、一键加载/卸载/重启/复制连接）+ 独立可折叠侧边栏主窗口 |
| **双推理引擎** | 原生管理 **oMLX**（Apple Silicon MLX 推理服务）与 **llama.cpp**（`llama-server` GGUF 推理服务） |
| **自适应高频监控** | 推理/加载中 **1s**、已加载空闲 **2s**、离线 **5s** 自适应轮询；精确解析实时 Decode / Prefill `tok/s`、并发路数、KV 命中率、MTP 接受率、统一内存 `wired` / Metal 上限 / Swap / 磁盘余量 |
| **智能发现与管理** | 自动扫描注册目录与 `~/omlx-instances/*.json`，识别参数量/量化/格式/推测头与非 LLM 预检测，一键建实例并自动分配空闲端口 |
| **一键场景预设** | 内置「极速响应 / 日常均衡 / 256K 长上下文 / 代码精准」4 组推荐配置，实时估算峰值内存并给出上限预警 |
| **oMLX 深度调优** | 上下文上限、`max_tokens`、并发、SSD 前缀缓存上限、**TurboQuant KV 量化（4/8-bit + 尾层保护）**、**FP16 激活加速**、**MoE 专家 SSD 卸载比例滑块**、**MTP 预测深度（1–6）**、**SpecPrefill**、**思考预算（Thinking Budget）**、受限语法与默认采样参数 |
| **llama.cpp 精细控制** | 上下文 `-c`、并发 `--parallel`、**Flash Attention（`-fa`）**、**K/V Cache 量化（`f16`/`q8_0`/`q4_0`）**、`-ngl`、线程 `-t`、批处理 `-b`、`--mlock`、`--jinja` 与完整采样参数 |
| **开发者友好** | 自动生成并一键复制当前实例的 **`curl` / `Python (OpenAI SDK)` / 环境变量** 接入代码；高级 CLI 逐行编辑；Finder 一键直达模型/日志/`model_settings.json` |
| **独立配置与迁移** | 独立保存于 `~/.local-model-manager/config.json`，首次启动自动从 `~/.dsh/model-manager.json` 导入已有实例，也可随时增量同步 |

---

## 快速开始

### 方式一：直接下载 Release（推荐）

1. 前往 [Releases](https://github.com/huaxiac4/local-model.app/releases/latest) 下载最新的 `LocalModelManager-v1.0.0-arm64.zip`。
2. 解压后将 `LocalModelManager.app` 拖入 `/Applications`（应用程序）目录。
3. 首次打开若 macOS 提示来自未识别开发者，请在「系统设置 → 隐私与安全性」中点击「仍要打开」，或执行：
   ```bash
   xattr -cr /Applications/LocalModelManager.app
   ```

### 方式二：从源码构建与打包

确保本机已安装 Xcode（含 macOS SDK / Swift 5.9+）：

```bash
git clone https://github.com/huaxiac4/local-model.app.git
cd local-model.app
bash scripts/build_app.sh
```

脚本会自动执行 `swift build -c release`、组装 `dist/LocalModelManager.app`、写入 `Info.plist` 并完成本地 ad-hoc 签名：

```bash
# 直接运行
open dist/LocalModelManager.app

# 或安装到应用程序目录
cp -Rf dist/LocalModelManager.app /Applications/
```

---

## 系统要求

- **操作系统**：macOS 13.0 (Ventura) 及以上（推荐 **macOS 26+** 体验原生 SwiftUI Liquid Glass 质感）
- **硬件架构**：Apple Silicon（M1 / M2 / M3 / M4 系列）
- **推理后端**：本地已安装 `omlx` 或 `llama-server`（`llama.cpp`）

---

## 配置说明

配置文件路径：`~/.local-model-manager/config.json`（首次启动自动生成，如存在 `~/.dsh/model-manager.json` 会自动迁移）。

```json
{
  "autoDiscover": true,
  "modelDirs": ["/Users/you/models"],
  "cacheRoot": "/Users/you/.local-model-manager/cache",
  "defaultCacheGb": 80,
  "maxContext": 262144,
  "llamaContext": 32768,
  "instances": [
    {
      "key": "Qwen4-35B-A3B-oQ4e-mtp",
      "name": "Qwen4-35B-A3B-oQ4e-mtp",
      "host": "127.0.0.1",
      "port": 8003,
      "apiKey": "omlx-local-key",
      "modelId": "Qwen4-35B-A3B-oQ4e-mtp",
      "modelPath": "/Users/you/models/Qwen4-35B-A3B-oQ4e-mtp",
      "runner": "omlx",
      "cacheMaxGb": 64
    }
  ]
}
```

---

## 长上下文性能实测参考

以下为作者本机（**64 GB 统一内存 Mac**，Metal 动态上限 `53.28 GB`）运行 `Qwen4-35B-A3B-oQ4e-mtp`（4-bit TurboQuant KV + MTP + SSD 前缀缓存）的真实压测数据：

| 档位 | 模式 | 实际 `prompt_tokens` | 缓存命中率 | TTFT (s) | Prefill (tok/s) | Decode (tok/s) | 大海捞针 | 峰值 `wired` (GiB) |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **128K** | Cold | `130,669` | `0.0%` | `90.15` | `1,449.4` | `84.00` | ✅ | `45.64` |
| **128K** | Warm | `130,665` | `97.2%` | **`3.29`** | `39,737`* | **`107.72`** | ✅ | `44.63` |
| **256K** | Cold | `262,075` | `0.0%` | `187.63` | `1,396.7` | `56.00` | ✅ | `51.00` |
| **256K** | Warm | `262,071` | `98.5%` | **`4.25`** | `61,670`* | **`81.01`** | ✅ | `49.02` |
| **512K** | Cold | 推进至 `519,124` | `0.0%` | OOM 中止 | `~1,093` | — | ❌ | 触顶 `53.3 GB` |

*\*Warm 行的 Prefill 吞吐为等效值（`prompt_tokens / TTFT`）；实测建议 64GB Mac 上将该模型上下文上限设为 `262,144`（256K）以兼顾速度、召回率与安全性。*

---

## 项目结构

```text
local-model-manager/
├── Package.swift
├── scripts/build_app.sh              # 一键 Release 编译、组装与 ad-hoc 签名
├── docs/                             # 主页预览截图
└── Sources/LocalModelManager/
    ├── LocalModelManagerApp.swift    # App 入口、Window 与 MenuBarExtra
    ├── Models/AppModels.swift        # 配置、运行时状态与可编辑参数模型
    ├── Services/
    │   ├── ConfigManager.swift       # 独立配置读写、DSH 导入、全量参数同步
    │   ├── ModelManagerStore.swift   # 生命周期、自适应轮询与实时统计
    │   ├── ModelScanner.swift        # 模型扫描、量化/参数量/推测头检测
    │   └── SystemMonitor.swift       # 统一内存、Swap、磁盘、端口与进程管理
    └── Views/
        ├── CookTheme.swift           # CookLLM 风格色板与图表组件
        ├── LiquidGlassStyle.swift    # Apple SwiftUI Liquid Glass 封装
        ├── DashboardView.swift       # 侧栏、顶栏启动胶囊与 LogDock
        ├── InstanceCardViews.swift   # 模型仓库卡片/列表与运行预设页
        ├── SettingsEditorSheet.swift # 4-Tab 专业模型设置中心
        ├── DialogsAndLogs.swift      # 性能分析、日志终端、系统设置与路径弹窗
        └── MenuBarView.swift         # 顶部菜单栏快捷面板
```

---

## 常见问题

**Q: 为什么点击「启动服务」报错 `507: does not fit under the dynamic memory ceiling`？**  
A: 同时加载多个大模型超出了 macOS Metal 动态上限。请先卸载其他正在运行的模型，或减小上下文窗口 / 开启 KV 量化与 MoE SSD 卸载。

**Q: 修改设置后什么时候生效？**  
A: oMLX 的 `max_context_window`、`max_tokens`、`mtp_enabled`、`turboquant_*` 等支持运行中 HTTP **热更新**；端口、并发、SSD 缓存上限及 llama.cpp CLI 参数需要重启服务生效（可直接点击设置页右下角「**保存并重启**」）。

**Q: 会不会修改或删除我原有的 DSH 配置？**  
A: 不会。本应用仅在首次启动（或您手动点击「从 DSH 导入」）时只读读取 `~/.dsh/model-manager.json`，所有变更仅写入独立的 `~/.local-model-manager/config.json`。

---

## 安全与免责声明

- 本工具仅在本地管理并调用您自行安装的 `oMLX` / `llama.cpp` 推理引擎与本地模型权重，**不收集、不上传**任何配置、提示词或对话数据。
- 本软件按“原样（AS IS）”提供，不附带任何明示或暗示的担保；使用本软件产生的风险由用户自行承担。

## 开源协议

基于 [MIT License](LICENSE) 开源。
