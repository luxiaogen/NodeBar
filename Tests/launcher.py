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
    def test_log_evidence(self):
        with tempfile.TemporaryDirectory() as home, patch.dict(os.environ, HOME=home):
            log = Path(home) / "training.log"
            log.write_text("CUDA out of memory\n")
            for line, expected in [("app failed", 0), ("Traceback (most recent call last):", 2),
                                   ("torch.OutOfMemoryError: CUDA out of memory", 1)]:
                script = "import sys; open(sys.argv[1], 'a').write(sys.argv[2]); sys.exit(1)"
                with patch.object(Path, "read_text", side_effect=["demo", "10 (demo) " + "1 " * 20]):
                    self.assertEqual(launch(["--log", str(log), sys.executable, "-c", script, str(log), line]), 1)
                record, = Path(home).rglob("*.run")
                fields = record.read_text().split()
                self.assertTrue(all(word.isdigit() for word in fields))
                evidence = record.with_suffix(".reason")
                self.assertEqual(int(evidence.read_text()) if evidence.exists() else 0, expected)
                evidence.unlink(missing_ok=True)

    def test_status_file(self):
        with tempfile.TemporaryDirectory() as home, patch.dict(os.environ, HOME=home):
            status = Path(home) / "progress.txt"
            with patch.object(Path, "read_text", side_effect=["demo", "10 (demo) " + "1 " * 20]):
                result = launch(["--status", str(status), sys.executable, "-c",
                                 "import sys; open(sys.argv[1], 'w').write('recovered OOM')", str(status)])
            record, = Path(home).rglob("*.run")
            self.assertEqual(result, 0)
            self.assertFalse(record.with_suffix(".reason").exists())
            self.assertGreater(int(record.read_text().split()[5]), 0)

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
                _, _, start, end, code, beat = map(int, record.read_text().split()[:6])
                self.assertEqual(code, expected)
                self.assertGreaterEqual(end, start)
                self.assertEqual(bool(beat), heartbeat)


if __name__ == "__main__":
    unittest.main()
