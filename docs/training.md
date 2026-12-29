# 训练结果与进度提醒

默认监控无需安装远端服务。远端需要 NVIDIA 驱动、Linux /proc、awk、ps 和 timeout。NodeBar 在同一 SSH 连接中读取进程类型和短名。每张卡按 UUID 识别，任务按远端启动标识、PID 和进程启动时间识别。跨卡进程只提示一次。重启 NodeBar 后从本地记录恢复首次观测时间和峰值，重新计数。GPU 释放无法证明训练成功。

若需要退出码，把 [nodebar-run](../scripts/nodebar-run) 放到训练机器，用与 NodeBar SSH 相同的 Linux 账号运行。需要 Python 3.8 或更高版本。请让训练命令在前台运行，避免启动后台任务后立刻退出。

```sh
python3 nodebar-run python3 train.py
```

打开 NodeBar 的实验结束通知。收到启动脚本的退出记录后，NodeBar 报告正常退出或非零退出码。多进程训练使用最外层启动命令的退出码。如果脚本本身被强杀或远端重启，可能没有退出记录。

如需检测停滞，用 `python3 nodebar-run --heartbeat python3 train.py`。在训练循环中，每次实际完成一个训练步骤或一批步骤后更新进度文件。

```python
import os
from pathlib import Path

if path := os.getenv("NODEBAR_HEARTBEAT"):
    Path(path).touch()
```

从启动或上次进度更新起满 15 分钟未更新，下一次有效采样会提醒一次。进度恢复后可再次提醒。不要对正常单步耗时超过 15 分钟的作业开启此选项。提醒只说明进度没有更新，不会停止训练。

脚本将时间、进程标识和退出码写入远端 `~/.local/state/nodebar/runs/`，只在下次启动任务时清理超过 7 天的旧记录。NodeBar 读取当前系统启动期间最近 7 天的退出记录。Mac 上的 `~/Library/Application Support/NodeBar/runs-*.json` 保存恢复和去重所需的数据，包含进程短名，不保存完整命令行。采样间隔决定提醒延迟。未使用脚本的短任务可能在两次采样之间完成。

## English

The default SSH monitor uses NVIDIA process data, Linux /proc, awk, ps and timeout. It can confirm GPU release after three complete samples. A release alone cannot establish the training outcome. NodeBar restores active runs from local state after an app restart.

For explicit results, copy [nodebar-run](../scripts/nodebar-run) to the Linux machine and run `python3 nodebar-run python3 train.py` under the SSH account with Python 3.8+. Keep the training command in the foreground. Enable experiment alerts. The launcher reports the outer command’s exit code, including for short jobs. A killed launcher or host reboot can leave no exit record.

For progress alerts, add `--heartbeat` before the training command and use the Python snippet above after actual progress. A 15-minute gap triggers one alert at the next valid sample. Progress rearms it. Long steps can trigger this alert. NodeBar never stops the job.

The launcher writes numeric records under `~/.local/state/nodebar/runs/` and prunes records older than seven days on the next launch. NodeBar looks for recent results from the current boot. Local recovery files in `~/Library/Application Support/NodeBar/` contain short process names and no full command lines.
