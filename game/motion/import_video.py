"""Game worker: stream a local video through the resident GEM-X pose pipeline."""
import argparse
from contextlib import nullcontext
from html import escape
from itertools import chain
import json
import math
import os
from pathlib import Path
import struct
import sys
import tempfile
import time

from gemx_bundle import install_runtime
from pose_trim import FirstMove, Trim, Pose, SETTINGS, State, dot, length
from soma_clip import write_rotations
from video_stream import Cancelled, Decoder, PipeProcess, probe, windows_process_times

ROOT = Path(__file__).resolve().parents[2]
SOMA_TEMPLATE = Path(__file__).with_name("soma_template.bin")


def select_runtime(root):
    global ENGINE, REFERENCE, DENOISER, PIPELINE, MODULE
    ENGINE = Path(os.environ.get("FUNFIGHT_GEMX_ROOT", root)).expanduser().resolve()
    REFERENCE = ENGINE / "generated/reference"
    DENOISER = REFERENCE / "gem-x-contact-f32.gguf"
    if os.name == "nt":
        PIPELINE = ENGINE / "build/windows/bin/gemx-pipeline.exe"
        MODULE = PIPELINE.with_name("ggml-cpu.dll")
        if not MODULE.is_file():
            MODULE = PIPELINE.with_name("libggml-cpu.dll")
    elif sys.platform.startswith("linux"):
        PIPELINE = ENGINE / "build/linux/bin/gemx-pipeline"
        MODULE = PIPELINE.with_name("libggml-cpu.so")
        if not MODULE.is_file():
            MODULE = ENGINE / "build/linux/lib/libggml-cpu.so"
    else:
        PIPELINE = ENGINE / "build/mac/gemx-pipeline"
        MODULE = ENGINE / "build/mac/bin/libggml-cpu.so"


KEYPOINTS = {
    "left_shoulder": ("LeftArm", 5), "right_shoulder": ("RightArm", 6),
    "left_elbow": ("LeftForeArm", 7), "right_elbow": ("RightForeArm", 8),
    "left_wrist": ("LeftHand", 9), "right_wrist": ("RightHand", 10),
    "left_hip": ("LeftLeg", 11), "right_hip": ("RightLeg", 12),
    "left_knee": ("LeftShin", 13), "right_knee": ("RightShin", 14),
    "left_ankle": ("LeftFoot", 15), "right_ankle": ("RightFoot", 16),
    "left_toe": ("LeftToeBase", 17), "right_toe": ("RightToeBase", 20),
}
POSE_FILE = struct.Struct("<8s231f231f308f231f77i3f231f")
ROTATION_RECORD = struct.Struct("<d308f")
STAGES = {
    State.SEARCH_INITIAL_POSE: 1, State.WAIT_FOR_MOVEMENT: 2,
    State.MOVEMENT_STARTED: 3, State.TRACKING_MOVEMENT: 3,
    State.RETURN_TO_INITIAL_POSE: 4, State.MOVEMENT_COMPLETED: 4,
}


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
    temporary.replace(path)


class Progress:
    def __init__(self, folder):
        self.file = folder / "progress.json"
        self.start = self.last_update = time.monotonic()
        self.stage, self.frames, self.percent = -1, 0, 0
        self.total = 0

    def update(self, stage, percent, state=None, message="", terminal=""):
        percent = min(99, max(self.percent, percent))
        now = time.monotonic()
        if not terminal and stage == self.stage and now - self.last_update < .15:
            return
        self.stage, self.percent, self.last_update = stage, percent, now
        write_json(self.file, dict(stage=stage, percent=percent, frames=self.frames, total=self.total,
                                   elapsed=now - self.start, state=state.value if state else "",
                                   message=message, terminal=terminal))


