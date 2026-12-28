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

**In the v1.1 source build**, open a GPU host’s submenu to see up to five compute processes ranked by GPU memory, such as `train.py · 7.0 GB · 01:02:03`. Process queries reuse SSH and require `timeout` and `awk` on the host. Restricted `ps` access can limit names and runtimes. Missing details do not affect GPU load detection.

To save one Markdown note per run, enable **Save a note when an experiment ends** under Preferences → Alerts & Log, select an existing folder or Obsidian vault and save. This is off by default. Notes include the host alias, first observed start, confirmed end, elapsed time, peak total GPU memory and the short name of the process with the highest GPU memory use. Write failures only go to the log.

**Completion is inferred per host.** After a busy reading, every GPU must be idle for three consecutive complete samples. Disconnects, missing cards and failed samples reset the count. On shared hosts, check your training logs for the actual outcome.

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
