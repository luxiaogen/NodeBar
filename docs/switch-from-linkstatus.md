# 从 LinkStatus 切换到 NodeBar

适用于旧版安装在 `/Applications/LinkStatus.app`、通过应用菜单管理开机自启的用户。切换只涉及本机监控程序。请保留旧应用和两份配置，直到新版通过验收。整个过程无需管理员命令。

## 1. 先备份，再试用

1. 在访达按 ⇧⌘G，进入 `~/Library/Application Support/`。将 `LinkStatus` 文件夹复制到自己的本地备份目录。如已有 `NodeBar` 文件夹，也单独备份。备份包含私人主机信息，请勿放入仓库。
2. 记下旧版「设置 → 开机自动启动」的勾选状态。若 `~/Library/LaunchAgents/com.luxiaogen.linkstatus.plist` 存在，将它也复制到备份目录。此时先保留原来的登录项。
3. 按 [README 的安装说明](../README.md#安装)校验下载文件，将新版放入 `/Applications/NodeBar.app`。从源码构建时，复制 `build/NodeBar.app` 到「应用程序」。如果已经有同名应用，先退出并单独备份该版本。
4. 退出 LinkStatus，确认「活动监视器」中没有它的进程，再从「应用程序」打开 NodeBar。试用期间保持新版自启关闭，避免两个版本同时启动。若需重启 Mac，旧登录项仍会生效。
5. 检查主机、阈值、固定节点、链路状态和 GPU 采样，并从「偏好设置 → 通知与归档」发一条测试通知。首次迁移只在新版配置不存在时复制旧设置。若已试用过 NodeBar，需核对两边后来各自的改动。

试用未通过时，退出 NodeBar，重新打开旧版即可。只有决定正式切换后才执行下一节。

## 2. 确认切换

1. 退出试用的 NodeBar，打开 LinkStatus。如果旧版「设置 → 开机自动启动」已勾选，取消勾选，然后退出旧版。确认旧进程已消失，旧登录项文件已从 `~/Library/LaunchAgents/` 移除。若关闭自启时应用自行退出但文件仍在，将该文件移到备份目录，保留原备份。
2. 如果曾在「系统设置 → 通用 → 登录项」手动添加过 LinkStatus，也移除该条目。保留 `/Applications/LinkStatus.app` 和旧设置。
3. 从 `/Applications/NodeBar.app` 打开新版，勾选「偏好设置 → 常规 → 登录时自动启动」。登录项会记录当时的可执行文件路径，请勿从下载、构建目录或磁盘映像启用。无需再手动添加系统登录项。
4. 在终端执行以下只读检查，预期输出为 `/Applications/NodeBar.app/Contents/MacOS/NodeBar`。如果路径错误，先关闭新版自启，退出所有 NodeBar 实例，再从正确位置重新启用。

   ```bash
   plutil -extract ProgramArguments.0 raw -o - ~/Library/LaunchAgents/com.luxiaogen.nodebar.plist
   ```

5. 启用登录项可能立即启动另一实例。保存其他工作后，在方便时注销并重新登录，取消勾选重新打开窗口。用「活动监视器」确认只有一个 NodeBar、没有 LinkStatus，再确认采样和通知正常。

## 3. 回退到旧版

1. 在 NodeBar 取消「偏好设置 → 常规 → 登录时自动启动」，退出全部 NodeBar 实例。若新版登录项文件仍在，将 `com.luxiaogen.nodebar.plist` 移出 `~/Library/LaunchAgents/` 并备份。
2. 打开 `/Applications/LinkStatus.app`，检查原设置。只有旧设置确实被改动时才需要在退出应用后从备份恢复。新版配置单独保留，后续可再次试用。
3. 恢复旧版原来的自启状态。若原来通过应用启用，在菜单里重新勾选即可。若原来使用自定义登录项，则只恢复原来的那一种方式，避免重复启动。
4. 下次登录后确认只有预期的旧版实例在运行，且设备与通知符合原设置。
