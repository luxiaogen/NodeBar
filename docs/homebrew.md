# Homebrew Cask

适用于 Apple Silicon 和 macOS 13 及以上。NodeBar 仓库同时提供[第三方 tap](https://docs.brew.sh/Taps)。[配方](../Casks/nodebar.rb)固定到已发布的版本和 SHA-256。已手动安装的用户请先退出应用，将原有 `/Applications/NodeBar.app` 移到备份目录，避免同名冲突。

Requires Apple Silicon and macOS 13 or later. The [cask](../Casks/nodebar.rb) in this repository pins a published release and its SHA-256. If you installed NodeBar manually, quit it and move the existing app out of Applications for safekeeping first.

## 安装 · Install

```bash
brew tap luxiaogen/nodebar https://github.com/luxiaogen/NodeBar.git
brew info --cask luxiaogen/nodebar/nodebar
brew install --cask luxiaogen/nodebar/nodebar
```

当前应用未经 Apple 公证。首次启动请参照[安装说明](../README.md#安装)。

The app is ad hoc signed and has no Apple notarization. See [first launch instructions](../README.en.md#install).

## 升级 · Upgrade

先退出 NodeBar。Quit NodeBar before upgrading.

```bash
brew update
brew upgrade --cask luxiaogen/nodebar/nodebar
```

## 卸载 · Uninstall

先在 NodeBar 中关闭开机自启并退出。以下操作保留设置和实验笔记。

Turn off launch at login in NodeBar, then quit. These commands preserve settings and experiment notes.

```bash
brew uninstall --cask luxiaogen/nodebar/nodebar
brew untap luxiaogen/nodebar
```

## 发布维护 · Release maintenance

发布新版后，从 GitHub Release 下载 `NodeBar-vX.Y.Z-arm64.zip` 和对应的 `.sha256`，在下载目录运行 `shasum -a 256 -c NodeBar-vX.Y.Z-arm64.zip.sha256`。校验通过后将配方里的 `version`（不带 `v`）与 `sha256` 一起更新。

After publishing, verify the downloaded release ZIP against the matching checksum file. Update the cask version (without the leading `v`) and SHA-256 together.
