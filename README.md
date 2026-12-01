<div align="center">

<img src="docs/images/logo.png" alt="Swai Logo" width="88" height="88" />

# Swai · 枢维智能

**面向 HarmonyOS NEXT 的端侧个人智能体助手与系统自动化平台**  
*Next-Generation Personal AI Agent & System Automation Platform for HarmonyOS NEXT*

[![Website](https://img.shields.io/badge/Website-shuwei--ai.github.io%2Fswai-0A59F7?style=flat-square)](https://shuwei-ai.github.io/swai/)
[![Release](https://img.shields.io/github/v/release/shuwei-ai/swai?style=flat-square&color=0A59F7&label=Release)](https://github.com/shuwei-ai/swai/releases)
[![HarmonyOS](https://img.shields.io/badge/HarmonyOS-NEXT%205.0%2B-0A59F7?style=flat-square&logo=huawei)](https://developer.huawei.com)
[![Architecture](https://img.shields.io/badge/Runtime-In--Process%20DSH%20Harness-4F46E5?style=flat-square)](#-系统架构-architecture)
[![License](https://img.shields.io/badge/License-Apache%202.0-0F766E?style=flat-square)](LICENSE)

[产品官网](https://shuwei-ai.github.io/swai/) · [快速开始](#-快速开始-getting-started) · [界面预览](#-界面预览-screenshots) · [使用案例](#-使用案例-use-cases) · [系统架构](#-系统架构-architecture) · [跨应用自动化配置](#-跨应用控制与自动化配置-cross-app-automation-setup) · [下载 Release](https://github.com/shuwei-ai/swai/releases)

</div>

---

## 🌟 项目简介 (Overview)

**Swai**（取自 **S**hu**w**ei + **AI**，发音同 `/sweɪ/`）是由**枢维智能**团队研发、深度适配华为 **HarmonyOS NEXT** 的端侧个人专属智能体助手。

不同于传统问答式聊天机器人，**Swai** 将 **DeepSeek Harness (DSH)**、**Python 3.13 / Node.js 离线沙箱** 与 **HarmonyOS 原生系统能力** 融合在同一进程内，打造真正具备端侧执行力、长上下文规划与跨应用协同能力的个人生产力伴侣：

| 能力维度 | 核心特性 |
| :--- | :--- |
| 🤖 **内置 DSH 原生引擎** | 进程内集成 DeepSeek Harness 运行时，支持完整思考链（Thinking Stream）实时透传、自主工具编排与多工作区管理 |
| 🌐 **画中画小窗 & 思考胶囊** | 支持全屏展开、悬浮小窗与边缘微型胶囊自由切换，1:1 手势拖拽磁吸贴边，多任务并行零打扰 |
| 📱 **跨应用智能自动化** | 基于鸿蒙原生「无线调试」通道免 Root 构建本地特权桥接，支持 UI 元素解析、模拟操控、网页浏览及公众号自动排版 |
| 💻 **双语言离线代码沙箱** | 内置 Node.js + CPython 3.13 轻量沙箱与独立 Shell 终端，本地直接执行脚本、文件处理与系统级命令 |
| 🔒 **端侧隐私优先** | 运行环境、工作区数据与敏感信息完全留存设备本地，全流程开源可审计 |

---

## 🖼️ 界面预览 (Screenshots)

<div align="center">
<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/workspace-selector.jpg" alt="DSH 智能体首页与工作区选择" width="280" /><br />
      <sub><b>DSH 智能体首页与工作区管理</b><br />支持流式对话、多工作区切换与本地目录新建</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/side-drawer.jpg" alt="侧边导航抽屉与运行调试状态" width="280" /><br />
      <sub><b>侧边抽屉与运行状态中心</b><br />一键切换智能体 / Shell / 浏览器，实时掌控调试与保活状态</sub>
    </td>
  </tr>
</table>
</div>

---

## 🎬 使用案例 (Use Cases)

| 场景 | 一句话指令示例 | 说明 | 实测视频 |
| :--- | :--- | :--- | :--- |
| 🎵 **汽水音乐搜歌播放** | “打开汽水音乐，搜索晴天并播放” | 自动启动汽水音乐，定位搜索框输入歌名并点击播放 | [小红书实测](https://xhslink.cn/o/7VVzIQj4GAK) |
| 🎁 **汽水音乐看广告领会员** | “帮我把汽水音乐的广告看完，领会员” | 自动进入福利页播放激励广告、识别倒计时并关闭直到领完奖励 | [小红书实测](https://xhslink.cn/o/A69fqmdlujV) |
| 📝 **撰写并发布小红书** | “把今天的开发记录整理成一篇小红书发出去” | 根据素材生成标题、正文与标签，自动选图填写并发布 | — |
| 📰 **公众号写作与排版** | “把这篇技术文章排版好，存到公众号草稿箱” | 将 Markdown 转换为公众号精美排版并写入后台草稿箱 | — |

---

## 🏗️ 系统架构 (Architecture)

<div align="center">
  <img src="docs/images/architecture.svg" alt="Swai 系统架构图" width="100%" />
</div>

---

## 🚀 快速开始 (Getting Started)

### 方式一：直接下载预编译未签名 HAP

前往 [GitHub Releases](https://github.com/shuwei-ai/swai/releases) 下载最新版本的 `Swai-x.x.x-unsigned.hap`，使用您自己的 HarmonyOS 调试证书与 Profile 完成签名后安装即可。

### 方式二：从源码编译构建

#### 环境要求
- **DevEco Studio**：5.0.0+ / HarmonyOS NEXT SDK（API 12+）
- **目标设备**：HarmonyOS NEXT 5.0+（`arm64-v8a` 真机）

#### 构建步骤
1. 克隆仓库并准备外部运行时依赖（首次会自动获取 `libnode.so` 并构建 `dsh-runtime.zip`，本地已存在时自动跳过）：
   ```bash
   git clone https://github.com/shuwei-ai/swai.git
   cd swai
   node tools/fetch_deps.mjs
   ```
2. 使用 DevEco Studio 打开项目，进入 `File -> Project Structure -> Signing Configs`，勾选 `Automatically generate signature` 生成本地调试签名。
3. 编译打包：
   ```bash
   hvigorw assembleHap --mode module -p product=default -p module=entry@default
   ```
   或直接运行一键编译安装脚本（需连接 `hdc` 设备）：
   ```bash
   ./tools/install.sh
   ```

---

## 📱 跨应用控制与自动化配置 (Cross-App Automation Setup)

若需要让 Swai 执行跨应用自动化操作（UI 树解析、模拟点击、系统级指令等），请开启系统「无线调试」以建立本地特权通道：

1. **开启开发者模式与无线调试**
   - 打开「**设置** → **系统** → **关于手机**」，连续点击「版本号」激活开发者选项。
   - 进入「**设置** → **系统** → **开发者选项**」，开启「**无线调试**」。
2. **连接本地调试服务**
   - 打开 Swai，从左侧拉出导航抽屉并点击「**开发者调试**」卡片（或进入「**Shell 终端**」）。
   - 应用会自动扫描本地无线调试端口，也可手动输入端口后点击连接。
3. **授予持久化调试权限**
   - 首次连接时，请在系统弹出的「**允许无线调试**」弹窗中勾选「**始终允许**」并确认。
4. **开始自动化协同**
   - 连接成功后，Swai 即可通过本机 `uid 2000` 通道安全调度系统自动化工具，实现跨应用任务执行。

---

## 📄 开源许可证 (License)

本项目遵循 [Apache 2.0 License](LICENSE) 开源协议。
