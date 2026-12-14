from pathlib import Path
import json
import math
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "motion"))
import import_video as worker
from import_video import ROTATION_RECORD, normalize_times
from pose_trim import FirstMove, Pose, SETTINGS, State, Trim, deviation, normalize


STANCE = {
    "left_shoulder": (.34, 1, 0), "right_shoulder": (-.34, 1, 0),
    "left_elbow": (.47, .63, .07), "right_elbow": (-.47, .63, .07),
    "left_wrist": (.31, .84, .46), "right_wrist": (-.31, .84, .46),
    "left_hip": (.22, 0, 0), "right_hip": (-.22, 0, 0),
    "left_knee": (.23, -.82, .14), "right_knee": (-.29, -.84, -.10),
    "left_ankle": (.24, -1.66, .26), "right_ankle": (-.30, -1.65, -.28),
    "left_toe": (.28, -1.72, .54), "right_toe": (-.28, -1.72, .03),
}
PUNCH = {"right_elbow": (-.46, .96, .66), "right_wrist": (-.41, .91, 1.28)}
BLOCK = {"left_elbow": (.60, 1.0, .44), "right_elbow": (-.62, 1.0, .46),
         "left_wrist": (-.08, 1.65, .78), "right_wrist": (.11, 1.62, .74)}


def body(amount=0, shape=PUNCH, confidence=1.0, offset=(0, 0, 0), yaw=0.0, scale=1.0):
    points = {}
    for joint, start in STANCE.items():
        goal = shape.get(joint, start)
        x, y, z = (a + amount * (b - a) for a, b in zip(start, goal))
        coords = x * math.cos(yaw) - z * math.sin(yaw), y, x * math.sin(yaw) + z * math.cos(yaw)
        points[joint] = tuple(value * scale + origin for value, origin in zip(coords, offset))
    return Pose(points, {joint: confidence for joint in points})


def motion(t, start, extension, hold, recovery):
    t -= start
    if t <= 0:
        return 0.0
    if t < extension:
        return t / extension
    t -= extension
    if t < hold:
        return 1.0
    return max(0.0, 1.0 - (t - hold) / recovery)


def feed(detector, times, poses):
    processed = 0
    for t in times:
        processed += 1
        cut = detector.feed(t, poses(t))
        if cut:
            return cut, processed
    return None, processed


