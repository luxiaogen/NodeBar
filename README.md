# NodeBar

**简体中文** · [English](./README.en.md) · [下载](https://github.com/luxiaogen/NodeBar/releases/latest) · [迁移指南](./docs/switch-from-linkstatus.md "从 LinkStatus 迁移")

在 macOS 菜单栏查看 Tailscale 链路和远程 NVIDIA GPU 负载。直连时默认只显示 GPU 读数和进度条。分支箭头表示中转，红色警示表示链路异常。两项监控可独立使用。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@main/assets/readme/menu-preview-zh-dark.png">
    <img src="https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@main/assets/readme/menu-preview-zh.png" width="460" alt="NodeBar 单行 GPU 菜单栏和下拉菜单，主机 A 运行中（GPU 99%），主机 B 空闲（GPU 4%）">
  </picture>
</p>

## 安装

也可以使用 [Homebrew Cask 安装与升级](./docs/homebrew.md)。

适用于 **Apple Silicon · macOS 13+**。从 [Releases](https://github.com/luxiaogen/NodeBar/releases/latest) 下载同一版本的 arm64 ZIP 和 `.sha256` 文件，在下载目录校验。以下以 v1.0.0 为例。

```bash
cd ~/Downloads
shasum -a 256 -c \
  NodeBar-v1.0.0-arm64.zip.sha256
```

显示 `OK` 后解压，把 `NodeBar.app` 拖到「应用程序」。当前版本采用临时签名，未经 Apple 公证。若 macOS 无法验证开发者，确认来源可信后，按 [Apple 说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)在「系统设置 → 隐私与安全性」选择「仍要打开」。遇到损坏或恶意软件警告请停止安装。

## 开始监控

- **链路**　登录 Tailscale，在「偏好设置 → 监控设置 → 监控设备」选择自动跟随或固定节点。支持识别 RustDesk 会话和中继。点开菜单可查看延迟。要常驻显示，在「偏好设置 → 常规」中打开「在菜单栏显示链路延迟」。
- **GPU**　先确认能通过 SSH 免交互运行远端 `nvidia-smi`。点「添加 GPU 机器…」，从「SSH 目标」下拉列表选择 `~/.ssh/config` 中的别名，也可直接输入 `user@host`。确认显示名后保存。全新安装不预设主机。
- **暂停**　隐藏 GPU 读数仍会采样。要停止 SSH 采样和重连，请在「偏好设置 → 监控设置」关闭「启用 GPU 后台监控」并保存。

## 训练进程与归档

展开主机，先看每张卡是否「可开训」，再核对可用显存是否够用。NodeBar 复用 SSH，在 Linux 上读取 NVIDIA 进程类型。只扣除名单里的图形和混合进程。纯计算进程即使利用率为零也算忙。未分配给进程的显存仍会计入判定，桌面与计算两列之和可能小于总占用。进程查询失败时显示「无法确认进程」，改用原始利用率和显存阈值。

**可选校准**　确认没有训练任务，在「GPU 机器」选择主机并点「校准桌面显存…」。检查三次，按卡预览桌面峰值加 128 MiB，勾选后应用并保存。可撤销上次校准。展开「调整运行和空闲条件」可编辑桌面进程名单。

**提醒与归档**　同一进程连续三次从完整采样中消失，提示已释放 GPU。掉线或进程数据缺失不算结束。可在「通知与归档」开启 Markdown 记录，保存到已有目录或 Obsidian。要了解退出码、检测进度停滞或捕捉两次采样之间的短任务，见[可选训练启动脚本](docs/training.md)。

<details>
<summary>查看菜单示例、链路检测和 GPU 逐卡判定图</summary>

单台主机自动隐藏名称。多台时，菜单栏按配置顺序显示前两台，`+N` 表示其余台数。旁边的红色感叹号表示折叠的主机中有离线或采样异常。下拉菜单直接列出前 5 台，其余主机可在「其余 N 台机器」中展开。

「偏好设置 → 常规」可以切换「显示主机标签」。进度条默认显示利用率，也可切换为显存占比。达到 90% 时整条变橙。问号对应「检测中」「低负载」或「确认中」，展开主机可查看原因。红色叉号表示离线，红色感叹号表示采样异常。

[浅色与深色菜单栏](./assets/readme/menubar-states.png) · [GPU 运行、空闲、离线和异常状态](./assets/readme/menu-rows.png)

[![Tailscale 链路检测和 RustDesk 中继判定](https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@v1.1.0/assets/readme/link-probing.svg)](./assets/readme/link-probing.svg)

[![GPU 逐卡阈值和连续三次空闲确认示例](https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@v1.1.0/assets/readme/gpu-judgment.svg)](./assets/readme/gpu-judgment.svg)

</details>

## 从源码构建

安装 Xcode Command Line Tools 后，在仓库根目录运行以下命令。

```bash
./Tests/run.sh
./build.sh
open build/NodeBar.app
```

[CI](./.github/workflows/ci.yml) · [隐私扫描](./scripts/check_sensitive.sh) · [打包脚本](./scripts/package_release.sh) · [MIT](./LICENSE)

反馈问题时请使用「帮助与诊断 → 复制诊断信息（已脱敏）」。分享截图或笔记前请检查主机名和脚本名。