def skeleton_names():
    with DENOISER.open("rb") as file:
        header = file.read(1024 * 1024)
    marker = b"gemx.soma_joint_names"
    offset = header.index(marker) + len(marker)
    kind, element, count = struct.unpack_from("<IIQ", header, offset)
    if (kind, element, count) != (9, 8, 78):
        raise ValueError("Не удалось прочитать имена костей SOMA.")
    offset += 16
    names = []
    for _ in range(count):
        size, = struct.unpack_from("<Q", header, offset)
        offset += 8
        names.append(header[offset:offset + size].decode())
        offset += size
    if names[0] != "Root" or len(set(names)) != 78:
        raise ValueError("Неизвестный скелет в модели GEM-X.")
    return names[1:]


class Gemx:
    def __init__(self, folder, names, check):
        self.image_file = folder / "frame.input"
        self.pose_file = folder / "pose.gpose"
        self.joints = {key: (names.index(name), point) for key, (name, point) in KEYPOINTS.items()}
        command = [str(PIPELINE), "--live-worker", str(DENOISER), str(REFERENCE / "vitpose-f32.gguf"),
                   str(REFERENCE / "yolox-f32.gguf"), str(MODULE), "CPU", "0", "-", "4",
                   str(SETTINGS["gemx_context_frames"]), str(folder), str(SETTINGS["gemx_detection_interval"])]
        env = None
        if sys.platform == "darwin":
            library_dirs = (PIPELINE.parent, PIPELINE.parent / "ggml/src")
            env = dict(os.environ, DYLD_LIBRARY_PATH=os.pathsep.join(map(str, library_dirs)))
        self.pipe = PipeProcess(command, check, cwd=ENGINE, env=env)
        self.parents = None

    def __enter__(self):
        self.pipe.__enter__()
        try:
            if self.pipe.line().strip() != b"READY":
                self.pipe.require_exit()
                raise RuntimeError("GEM-X не вышел в состояние готовности.")
        except BaseException:
            self.pipe.__exit__(*sys.exc_info())
            raise
        return self

    def __exit__(self, *args):
        self.pipe.__exit__(*args)

    def infer(self, index, source_time, width, height, pixels):
        with self.image_file.open("wb") as file:
            file.write(struct.pack("<8sIII8f", b"S3DIMG01", width, height, width * 3, *([0] * 8)))
            file.write(pixels)
        self.pipe.send(f"FRAME {index} {source_time}\n".encode())
        reply = self.pipe.line()
        if reply.startswith(b"WARMUP "):
            return None, None
        if not reply.startswith(b"POSE "):
            self.pipe.require_exit()
            raise RuntimeError("GEM-X прервал распознавание позы.")
        data = POSE_FILE.unpack(self.pose_file.read_bytes())
        if data[0] != b"GEMPOSE2":
            raise ValueError("Неизвестный формат позы GEM-X.")
        positions = data[1:232]
        rotations = data[463:771]
        parents = data[1002:1079]
        keypoints = data[1082:]
        if self.parents is not None and self.parents != parents:
            raise RuntimeError("Иерархия скелета изменилась во время распознавания.")
        self.parents = parents
        points, confidence = {}, {}
        padding = SETTINGS["frame_edge_padding_pixels"]
        for name, (joint, image_joint) in self.joints.items():
            points[name] = positions[joint * 3:joint * 3 + 3]
            x, y, certainty = keypoints[image_joint * 3:image_joint * 3 + 3]
            # Image coordinates only flag cropped or unreliable joints. The
            # pose percentage itself uses the 3D SOMA joints above.
            confidence[name] = certainty if padding <= x < width - padding and padding <= y < height - padding else 0.0
        if not all(map(math.isfinite, rotations)):
            return None, None
        return Pose(points, confidence), rotations


def slerp(a, b, fraction):
    cosine = dot(a, b)
    if cosine < 0:
        b = tuple(-component for component in b)
        cosine = -cosine
    if cosine > .9995:
        value = tuple(x + fraction * (y - x) for x, y in zip(a, b))
        norm = length(value)
        return tuple(component / norm for component in value)
    angle = math.acos(max(-1.0, min(cosine, 1.0)))
    scale = math.sin(angle)
    first = math.sin((1.0 - fraction) * angle) / scale
    second = math.sin(fraction * angle) / scale
    return tuple(first * x + second * y for x, y in zip(a, b))


