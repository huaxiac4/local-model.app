# LocalModelManager (`local-model.app`)

专为 **macOS（Apple Silicon）** 打造的原生本地大模型桌面与菜单栏管理器。完整继承并超越 `dsh-local-model-manager`，完全脱离 DSH 独立运行，原生支持 **oMLX** 与 **llama.cpp** 双推理引擎。

---

## 核心特性

### 菜单栏与原生桌面体验
- **顶部菜单栏一键控制**：常驻状态栏图标，随时一键加载、切换或卸载本地模型，无需反复打开终端。
- **CookLLM 风格可折叠工作台**：支持主窗口与紧凑模式灵活切换，融合 **Apple SwiftUI Liquid Glass** 视觉质感（在 macOS 26+ 自动启用原生 Liquid Glass 玻璃材质）。

### 实时系统与推理监控
- **统一内存与 Metal 监控**：实时展示 macOS 统一内存占用、Swap 使用量以及 Metal GPU 显存上限。
- **吞吐与趋势可视化**：实时采集 Decode / Prefill 吞吐速度（tok/s），提供双面积趋势图与 **MTP（Multi-Token Prediction）接受率** 监控。
- **LogDock 终端流**：内置可折叠日志停靠栏，实时追踪推理服务标准输出与诊断日志。

### 专业模型设置中心
- **4 组场景一键预设**：内置针对不同负载（如日常对话、代码生成、长上下文、极限省显存等）的快速预设，开箱即用。
- **实时显存估算**：调整上下文长度、KV 缓存精度与批处理参数时，动态估算统一内存与显存需求。
- **oMLX 深度调优**：支持 **TurboQuant KV 量化**、**MoE 专家 SSD 卸载**、**MTP 预测深度** 以及 **思考预算（Thinking Budget）** 等高级选项。
- **llama.cpp 精细控制**：支持 **Flash Attention**、**K/V 缓存量化**、GPU 层卸载（`ngl`）以及完整采样参数配置。
- **一键复制接入代码**：自动生成当前模型服务的 `curl` 与 `Python`（OpenAI 兼容接口）调用示例，一键复制即可接入开发工作流。

### 独立配置与平滑迁移
- **独立配置存储**：配置持久化至 `~/.local-model-manager/config.json`，完全独立运行，不依赖外部脚手架。
- **自动向后兼容导入**：首次启动时如检测到旧版 `~/.dsh/model-manager.json`，自动迁移已有模型配置，零成本平滑切换。

---

## 系统要求

- **操作系统**：macOS 13.0 (Ventura) 及以上（推荐 macOS 26+ 以体验原生 SwiftUI Liquid Glass 质感）
- **硬件架构**：Apple Silicon（M1 / M2 / M3 / M4 系列）
- **推理后端**：本地已安装并配置 `omlx` 或 `llama-server`（`llama.cpp`）

---

## 快速开始

### 方式一：直接下载 Release（推荐）

1. 前往 [Releases](https://github.com/huaxiac4/local-model.app/releases) 页面下载最新的 `LocalModelManager-v1.0.0-arm64.zip`。
2. 解压后将 `LocalModelManager.app` 拖入 `/Applications`（应用程序）文件夹。
3. 首次打开若 macOS 提示来自未识别开发者，请在「系统设置 → 隐私与安全性」中点击「仍要打开」，或执行：
   ```bash
   xattr -cr /Applications/LocalModelManager.app
   ```

### 方式二：从源码构建与打包

确保已安装 Xcode Command Line Tools（Swift 5.9+）：

```bash
git clone https://github.com/huaxiac4/local-model.app.git
cd local-model.app
bash scripts/build_app.sh
```

构建完成后，打包好的独立应用位于 `dist/LocalModelManager.app`。

---

## 安全与免责声明

- 本工具仅在本地管理并调用您自行安装的 `oMLX` / `llama.cpp` 推理引擎与本地模型权重，不会向任何第三方服务器上传您的配置、提示词或对话数据。
- 本地运行大语言模型可能占用大量统一内存、GPU 与 SSD 读写资源，请根据设备内存规格合理配置模型量化精度与上下文长度。
- 本软件按“原样（AS IS）”提供，不附带任何明示或暗示的担保；使用本软件产生的任何风险由用户自行承担。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
