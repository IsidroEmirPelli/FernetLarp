import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import frame_report


class FrameTests(unittest.TestCase):
    def test_batch_samples_belong_to_the_following_window_only(self):
        def summary(n):
            return [
                f"2026-01-01T00:00:{n:02d}Z times between presents over 20 frames: median 41, 95th percentile 60, longest 75",
                "20 fps, 50 ms/frame, 111 draws/frame; dropped per frame: 0",
            ]

        def batch(n):
            return f"combined copy batch per frame: {n}.0 input ranges, CPU gathering 0.100 ms, planning through signal 0.{n}00 ms"

        lines = [batch(9), *summary(5), batch(2), batch(4), *summary(10),
                 "combined copy batch per frame: incomplete", *summary(15), batch(8)]
        rows = list(frame_report.windows(lines, frame_report.timestamp("2026-01-01T00:00:10Z")))
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]["batch_samples"], 2)
        self.assertEqual(rows[0]["batch_inputs"], 3)
        self.assertAlmostEqual(rows[0]["batch_send_ms"], 0.3)
        self.assertNotIn("batch_inputs", rows[1])
        result = frame_report.summarize(rows)
        self.assertEqual(result["coverage"]["batch_send_ms"], 1)
        self.assertEqual(result["batch_gather_ms"], 0.1)

    def test_p99_is_optional_and_compute_is_separate(self):
        rows = list(frame_report.windows([
            "2026-01-01T00:00:00Z times between presents over 20 frames: median 41, 95th percentile 60, 99th 94.5, longest 120",
            "20 fps, 50 ms/frame, 111 draws/frame; dropped per frame: 0",
            "card's time by what ran, per frame over 20 frames: graphics queue 21 ms in 3 kinds, compute queue 8.1 ms",
            "2026-01-01T00:00:05Z times between presents over 20 frames: median 44, 95th percentile 58, longest 125",
            "20 fps, 50 ms/frame, 112 draws/frame; dropped per frame: 0",
        ]))
        summary = frame_report.summarize(rows)
        self.assertEqual(summary["median_window_p99"], 94.5)
        self.assertEqual(summary["windows_with_p99"], 1)
        self.assertIsNone(rows[1]["p99"])
        self.assertEqual(summary["gpu"], 21)
        self.assertEqual(summary["compute_ms"], 8.1)

    def test_weight_time_by_frames_and_keep_missing_zones_unknown(self):
        lines = [
            "2026-01-01T00:00:00Z times between presents over 10 frames: median 90, 95th percentile 120, longest 150",
            "10 fps, 100 ms/frame, 10 draws/frame; dropped per frame: 0",
            "card's time by what ran, per frame over 10 frames: graphics queue 23 ms",
            "2026-01-01T00:00:01Z times between presents over 30 frames: median 48, 95th percentile 60, longest 80",
            "20 fps, 50 ms/frame, 12 draws/frame; dropped per frame: 0",
            "card's time by what ran, per frame over 29 frames: graphics queue 40 ms",
            "2026-01-01T00:00:02Z times between presents over 2 frames: median 1, 95th percentile 2, longest 2",
        ]
        result = frame_report.summarize(list(frame_report.windows(lines)))
        self.assertEqual(result["frames"], 40)
        self.assertEqual(result["fps"], 16)
        self.assertEqual(result["median_window_p95"], 90)
        self.assertEqual(result["worst"], 150)
        self.assertEqual(result["gpu"], 23)
        self.assertEqual(result["coverage"]["gpu"], 1)
        self.assertIsNone(result["bvh"])
        self.assertEqual(result["dropped"], 0)

    def test_color_missing_and_mismatched_windows(self):
        header = "times between presents over 3 frames: median 22, 95th percentile 23, longest 24"
        lines = [
            "\x1b[2m2026-01-01T00:00:01Z\x1b[0m " + header,
            "40 fps, 25 ms/frame, 100 draws/frame; dropped per frame: 1",
            "card's time by what ran, per frame over 2 frames: graphics queue 21 ms",
            "2026-01-01T00:00:02Z " + header,
            "2026-01-01T00:00:03Z times between presents over 0 frames:",
        ]
        rows = list(frame_report.windows(lines))
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["utc"], "2026-01-01T00:00:01Z")
        self.assertIsNone(frame_report.summarize(rows)["gpu"])
        with self.assertRaises(ValueError):
            frame_report.summarize([])

    def test_offsets_midnight_fraction_and_exclusive_end(self):
        lines = []
        for stamp in [
            "2025-12-31T23:59:59.999999Z",
            "2025-12-31T21:00:00-03:00",
            "2026-01-01T05:30:00.249999+05:30",
            "2026-01-01T00:00:00.250Z",
        ]:
            lines.extend([
                stamp + " times between presents over 2 frames: median 1, 95th percentile 2, longest 2",
                "20 fps, 50 ms/frame, 12 draws/frame; dropped per frame: 0",
            ])
        start = frame_report.timestamp("2026-01-01T01:00:00+01:00")
        end = frame_report.timestamp("2025-12-31T21:00:00.25-03:00")
        rows = list(frame_report.windows(lines, start, end))
        self.assertEqual([r["utc"] for r in rows], [
            "2026-01-01T00:00:00Z", "2026-01-01T00:00:00.249999Z",
        ])
        self.assertEqual(frame_report.summarize(rows)["end"], rows[-1]["utc"])

    def test_reject_bad_log_timestamp(self):
        for stamp in ["2026-01-01T00:00:00", "bad", "2026-01-01T00:00:00+03:60"]:
            line = stamp + " times between presents over 2 frames: median 1, 95th percentile 2, longest 2"
            with self.subTest(stamp=stamp), self.assertRaisesRegex(ValueError, "line 1"):
                list(frame_report.windows([line]))

    def test_cli_preserves_dotted_output_stems(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            log = root / "run.log"
            log.write_text(
                "2026-01-01T00:00:01Z times between presents over 2 frames: "
                "median 10, 95th percentile 12, longest 15\n"
                "100 fps, 10 ms/frame, 8 draws/frame; dropped per frame: 0\n",
                encoding="utf-8",
            )
            args = [sys.executable, frame_report.__file__, log,
                    "2026-01-01T00:00:00Z", "2026-01-01T00:01:00Z"]
            for stem in ("build-1.2.1", "build-1.2.2"):
                subprocess.run([*args, root / stem], check=True, capture_output=True)
                for ext in (".csv", ".json"):
                    self.assertTrue((root / (stem + ext)).is_file())
            repeat = subprocess.run([*args, root / stem], capture_output=True, text=True)
            self.assertEqual(repeat.returncode, 2)
            self.assertIn("Choose a new output name", repeat.stderr)

    def test_cli_rejects_invalid_intervals_before_writing(self):
        start = "2026-01-01T00:00:00Z"
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "run.log"
            log.write_text("", encoding="utf-8")
            for end, message in [
                ("2026-01-01T01:00:00", "timestamp"),
                ("2026-02-30T01:00:00Z", "timestamp"),
                ("2026-01-01T01:00:00+01:00", "earlier"),
                ("2026-01-01T01:00:00+02:00", "earlier"),
            ]:
                with self.subTest(end=end):
                    result = subprocess.run(
                        [sys.executable, frame_report.__file__, log, start, end, Path(folder) / "out"],
                        capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 2)
                    self.assertIn(message, result.stderr)
            self.assertEqual(list(Path(folder).iterdir()), [log])

    def test_card_memory_is_recorded_and_peak_usage_is_reported(self):
        lines = [
            "2026-01-01T00:00:00Z times between presents over 60 frames: median 16, 95th percentile 20, longest 24",
            "60 fps, 16.7 ms/frame, 4000 draws/frame; dropped per frame: 0",
            "card memory, the system's count: the card's own in use 4096 MB of a budget of 8192 MB, the PC's shared with the card in use 512 MB of 16384 MB",
            "2026-01-01T00:00:02Z times between presents over 60 frames: median 17, 95th percentile 21, longest 25",
            "59 fps, 16.9 ms/frame, 4100 draws/frame; dropped per frame: 0",
            "card memory, the system's count: the card's own in use 7168 MB of a budget of 8192 MB, the PC's shared with the card in use 1024 MB of 16384 MB",
            "2026-01-01T00:00:04Z times between presents over 60 frames: median 18, 95th percentile 22, longest 26",
            "58 fps, 17.2 ms/frame, 4200 draws/frame; dropped per frame: 0",
        ]
        rows = list(frame_report.windows(lines))
        self.assertEqual(len(rows), 3)
        self.assertEqual(rows[0]["vram_used_mb"], 4096)
        self.assertEqual(rows[1]["shared_used_mb"], 1024)
        self.assertNotIn("vram_used_mb", rows[2])

        result = frame_report.summarize(rows)
        self.assertEqual(result["peak_vram_used_mb"], 7168)
        self.assertEqual(result["peak_vram_budget_percent"], 87.5)
        self.assertEqual(result["peak_shared_used_mb"], 1024)
        self.assertEqual(result["peak_shared_budget_percent"], 6.25)
        self.assertEqual(result["coverage"]["vram_used_mb"], 2)
        self.assertEqual(result["coverage"]["shared_used_mb"], 2)

    def test_cli_reads_a_log_whatever_its_byte_order_mark(self):
        # The launchers log through Windows PowerShell's Tee-Object, which writes UTF-16 LE with a mark.
        text = (
            "2026-01-01T00:00:00Z times between presents over 10 frames: median 90, 95th percentile 120, longest 150\n"
            "10 fps, 100 ms/frame, 10 draws/frame; dropped per frame: 0\n"
            "card memory, the system's count: the card's own in use 4096 MB of a budget of 8192 MB,"
            " the PC's shared with the card in use 512 MB of 16384 MB\n"
        )
        logs = {
            "utf-8": text.encode("utf-8"),
            "utf-8 with a mark": b"\xef\xbb\xbf" + text.encode("utf-8"),
            "utf-16 le": b"\xff\xfe" + text.encode("utf-16-le"),
            "utf-16 be": b"\xfe\xff" + text.encode("utf-16-be"),
        }
        for name, data in logs.items():
            with self.subTest(log=name), tempfile.TemporaryDirectory() as folder:
                log = Path(folder) / "run.log"
                log.write_bytes(data)
                result = subprocess.run(
                    [sys.executable, frame_report.__file__, log, "2026-01-01T00:00:00Z", "2026-01-01T00:01:00Z",
                     Path(folder) / "out"],
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                summary = json.loads(result.stdout)
                self.assertEqual(summary["frames"], 10)
                self.assertEqual(summary["peak_vram_used_mb"], 4096)
                self.assertEqual(summary["peak_vram_budget_percent"], 50.0)
                self.assertEqual(summary["peak_shared_used_mb"], 512)


if __name__ == "__main__":
    unittest.main()
