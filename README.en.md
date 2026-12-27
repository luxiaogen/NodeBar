# NodeBar

[简体中文](./README.md) · **English**　|　[Download](https://github.com/luxiaogen/NodeBar/releases/latest) · [Migrate from LinkStatus (中文)](./docs/switch-from-linkstatus.md)

Monitor remote connections and NVIDIA GPU activity from the macOS menu bar. The **dot** shows whether Tailscale is direct or relayed. Each **ring** shows one host’s GPU load. Either monitor works on its own.

<p align="center">
  <a href="./assets/readme/menubar-states.png"><img src="https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@v1.1.0/assets/readme/menubar-states.png" width="264" align="middle" alt="Menu bar showing a 12 ms direct connection and two GPUs at 99% and 4% utilization"></a>
  <a href="./assets/readme/menu-rows.png"><img src="https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@v1.1.0/assets/readme/menu-rows.png" width="429" align="middle" alt="GPU menu showing running, idle, offline and failed samples"></a>
</p>

## Install

You can also [install and update with Homebrew Cask](./docs/homebrew.md).

**Apple Silicon · macOS 13+**. Download the arm64 ZIP and matching `.sha256` file from [Releases](https://github.com/luxiaogen/NodeBar/releases/latest). Verify them in your download folder, replacing v1.0.0 with the downloaded version.

```bash
cd ~/Downloads
shasum -a 256 -c \
  NodeBar-v1.0.0-arm64.zip.sha256
```

After you see `OK`, unzip and move `NodeBar.app` to Applications. The app is ad hoc signed and has no Apple notarization. If macOS cannot verify the developer and you trust the download, follow [Apple’s instructions](https://support.apple.com/guide/mac-help/mh40616/mac) to select **Open Anyway** in System Settings → Privacy & Security. Stop if macOS reports malware or damage.

## Start monitoring

Starting with v1.2, NodeBar follows your system language. Choose English or Simplified Chinese in Preferences → Language. The Chinese labels below also apply to v1.1.

- **Connection** — Sign in to Tailscale, then select automatic tracking or pin a peer under 监控节点. NodeBar also detects RustDesk sessions and relays.
- **GPU** — Check that you can run `nvidia-smi` over non-interactive SSH. Click 添加机器… and enter a display name and SSH alias. Fresh installs have no preset hosts.
- **Pause** — Hiding a ring keeps sampling active. Turn off 启用 GPU 后台监控 to stop GPU sampling and reconnects.

## Training processes and notes

**In the v1.1 source build**, open a GPU host’s submenu to see up to five compute processes ranked by GPU memory, such as `train.py · 7.0 GB · 01:02:03`. Process queries reuse SSH and require `timeout` and `awk` on the host. Restricted `ps` access can limit names and runtimes. Missing details do not affect GPU load detection.

To save one Markdown note per run, enable 实验结束自动归档 under 偏好设置 → 通知与归档, select an existing folder or Obsidian vault and save. This is off by default. Notes include the host alias, first observed start, confirmed end, elapsed time, peak total GPU memory and the short name of the process with the highest GPU memory use. Write failures only go to the log.

**Completion is inferred per host.** After a busy reading, every GPU must be idle for three consecutive complete samples. Disconnects, missing cards and failed samples reset the count. On shared hosts, check your training logs for the actual outcome.

<details>
<summary>View connection and per-GPU monitoring diagrams (Chinese)</summary>

[![Tailscale connection checks and RustDesk relay detection](https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@v1.1.0/assets/readme/link-probing.svg)](./assets/readme/link-probing.svg)

[![Per-GPU thresholds and three consecutive idle samples](https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@v1.1.0/assets/readme/gpu-judgment.svg)](./assets/readme/gpu-judgment.svg)

</details>

## Build from source

With Xcode Command Line Tools installed, run these commands from the repository root.

```bash
./Tests/run.sh
./build.sh
open build/NodeBar.app
```

[CI](./.github/workflows/ci.yml) · [Privacy scan](./scripts/check_sensitive.sh) · [Packaging](./scripts/package_release.sh) · [MIT](./LICENSE)

For bug reports use 设置 → 复制诊断信息（已脱敏） to copy redacted diagnostics. Check screenshots and notes for host and script names before sharing.
