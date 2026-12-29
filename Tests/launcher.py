"""Exercise the actual launcher with local child processes and fake Linux procfs."""
import os
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

launch = runpy.run_path("scripts/nodebar-run")["main"]


class LauncherTests(unittest.TestCase):
    def test_outcomes(self):
        with tempfile.TemporaryDirectory() as home, patch.dict(os.environ, HOME=home):
            for command, expected, heartbeat in [
                ([sys.executable, "-c", "pass"], 0, False),
                ([sys.executable, "-c", "raise SystemExit(12)"], 12, False),
                ([sys.executable, "-c", "import os,signal; os.kill(os.getpid(),signal.SIGTERM)"], 143, False),
                (["--heartbeat", sys.executable, "-c",
                  "import os; os.utime(os.environ['NODEBAR_HEARTBEAT'])"], 0, True),
            ]:
                with patch.object(Path, "read_text", side_effect=["demo", "10 (demo) " + "1 " * 20]):
                    self.assertEqual(launch(command), expected)
                record, = Path(home).rglob("*.run")
                _, _, start, end, code, beat = map(int, record.read_text().split())
                self.assertEqual(code, expected)
                self.assertGreaterEqual(end, start)
                self.assertEqual(bool(beat), heartbeat)


if __name__ == "__main__":
    unittest.main()