def normalize_times(samples, trim, seconds, check):
    duration = trim.end - trim.start
    if duration <= 0:
        raise ValueError("Нет длительности для нормализации.")
    intervals = round(seconds * SETTINGS["export_fps"])
    anchors = ((value - trim.start) * seconds / duration
               for value in (trim.departure, trim.peak_time, trim.returning))
    times = sorted(set([i * seconds / intervals for i in range(intervals + 1)]
                       + [value for value in anchors if 0 < value < seconds]))
    # Quantize to GLB's time encoding before checking for duplicate key times.
    times = sorted({struct.unpack("<f", struct.pack("<f", value))[0] for value in times})
    samples.seek(0)

    def record():
        raw = samples.read(ROTATION_RECORD.size)
        return ROTATION_RECORD.unpack(raw) if raw else None

    previous = record()
    if previous is None:
        raise ValueError("Нет кадров для нормализации.")
    following = record()
    frames = []
    for second in times:
        check()
        source = trim.start + min(1.0, second / seconds) * duration
        while following is not None and following[0] < source:
            previous, following = following, record()
        if following is None:
            frames.append(previous[1:])
            continue
        weight = max(0.0, min(1.0, (source - previous[0]) / (following[0] - previous[0])))
        frames.append(tuple(component for i in range(1, 309, 4)
                            for component in slerp(previous[i:i + 4], following[i:i + 4], weight)))
    # Keep neighboring quaternions in the same hemisphere for interpolators.
    for frame in range(1, len(frames)):
        a, b = frames[frame - 1], list(frames[frame])
        for i in range(0, 308, 4):
            if dot(a[i:i + 4], b[i:i + 4]) < 0:
                b[i:i + 4] = [-value for value in b[i:i + 4]]
        frames[frame] = tuple(b)
    return times, frames


def debug_graph(trace, destination, trim, normalized, last_time, check):
    width, height = 920, 390
    left, right, top, bottom = 58, 880, 46, 310
    span = max(last_time, .01)
    x = lambda value: left + (right - left) * value / span
    y = lambda value: bottom - (bottom - top) * value / 100
    bins = {}
    with trace.open(encoding="utf-8") as file:
        next(file)
        for index, row in enumerate(file):
            if index % 1024 == 0:
                check()
            timestamp, percentage, _ = row.strip().split(",")
            if not percentage:
                continue
            time_value, percent = float(timestamp), float(percentage)
            key = int(x(time_value))
            if key not in bins:
                bins[key] = [(time_value, percent)] * 2
            values = bins[key]
            if percent < values[0][1]:
                values[0] = time_value, percent
            if percent > values[1][1]:
                values[1] = time_value, percent
    coordinates = " ".join(f"{x(t):.2f},{y(v):.2f}" for values in bins.values() for t, v in sorted(set(values)))
    start, finish = SETTINGS["start_percent"], SETTINGS["return_percent"]
    if trim:
        finish = min(finish, trim.peak * SETTINGS["return_peak_fraction"])
    fragments = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}">',
                 f'<rect width="{width}" height="{height}" rx="16" fill="#141923"/>',
                 '<g fill="#e6ebff" font-family="system-ui,sans-serif" font-size="14">',
                 '<text x="58" y="27" font-size="18">Отклонение позы, %</text>',
                 f'<path d="M{left} {top} V{bottom} H{right}" stroke="#45516a" fill="none"/>',
                 f'<text x="18" y="{top + 4}">100</text><text x="26" y="{bottom + 4}">0</text>',
                 f'<text x="{left}" y="333">0 с</text><text text-anchor="end" x="{right}" y="333">{span:.2f} с</text>']
    for threshold, name, color in [(start, "Начало", "#ffb493"), (finish, "Возврат", "#a3beff")]:
        level = y(threshold)
        fragments.append(f'<path d="M{left} {level} H{right}" stroke="{color}" stroke-dasharray="5 6"/>')
        fragments.append(f'<text x="{left + 8}" y="{level - 5}" fill="{color}">{name} {threshold:g}%</text>')
    if trim:
        for mark, label, position in [(trim.start, f"Старт {trim.start:.3f} с", 0),
                                      (trim.end, f"Конец {trim.end:.3f} с", 1)]:
            fragments.append(f'<path d="M{x(mark)} {top} V{bottom}" stroke="#a7f7e0"/>')
            fragments.append(f'<text x="{x(mark)}" y="{top + 15 + 18 * position}" text-anchor="end">{label} </text>')
        summary = (f"Максимум {trim.peak:.1f}% при {trim.peak_time:.3f} с · "
                   f"Исходный фрагмент {trim.end - trim.start:.3f} с · Анимация {normalized:.3f} с")
        fragments.append(f'<circle cx="{x(trim.peak_time)}" cy="{y(trim.peak)}" r="4" fill="#a7f7e0"/>')
        fragments.append(f'<text x="{left}" y="365">{escape(summary)}</text>')
    fragments.append(f'<polyline points="{coordinates}" fill="none" stroke="#99aaff" stroke-width="2"/>')
    fragments.append("</g></svg>")
    destination.write_text("".join(fragments), encoding="utf-8")


