# NodeBar

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="NodeBar 在 macOS 菜单栏中显示远程链路和 GPU 状态">
</p>

**NodeBar** 是一款原生 macOS 菜单栏工具。圆点表示远程链路，圆环表示各台主机的 GPU 负载。可以只看链路、只监控远程 GPU，或同时使用两者。

**NodeBar** shows Tailscale routes, RustDesk sessions and remote NVIDIA GPU activity in the macOS menu bar. GPU monitoring works independently over SSH. New installations start with no hosts. Build with `./build.sh` and open `build/NodeBar.app`.

## 安装

适用于 Apple Silicon Mac（arm64），需要 macOS 13 或更高版本。已经在用 LinkStatus 的用户，请先看[切换与回退指南](./docs/switch-from-linkstatus.md)，避免两个版本同时采样。

### 从 GitHub Releases 安装

1. 在 [NodeBar Releases](https://github.com/luxiaogen/NodeBar/releases) 选择版本，从同一条发布记录的 Assets 下载 `NodeBar-v1.0.0-arm64.zip` 和 `NodeBar-v1.0.0-arm64.zip.sha256`。其他版本请替换文件名中的版本号。若暂时没有发布附件，可按下节从源码构建。
2. 保留原始 ZIP，将两个文件放在同一目录。以下命令以「下载」文件夹为例。

   ```bash
   cd ~/Downloads
   shasum -a 256 -c NodeBar-v1.0.0-arm64.zip.sha256
   ```

3. 确认显示 `NodeBar-v1.0.0-arm64.zip: OK` 后，再解压 ZIP，将 `NodeBar.app` 拖入「应用程序」并从那里打开。校验失败请停止安装。校验值可以检查文件完整性，无法证明发布者身份。

**首次打开**　当前发布包使用本地临时签名，未经 Apple 公证。如果 macOS 因无法验证开发者而阻止打开，先核对下载来源和校验结果。确认信任此版本后，在尝试打开后的一小时内，进入「系统设置 → 隐私与安全性 → 安全性」，找到 NodeBar 并选择「仍要打开」，按提示确认。若系统提示恶意软件或文件已损坏，请停止安装。无需关闭系统安全保护。详见 [Apple 的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。

### 从源码构建

需要 Xcode Command Line Tools。在仓库根目录运行以下命令。

```bash
./build.sh
open build/NodeBar.app
```

首次运行会在菜单栏显示圆点。没有配置主机时，NodeBar 不会尝试 SSH 连接。

| 想看什么 | 需要准备什么 | 如何开始 |
| --- | --- | --- |
| Tailscale 直连或中转 | 已登录的 Tailscale 和可用的 CLI | 在「监控节点」里选择自动跟随或固定节点 |
| RustDesk 会话 | 本机安装 RustDesk | 使用 RustDesk 时打开 NodeBar 菜单查看会话 |
| 远程 NVIDIA GPU | 可免交互登录的 SSH 目标，远端可执行 `nvidia-smi` | 点击「添加机器…」，填写显示名和 SSH 目标并保存 |

未找到 Tailscale 时，GPU 监控仍可用。应用或命令安装在自定义位置时，可在「设置 → 偏好设置 → 程序位置」中指定。SSH 登录默认打开系统终端，也可选 kitty。

### 从 LinkStatus 迁移

在 NodeBar 的设置文件尚不存在时，程序优先复制旧目录中的 `设置.txt`，也支持读取更早的 `gpu-hosts.json`。首次启动图形界面时会迁移已有显示选项、自动探测开关和固定节点，跳过旧诊断记录。旧应用、旧设置和旧登录项均保留。

切换时先退出旧版，再启动新版。详细步骤见[关闭旧自启、验证新版和回退](./docs/switch-from-linkstatus.md)。

## 菜单栏与通知

<p align="center">
  <img src="./assets/readme/menubar-states.png" width="440" alt="浅色和深色菜单栏中的直连、待机、中转、离线、异常以及显存显示示例">
</p>

上图使用虚构的主机 A 和 B。默认圆环显示每台主机中利用率最高的卡。选择显存模式时，圆环显示整机显存占比，数字显示整机显存用量。

<p align="center">
  <img src="./assets/readme/menu-rows.png" width="470" alt="运行中、空闲、SSH 离线和采样异常的示例菜单行">
</p>

- 关闭「菜单栏显示 → 显示 GPU」只隐藏圆环，采样和通知继续。
- 关闭「启用 GPU 后台监控」会停止 SSH 采样和重连，保留主机配置。唤醒和手动刷新不会解除暂停。
- 只想暂停一台机器时，在「偏好设置 → GPU 机器」中取消该机器的「启用监控」。
- 「通知」菜单可分别开关实验结束、主机离线或恢复、链路转为中转提醒。系统通知需要以应用形式运行并获得通知权限。

## 怎样判断 GPU 空闲

<img src="./assets/readme/gpu-judgment.svg" width="100%" alt="每张卡分别比较利用率和显存阈值，负载消失后连续三帧空闲才确认结束">

默认按每张卡判断。任意一张卡利用率达到 30% 或显存用量达到 3 GB，整机显示运行中。所有卡的利用率均不超过 10% 且每张卡显存均不超过 2 GB，才算一次空闲采样。阈值之间保留滞回区间。

初次采样允许直接显示空闲。运行过后，需要连续三次完整的空闲采样才会确认结束。SSH 离线、采样失败、缺少此前见过的卡或出现重复卡号时，空闲计数会重置。恢复后的第一帧空闲不会触发结束通知。

**实验结束提醒依据整机负载推断。** 在多人共用的服务器上，其他任务可能持续占用 GPU。请结合任务日志判断自己的训练是否成功完成。

## 链路与缓存

<img src="./assets/readme/link-probing.svg" width="100%" alt="读取本机状态，必要时使用 Tailscale ping 复核，优先识别 RustDesk 中继">

默认每两秒读取一次 `tailscale status --json` 并检查本机 RustDesk 连接。自动跟随模式下，没有活动会话或明显流量时不主动 ping。固定节点按活跃目标处理，手动检测和唤醒会触发复核。RustDesk 中继优先于底层 Tailscale 路径。

找不到 CLI、查询失败、查询成功但没有节点、节点存在但链路空闲会分别提示。查询失败时只保留上次在线数量和时间供参考。成功返回空列表会清除历史，旧节点不会被当成当前在线目标。

## 设置与隐私

设置文件位于 `~/Library/Application Support/NodeBar/设置.txt`，可在菜单中打开。手动保存后约两秒内生效。通过偏好窗口保存会重新生成说明注释。

```ini
[GPU 监控]
启用监控 = 开
保持连接 = 开
采样间隔 = 30
空闲采样间隔 = 120

[机器：A]
SSH 目标 = gpu-example
启用 = 开
忙碌利用率 = 30
空闲利用率 = 10
忙碌显存 = 3
空闲显存 = 2
```

把 `gpu-example` 换成自己的 SSH 别名或 `用户@主机`，端口和密钥在 `~/.ssh/config` 中设置。请先在终端核对主机并完成免交互登录。仅使用可信设置文件，其中的命令路径用于实际执行程序。

默认每台启用的机器维持一条 SSH 连接，远端运行 `nvidia-smi -l`。关闭「保持连接」后改为每次采样单独连接。链路待机不影响 GPU 采样。

提交问题时优先使用「设置 → 复制诊断信息（已脱敏）」。诊断只包含版本、状态类别、匿名主机序号和计数等信息。**本地命令行输出和实际菜单可能含有主机名、IP、路径或错误详情**，分享前请检查。

## 开发与验证

```bash
./scripts/check_sensitive.sh
./Tests/run.sh
./build.sh
build/NodeBar.app/Contents/MacOS/NodeBar --title-preview
```

每次 push 和 pull request 都会触发 [macOS CI](./.github/workflows/ci.yml)。基础扫描检查 Git 暂存快照中常见的配置文件、密钥、个人目录和节点地址。发布前仍需人工复核截图和其他二进制资源。

### 生成 Release 附件

```bash
./scripts/package_release.sh v1.0.0
```

脚本会重新构建应用、检查签名和 arm64 架构，并输出 `dist/NodeBar-v1.0.0-arm64.zip` 和同名的 `.zip.sha256` 文件。版本取自应用的 `CFBundleShortVersionString`，省略参数时自动使用该版本，传入的版本与应用不一致时会报错。脚本仅生成本地文件，不安装应用、不打标签、不上传。

### 离线测试与本机诊断

测试使用临时用户目录、模拟 SSH 和 Tailscale 命令，覆盖配置迁移、单卡和多卡判定、通知、采样暂停和链路历史。无需访问真实服务器。

| 命令行参数 | 作用 |
| --- | --- |
| `--title-preview` | 使用虚构数据渲染菜单栏及菜单行，输出到 `/tmp/nodebar-*-preview.png` |
| `--prefs-preview` | 渲染偏好设置各页，使用当前配置 |
| `--config` | 打印配置、解析问题和往返检查 |
| `--selftest` | 读取本机连接并主动探测在线 Tailscale 节点 |
| `--gpu` | 对已启用且未暂停的主机执行一次 SSH 采样并演练判定规则 |
| `--watch 30` | 按当前配置进行 30 秒链路和 GPU 观测 |
| `--diag`、`--trace` | 排查状态栏位置与可见性 |

应用源码在 `Sources/`，构建使用 `Resources/AppIcon.icns`。如需重新生成图标，可安装 Pillow 并运行 `python3 tools/make_icon.py`。

## 许可证

[MIT](./LICENSE)
