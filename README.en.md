# NodeBar

[简体中文](./README.md) · **English** · [Download](https://github.com/luxiaogen/NodeBar/releases/latest) · [Migration](./docs/switch-from-linkstatus.md "Migrate from LinkStatus (中文)")

Monitor Tailscale and remote NVIDIA GPUs from the macOS menu bar. Direct links leave the menu bar free for GPU readings. A branching arrow marks a relay and a red warning signals a link problem. Both monitors work independently.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@main/assets/readme/menu-preview-en-dark.png">
    <img src="https://cdn.jsdelivr.net/gh/luxiaogen/NodeBar@main/assets/readme/menu-preview-en.png" width="460" alt="NodeBar menu showing host A running at 99% GPU utilization and host B idle at 4%">
  </picture>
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

Starting with v1.2, NodeBar follows your system language. Choose English or Simplified Chinese in Preferences → Language.

- **Connection** — Sign in to Tailscale, then select automatic tracking or pin a peer under Preferences → Monitoring → Device to monitor. NodeBar also detects RustDesk sessions and relays. Open the menu to check latency, or enable **Show link latency in the menu bar** in Preferences → General.
- **GPU** — Check that you can run `nvidia-smi` over non-interactive SSH. Click **Add GPU Host…** and choose an alias from `~/.ssh/config` in the **SSH target** dropdown or enter `user@host`. Review the display name and save. Fresh installs have no preset hosts.
- **Pause** — Hiding GPU readings keeps sampling active. In Preferences → Monitoring, turn off **Monitor GPUs in the background** and save to stop sampling and reconnects.

## Training processes and notes

Open a host and check each GPU’s availability and free memory against your job’s needs. NodeBar reuses SSH to read NVIDIA process types on Linux. Only listed graphics and mixed processes count as desktop apps. Compute processes count even at zero utilization. Unattributed memory still counts toward load. If process data is unavailable, raw usage thresholds apply.

**Optional calibration** — With no training jobs running, open a GPU host and choose **Calibrate Desktop Memory…**. Review the highest of three desktop readings plus 128 MiB per GPU, select GPUs, apply and save. You can undo the last calibration and edit the desktop list under the threshold controls.

**Alerts and notes** — Three consecutive complete samples without a previously observed process confirm GPU release. A disconnect or missing inventory cannot confirm it. Enable Markdown notes in Alerts & Log to save runs to an existing folder or Obsidian vault. For exit codes, progress alerts and jobs shorter than the polling interval, see the [optional launcher](docs/training.md#english).

<details>
<summary>View menu examples and monitoring diagrams (Chinese)</summary>

A single host appears without a name. With multiple hosts, the menu bar shows the first two in configuration order. `+N` counts the remaining hosts. A red exclamation mark next to the count means one or more are offline or have sampling errors. The menu lists the first five hosts. Expand **More Hosts** to see the rest.

Toggle **Show host labels** under Preferences → General. Bars show GPU utilization by default or memory usage if selected. The entire bar turns orange at 90%. A question mark indicates Checking, Low load, or Confirming. Open a host for details. A red cross means offline and a red exclamation mark indicates a sampling error.

[Light and dark menu bars](./assets/readme/menubar-states.png) · [Running, idle, offline and error states](./assets/readme/menu-rows.png)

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

For bug reports use **Help & Diagnostics → Copy Redacted Diagnostics** to copy redacted diagnostics. Check screenshots and notes for host and script names before sharing.