def convert(video, out, kind, progress, check, debug=False):
    progress.update(0, 0)
    if not SOMA_TEMPLATE.is_file():
        raise RuntimeError("Не найден шаблон скелета SOMA. Проверьте файлы игры.")
    try:
        total, source_seconds = probe(video, check)
    except FileNotFoundError as exc:
        raise RuntimeError("Не удалось запустить FFprobe. Проверьте установку FFmpeg.") from exc
    except RuntimeError as exc:
        raise ValueError("Не удалось прочитать видео. Загрузите другой видеофайл.") from exc
    progress.total = total
    progress.update(1, 5, State.SEARCH_INITIAL_POSE)
    for path in (PIPELINE, MODULE, DENOISER, REFERENCE / "vitpose-f32.gguf", REFERENCE / "yolox-f32.gguf"):
        if not path.is_file():
            raise RuntimeError("Не найден компонент GEM-X: " + path.name + ". Проверьте сборку и веса.")
    names = skeleton_names()
    rules_path = Path(__file__).with_name("rules.json")
    if not rules_path.is_file():
        rules_path = ROOT / "game/combat/rules.json"
    rules = json.loads(rules_path.read_text())
    seconds = 5.0 if kind == "victory" else rules[kind + "_ms"] / 1000
    csv = out / "pose-debug.csv"
    source_time = 0.0
    trim = None
    with tempfile.TemporaryDirectory(prefix="stream-", dir=out) as directory, \
            tempfile.TemporaryFile(dir=directory) as samples, \
            (csv.open("w", encoding="utf-8") if debug else nullcontext()) as trace:
        if trace:
            trace.write("timestamp,percentage,state\n")

        def log_trace(timestamp, score, state):
            trace.write(f"{timestamp:.6f},{'' if score is None else format(score, '.4f')},{state.value}\n")
            trace.flush()

        detector = FirstMove(trace=log_trace if trace else None)
        try:
            with Decoder(video, check) as decoder:
                frames = decoder.frames()
                first = next(frames, None)
                if first is None:
                    raise ValueError("Видео не содержит читаемых кадров.")
                start_pts = first[0]
                previous_us = -1
                pose_index = 0
                dance_start = dance_end = None
                with Gemx(Path(directory), names, check) as engine:
                    for pts, width, height, pixels in chain((first,), frames):
                        check()
                        source_time = pts - start_pts
                        if kind == "victory" and source_time > 5.0:
                            break
                        timestamp_us = round(source_time * 1_000_000)
                        progress.frames += 1
                        if timestamp_us <= previous_us:
                            continue
                        previous_us = timestamp_us
                        pose, rotations = engine.infer(pose_index, timestamp_us, width, height, pixels)
                        pose_index += 1
                        if kind == "victory":
                            if rotations is not None:
                                if dance_start is None:
                                    dance_start = source_time
                                dance_end = source_time
                                samples.write(ROTATION_RECORD.pack(source_time, *rotations))
                            progress.update(3, 13 + round(55 * source_time / 5), State.TRACKING_MOVEMENT)
                            continue
                        trim = detector.feed(source_time, pose)
                        # Drop the waiting prefix on every new neutral frame;
                        # the candidate and its confirmation use temporary disk storage.
                        if rotations is not None and detector.previous_time == source_time and detector.last_stance is not None:
                            if detector.last_stance == source_time:
                                samples.seek(0)
                                samples.truncate()
                            samples.write(ROTATION_RECORD.pack(source_time, *rotations))
                        ratio = (progress.frames / total if total > 0 else
                                 (source_time / source_seconds if source_seconds > 0 else 0))
                        stage = STAGES[detector.state]
                        percent = [0, 5, 13, 26, 50][stage] + round(19 * min(1, max(0, ratio)))
                        progress.update(stage, percent, detector.state)
                        if trim:
                            break
                    parents = engine.parents
            if kind == "victory":
                if dance_start is None or dance_end - dance_start < .05:
                    raise ValueError("Не удалось распознать победную анимацию.")
                seconds = dance_end - dance_start
                trim = Trim(dance_start, dance_end, dance_start, 0, dance_start, dance_end)
            if trim is None:
                raise ValueError(detector.error())
        finally:
            if trace:
                trace.flush()
                debug_graph(csv, out / "pose-debug.svg", trim, seconds, source_time, check)
        progress.update(5, 74, State.MOVEMENT_COMPLETED)
        check()
        progress.update(6, 81, State.NORMALIZING)
        times, rotations = normalize_times(samples, trim, seconds, check)
        progress.update(7, 90)
        path = out / "fighter.part"
        write_rotations(SOMA_TEMPLATE, path, names, parents, times, rotations)
        check()
        path.replace(out / "fighter.glb")
    write_json(out / "clip.json", dict(name=video.name, kind=kind, seconds=seconds,
        frames=len(times), processed_frames=progress.frames, source_duration=trim.end - trim.start,
        start=trim.start, end=trim.end, peak=trim.peak, peak_time=trim.peak_time, version=2))
    progress.update(8, 99, terminal="preview")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("video", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("kind", choices=("attack", "block", "victory"))
    parser.add_argument("--debug", action="store_true")
    parser.add_argument("--owner", type=int)
    parser.add_argument("--runtime", type=Path, default=ROOT / "motion_lab/.runtime/gem-x.cpp")
    parser.add_argument("--bundled-runtime", type=Path, nargs=2, metavar=("EXE", "CACHE"))
    parser.add_argument("--ffmpeg-dir", type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    progress = Progress(args.out)

    def check():
        if (args.out / "cancel").exists():
            raise Cancelled()
        if args.owner is not None:
            if os.name == "nt":
                times = windows_process_times(args.owner)
                if times is None or times[0] != 0:
                    raise Cancelled()
            else:
                try:
                    os.kill(args.owner, 0)
                except ProcessLookupError:
                    raise Cancelled() from None

    try:
        check()
        if args.ffmpeg_dir and not os.environ.get("FUNFIGHT_FFMPEG_DIR"):
            os.environ["FUNFIGHT_FFMPEG_DIR"] = str(args.ffmpeg_dir)
        runtime = args.runtime
        if args.bundled_runtime and not os.environ.get("FUNFIGHT_GEMX_ROOT"):
            progress.update(0, 0, message="Подготовка встроенного GEM-X…")
            runtime = install_runtime(*args.bundled_runtime, check=check) or runtime
        select_runtime(runtime)
        convert(args.video, args.out, args.kind, progress, check, args.debug)
    except Cancelled:
        progress.update(progress.stage, progress.percent, message="Обработка отменена.", terminal="cancelled")
    except Exception as exc:
        progress.update(progress.stage, progress.percent, State.ERROR, f"Ошибка: {exc}", terminal="error")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