class FirstMoveTest(unittest.TestCase):
    def test_score_is_normalized_to_body_and_yaw(self):
        reference = normalize(body(), SETTINGS)
        same_pose = normalize(body(offset=(1, -3, 10), yaw=2.1, scale=2.6), SETTINGS)
        self.assertAlmostEqual(deviation(reference, same_pose, SETTINGS), 0.0, places=5)
        self.assertGreater(deviation(reference, normalize(body(1), SETTINGS), SETTINGS), 30)

    def test_first_move_only_and_trim_idle(self):
        detector = FirstMove()
        cut, processed = feed(detector, (i / 30 for i in range(270)),
                              lambda t: body(max(motion(t, 2, .24, .10, .27), motion(t, 4, .2, .3, .3))))
        self.assertIsNotNone(cut)
        self.assertEqual(detector.state, State.MOVEMENT_COMPLETED)
        self.assertTrue(1.95 <= cut.start < 2.16, cut)
        self.assertTrue(2.55 <= cut.end < 3.0, cut)
        self.assertTrue(cut.start < cut.peak_time < cut.end)
        self.assertLess(processed, 100)
        self.assertIs(detector.feed(9.0, body(1)), cut)

    def test_block_must_return_after_long_hold(self):
        detector = FirstMove()
        cut, _ = feed(detector, (i / 20 for i in range(150)),
                      lambda t: body(motion(t, .5, .4, 4.6, .5), BLOCK))
        self.assertIsNotNone(cut)
        self.assertGreater(cut.end, 5.7)
        self.assertLess(cut.start, .8)

    def test_fast_slow_and_low_fps(self):
        for rate, phase, hold in ((60, .08, .044), (12, 1.3, .07), (4, .50, .25), (240, .08, .10)):
            with self.subTest(rate=rate, phase=phase):
                detector = FirstMove()
                times = [i / rate + .001 * (i % 2) for i in range(rate * 8)]
                cut, _ = feed(detector, times, lambda t: body(motion(t, 1.5, phase, hold, phase)))
                self.assertIsNotNone(cut)
                self.assertLess(cut.start, 1.5 + phase)
                self.assertGreater(cut.end, cut.peak_time)

    def test_minor_drift_and_single_frame_spike_are_not_moves(self):
        detector = FirstMove()
        cut, _ = feed(detector, (i / 30 for i in range(90)),
                      lambda t: body(1.0 if t == 1.0 else .035 * math.sin(t * 5)))
        self.assertIsNone(cut)
        self.assertIn("не найдено", detector.error())

    def test_no_initial_stance_and_incomplete_move(self):
        with self.assertRaisesRegex(ValueError, "устойчивой стойки"):
            feed(FirstMove(), (i / 30 for i in range(80)), lambda t: body(min(1.0, t / .12)))
        detector = FirstMove()
        cut, _ = feed(detector, (i / 30 for i in range(65)), lambda t: body(motion(t, .5, .2, 20, .2)))
        self.assertIsNone(cut)
        self.assertIn("не вернулся", detector.error())

    def test_bad_frames_cannot_confirm_return(self):
        detector = FirstMove()
        cut, _ = feed(detector, (i / 30 for i in range(55)),
                      lambda t: body(motion(t, .6, .2, .2, .25), confidence=.1 if t >= 1.2 else 1))
        self.assertIsNone(cut)
        self.assertIsNone(detector.result)
        with self.assertRaisesRegex(ValueError, "выпала"):
            detector.feed(3, body())

    def test_moving_limb_must_be_reliably_visible_on_return(self):
        detector = FirstMove()

        def occluded(t):
            pose = body(motion(t, .45, .15, .18, .18))
            if t > .8:
                pose.confidence["right_wrist"] = .05
            return pose

        cut, _ = feed(detector, (i / 30 for i in range(55)), occluded)
        self.assertIsNone(cut)
        cut, _ = feed(detector, (i / 30 for i in range(56, 64)), lambda _: body())
        self.assertIsNotNone(cut)

    def test_transient_crossing_does_not_end_move(self):
        detector = FirstMove()
        cut, _ = feed(detector, (i / 60 for i in range(132)),
                      lambda t: body(0 if .95 <= t < .99 else min(1.0, max(0.0, (t - .5) * 5))))
        self.assertIsNone(cut)
        self.assertIn("не вернулся", detector.error())

    def test_resamples_complete_motion_without_translation(self):
        for source_length, seconds in ((.12, .8), (12.345, 1.0)):
            with self.subTest(source_length=source_length):
                with tempfile.TemporaryFile() as samples:
                    start = 3.5
                    for fraction, rotation in [(0.0, (0, 0, 0, 1)), (0.5, (0, 1, 0, 0)), (1.0, (0, 0, 0, -1))]:
                        samples.write(ROTATION_RECORD.pack(start + fraction * source_length, *(rotation * 77)))
                    cut = Trim(start, start + source_length, start + source_length / 2, 52,
                               start + source_length * .001, start + source_length * .99)
                    times, rotations = normalize_times(samples, cut, seconds, lambda: None)
                self.assertAlmostEqual(times[-1], seconds)
                self.assertEqual(times[0], 0)
                self.assertTrue(all(a < b for a, b in zip(times, times[1:])))
                self.assertAlmostEqual(abs(rotations[min(range(len(times)), key=lambda i: abs(times[i] - seconds / 2))][1]), 1)
                self.assertAlmostEqual(abs(rotations[-1][3]), 1)

    def test_worker_writes_soma_glb_after_detection(self):
        template = worker.SOMA_TEMPLATE.read_bytes()
        header_size = struct.unpack_from("<I", template, 12)[0]
        model = json.loads(template[20:20 + header_size])
        joints = model["skins"][0]["joints"]
        joint_indices = {node: i for i, node in enumerate(joints)}
        names = [model["nodes"][node]["name"] for node in joints]
        parents = [-1] * len(joints)
        for node in joints:
            for child in model["nodes"][node].get("children", []):
                parents[joint_indices[child]] = joint_indices[node]

        def pose_at(_, timestamp_us, *_frame):
            time = timestamp_us / 1_000_000
            return body(motion(time, 2, .24, .10, .27)), (0, 0, 0, 1) * len(joints)

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            runtime_file = root / "runtime"
            runtime_file.touch()
            for filename in ("vitpose-f32.gguf", "yolox-f32.gguf"):
                (root / filename).touch()
            frames = [(i / 30, 1, 1, bytes(3)) for i in range(120)]
            with (
                patch.multiple(worker, create=True, REFERENCE=root, PIPELINE=runtime_file,
                               MODULE=runtime_file, DENOISER=runtime_file),
                patch.object(worker, "probe", return_value=(len(frames), 4)),
                patch.object(worker, "skeleton_names", return_value=names),
                patch.object(worker, "Decoder") as decoder,
                patch.object(worker, "Gemx") as gemx,
            ):
                decoder.return_value.__enter__.return_value.frames.return_value = iter(frames)
                engine = gemx.return_value.__enter__.return_value
                engine.infer.side_effect = pose_at
                engine.parents = parents
                dance = [(i / 30, 1, 1, bytes(3)) for i in range(181)]
                decoder.return_value.__enter__.return_value.frames.return_value = iter(dance)
                def two_moves(_, timestamp_us, *_frame):
                    t = timestamp_us / 1_000_000
                    angle = motion(t, 1, .25, .1, .25) + motion(t, 4, .25, .1, .25)
                    return None, (math.sin(angle), 0, 0, math.cos(angle)) * 77
                engine.infer.side_effect = two_moves
                worker.convert(root / "dance.mp4", root, "victory", worker.Progress(root), lambda: None)
                metadata = json.loads((root / "clip.json").read_text())
                self.assertEqual((metadata["kind"], metadata["seconds"]), ("victory", 5))
                data = (root / "fighter.glb").read_bytes()
                size = struct.unpack_from("<I", data, 12)[0]
                model = json.loads(data[20:20 + size])
                track = model["animations"][0]["samplers"][0]["output"]
                accessor = model["accessors"][track]
                offset = model["bufferViews"][accessor["bufferView"]]["byteOffset"] + 28 + size
                for second in (1.3, 4.3):
                    index = round(second * (accessor["count"] - 1) / 5)
                    self.assertGreater(struct.unpack_from("<f", data, offset + 16 * index)[0], .5)
                decoder.return_value.__enter__.return_value.frames.return_value = iter(frames)
                engine.infer.side_effect = pose_at
                worker.convert(root / "video.mp4", root, "attack", worker.Progress(root), lambda: None)

            result = (root / "fighter.glb").read_bytes()
            header_size = struct.unpack_from("<I", result, 12)[0]
            clip = json.loads(result[20:20 + header_size])
            self.assertEqual(len(clip["animations"][0]["channels"]), 77)
            self.assertEqual(json.loads((root / "clip.json").read_text())["seconds"], .8)
            self.assertEqual(json.loads((root / "progress.json").read_text())["terminal"], "preview")


if __name__ == "__main__":
    unittest.main()
