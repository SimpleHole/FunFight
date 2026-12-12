from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "motion"))
from import_video import Progress
from video_stream import Cancelled, Decoder, PipeProcess, cpu_ticks, probe


@unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "FFmpeg is required")
class DecoderTest(unittest.TestCase):
    def encode(self, root, options):
        path = root / "clip.mkv"
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
                        "color=c=red:s=48x32:r=4", *options, "-c:v", "ffv1", str(path)], check=True)
        return path

    def test_variable_timestamps_and_short_video(self):
        with tempfile.TemporaryDirectory() as folder:
            clip = self.encode(Path(folder), ["-t", "1.8", "-vf", "setpts=N*N*0.25/TB", "-fps_mode", "vfr"])
            with Decoder(clip, lambda: None) as decoder:
                frames = [(t, w, h, len(data)) for t, w, h, data in decoder.frames()]
            self.assertEqual([frame[0] for frame in frames], [0, .25, 1.0])
            self.assertEqual(frames[0][1:], (48, 32, 48 * 32 * 3))

    def test_long_video_streams_prefix_and_can_stop(self):
        with tempfile.TemporaryDirectory() as folder:
            clip = self.encode(Path(folder), ["-t", "130"])
            _, duration = probe(clip, lambda: None)
            self.assertGreater(duration, 120)
            with Decoder(clip, lambda: None) as decoder:
                iterator = decoder.frames()
                self.assertEqual(next(iterator)[0], 0)
                self.assertEqual(next(iterator)[0], .25)
            self.assertIsNotNone(decoder.pipe.process.returncode)

    def test_corrupt_video_fails_and_next_probe_recovers(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            invalid = root / "invalid.mov"
            invalid.write_bytes(b"not video")
            with self.assertRaisesRegex(RuntimeError, "ffprobe"):
                probe(invalid, lambda: None)
            valid = self.encode(root, ["-t", "1"])
            self.assertGreaterEqual(probe(valid, lambda: None)[1], 1)


class WorkerTest(unittest.TestCase):
    def test_manual_cancel_reaps_native_process(self):
        def check():
            if time.monotonic() >= end:
                raise Cancelled()
        end = time.monotonic() + .3
        with self.assertRaises(Cancelled):
            with PipeProcess([sys.executable, "-c", "import time; time.sleep(10)"], check) as pipe:
                pipe.line()
        self.assertIsNotNone(pipe.process.returncode)

    def test_native_crash_reports_error_and_next_process_can_run(self):
        script = "import sys; print('native failure', file=sys.stderr); sys.exit(9)"
        with self.assertRaisesRegex(RuntimeError, "native failure"):
            with PipeProcess([sys.executable, "-c", script], lambda: None) as failing:
                self.assertEqual(failing.line(), b"")
                failing.require_exit()
        with PipeProcess([sys.executable, "-c", "print('READY')"], lambda: None) as working:
            self.assertEqual(working.line().strip(), b"READY")
            working.require_exit()

    @unittest.skipUnless(cpu_ticks(os.getpid()) is not None, "CPU accounting required")
    def test_idle_watchdog_and_no_deadline_for_busy_worker(self):
        with patch("video_stream.SETTINGS", {"idle_process_seconds": .2}):
            with self.assertRaisesRegex(RuntimeError, "перестал отвечать"):
                with PipeProcess([sys.executable, "-c", "import time; time.sleep(10)"], lambda: None) as idle:
                    idle.cpu_time = cpu_ticks(idle.process.pid)
                    time.sleep(.3)
                    idle.cpu_time = cpu_ticks(idle.process.pid)
                    idle.last_sample -= 5
                    idle._check_liveness()
            command = "import time; end=time.monotonic()+1;\nwhile time.monotonic()<end: pass\nprint('READY')"
            with PipeProcess([sys.executable, "-c", command], lambda: None) as active:
                active.cpu_time = cpu_ticks(active.process.pid)
                time.sleep(.4)
                active.last_sample -= 5
                active._check_liveness()
                self.assertEqual(active.line().strip(), b"READY")

    def test_progress_reports_observed_frames_and_never_claims_preview_ready(self):
        with tempfile.TemporaryDirectory() as folder:
            progress = Progress(Path(folder))
            progress.update(0, 0)
            progress.frames, progress.total = 22, 4100
            progress.update(4, 50)
            progress.update(5, 22)
            self.assertEqual(progress.percent, 50)
            progress.update(8, 100, terminal="preview")
            self.assertEqual(progress.percent, 99)
            self.assertIn('"frames": 22', progress.file.read_text())


if __name__ == "__main__":
    unittest.main()
