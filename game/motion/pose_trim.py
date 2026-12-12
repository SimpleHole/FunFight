"""Streaming first-move detection. Coordinates are 3D and scores are 0–100."""
from dataclasses import dataclass
from enum import Enum
import json
import math
from pathlib import Path
from typing import Dict, Optional, Tuple

SETTINGS = json.loads(Path(__file__).with_name("detection.json").read_text())

JOINTS = {
    "left_shoulder": 0.8, "right_shoulder": 0.8,
    "left_elbow": 1.3, "right_elbow": 1.3,
    "left_wrist": 2.4, "right_wrist": 2.4,
    "left_hip": 0.7, "right_hip": 0.7,
    "left_knee": 1.2, "right_knee": 1.2,
    "left_ankle": 2.0, "right_ankle": 2.0,
    "left_toe": 1.6, "right_toe": 1.6,
}
TORSO = ("left_shoulder", "right_shoulder", "left_hip", "right_hip")


class State(str, Enum):
    SEARCH_INITIAL_POSE = "SEARCH_INITIAL_POSE"
    WAIT_FOR_MOVEMENT = "WAIT_FOR_MOVEMENT"
    MOVEMENT_STARTED = "MOVEMENT_STARTED"
    TRACKING_MOVEMENT = "TRACKING_MOVEMENT"
    RETURN_TO_INITIAL_POSE = "RETURN_TO_INITIAL_POSE"
    MOVEMENT_COMPLETED = "MOVEMENT_COMPLETED"
    NORMALIZING = "NORMALIZING"
    READY = "READY"
    ERROR = "ERROR"


@dataclass
class Pose:
    points: Dict[str, Tuple[float, float, float]]
    confidence: Dict[str, float]


@dataclass(frozen=True)
class Trim:
    start: float
    end: float
    peak_time: float
    peak: float
    departure: float
    returning: float


def subtract(a, b):
    return tuple(x - y for x, y in zip(a, b))


def midpoint(a, b):
    return tuple((x + y) * 0.5 for x, y in zip(a, b))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def length(vector):
    return math.sqrt(dot(vector, vector))


def normalize(pose, config):
    if pose is None:
        return None
    points = {
        name: point for name, point in pose.points.items()
        if name in JOINTS and pose.confidence.get(name, 0) >= config["minimum_confidence"]
        and all(map(math.isfinite, point))
    }
    if not all(name in points for name in TORSO):
        return None
    if sum(JOINTS[name] for name in points) < config["minimum_coverage"] * sum(JOINTS.values()):
        return None
    # Both arms and both legs must be observable. A missing toe alone is fine.
    if any(not any(side + end in points for end in chain)
           for side in ("left", "right") for chain in (("_elbow", "_wrist"), ("_knee", "_ankle"))):
        return None
    hips = midpoint(points["left_hip"], points["right_hip"])
    shoulders = midpoint(points["left_shoulder"], points["right_shoulder"])
    scale = length(subtract(shoulders, hips))
    hip_axis = subtract(points["left_hip"], points["right_hip"])
    flat = math.hypot(hip_axis[0], hip_axis[2])
    if scale < 1e-5 or flat < config["minimum_hip_width_in_torso_lengths"] * scale:
        return None
    # Align only yaw. Tilts and twists relative to the hips remain measurable.
    x, z = hip_axis[0] / flat, hip_axis[2] / flat
    result = {}
    for name, point in points.items():
        px, py, pz = subtract(point, hips)
        result[name] = ((x * px + z * pz) / scale, py / scale, (x * pz - z * px) / scale)
    return Pose(result, {name: min(pose.confidence[name], 1.0) for name in result})


class InitialPose:
    def __init__(self):
        self.clear()

    def clear(self):
        self.anchor = None
        self.start = None
        self.count = 0
        self.sums = {}

    def append(self, time, pose):
        if self.anchor is None:
            self.anchor, self.start = pose, time
        self.count += 1
        for name, point in pose.points.items():
            confidence = pose.confidence[name]
            acc = self.sums.setdefault(name, [0.0, 0.0, 0.0, 0.0, 0])
            for axis in range(3):
                acc[axis] += point[axis] * confidence
            acc[3] += confidence
            acc[4] += 1

    def average(self):
        points = {name: tuple(value / total for value in (x, y, z))
                  for name, (x, y, z, total, seen) in self.sums.items() if seen * 2 >= self.count}
        return Pose(points, {name: self.sums[name][3] / self.sums[name][4] for name in points})


def angle(points, names):
    first, middle, last = (points[name] for name in names)
    a, b = subtract(first, middle), subtract(last, middle)
    scale = length(a) * length(b)
    return math.acos(min(1.0, max(-1.0, dot(a, b) / scale))) if scale > 1e-8 else None


def deviation(reference, current, config):
    shared = reference.points.keys() & current.points.keys()
    distances = []
    for name in shared:
        weight = JOINTS[name] * min(reference.confidence[name], current.confidence[name])
        distance = length(subtract(reference.points[name], current.points[name]))
        distances.append((min(1.0, distance / config["coordinate_range_in_torso_lengths"]), weight))
    if not distances:
        return 100.0
    position = sum(value * weight for value, weight in distances) / sum(weight for _, weight in distances)
    focal = max(value * math.sqrt(weight / JOINTS["left_wrist"]) for value, weight in distances)
    turns = []
    for side in ("left", "right"):
        for chain in (("hip", "shoulder", "elbow"), ("shoulder", "elbow", "wrist"),
                      ("hip", "knee", "ankle"), ("knee", "ankle", "toe")):
            names = tuple(side + "_" + joint for joint in chain)
            if all(name in shared for name in names):
                a, b = angle(reference.points, names), angle(current.points, names)
                if a is not None and b is not None:
                    confidence = min(min(reference.confidence[name], current.confidence[name]) for name in names)
                    turns.append(min(1.0, abs(a - b) / config["angle_range_radians"]) * math.sqrt(confidence))
    rotation = max(turns, default=0.0)
    return min(100.0, 100.0 * (0.38 * position + 0.40 * focal + 0.22 * rotation))


class FirstMove:
    def __init__(self, config=None, trace=None):
        self.config = SETTINGS if config is None else config
        self.trace = trace
        self.state = State.SEARCH_INITIAL_POSE
        self.referencePose = None
        self.initial = InitialPose()
        self.initial_motion = 0
        self.previous = None
        self.previous_time = None
        self.last_stance = None
        self.start = None
        self.departure = None
        self.start_run = None
        self.peak = 0.0
        self.peak_time = None
        self.moving_joints = ()
        self.low = None
        self.return_entry = None
        self.last_score = None
        self.result: Optional[Trim] = None

    def feed(self, time, pose):
        if self.result or self.state == State.ERROR:
            return self.result
        c = self.config
        current = normalize(pose, c)
        dt = time - self.previous_time if self.previous_time is not None else 0.0
        if self.previous_time is not None and dt <= 0:
            return None
        if current is None or dt > c["maximum_pose_gap_seconds"]:
            self.initial.clear()
            self.start_run = self.low = self.return_entry = None
            if dt > c["maximum_pose_gap_seconds"]:
                if self.state in (State.MOVEMENT_STARTED, State.TRACKING_MOVEMENT, State.RETURN_TO_INITIAL_POSE):
                    self.state = State.ERROR
                    raise ValueError("Часть приёма выпала из распознавания. Загрузите другое видео.")
                if self.state == State.WAIT_FOR_MOVEMENT and self.departure is not None:
                    self.state = State.ERROR
                    raise ValueError("Потеряны кадры в момент выхода из стойки. Загрузите другое видео.")
                self.previous = None
            if self.trace:
                self.trace(time, None, self.state)
            if current is None:
                return None

        velocity = 0.0
        if self.previous is not None:
            alpha = 1 - math.exp(-dt / c["smoothing_seconds"])
            for name, point in current.points.items():
                previous = self.previous.points.get(name, point)
                current.points[name] = tuple(a + alpha * (b - a) for a, b in zip(previous, point))
            velocity = deviation(self.previous, current, c) / max(dt, 1e-5)
        self.previous, self.previous_time = current, time
        score = None
        if self.state == State.SEARCH_INITIAL_POSE:
            if self.initial.anchor is not None:
                change = deviation(self.initial.anchor, current, c)
                if change > c["stable_percent"]:
                    self.initial_motion += 1
                    if self.initial_motion >= c["initial_motion_confirmations"] or change > c["start_percent"]:
                        self.state = State.ERROR
                        raise ValueError(self.error())
                    self.initial.clear()
            self.initial.append(time, current)
            if (self.initial.count >= c["initial_minimum_frames"]
                    and time - self.initial.start + dt * .5 >= c["initial_stable_seconds"]):
                self.referencePose = self.initial.average()
                self.initial.clear()
                self.state = State.WAIT_FOR_MOVEMENT
                self.last_stance = time
        else:
            score = deviation(self.referencePose, current, c)
            self._track(time, score, velocity, current)
            self.last_score = score
        if self.trace:
            self.trace(time, score, self.state)
        return self.result

    def _record_peak(self, time, score, pose):
        self.peak, self.peak_time = score, time
        origin = self.referencePose
        shared = origin.points.keys() & pose.points.keys()
        self.moving_joints = tuple(sorted(shared, key=lambda name: -(
            JOINTS[name] * length(subtract(origin.points[name], pose.points[name]))
        ))[:2])

    def _track(self, time, score, velocity, current):
        c = self.config
        if self.state == State.WAIT_FOR_MOVEMENT:
            if score <= c["quiet_percent"]:
                self.last_stance = time
                self.departure = self.start_run = None
                self.peak = score
                self.peak_time = time
            if self.departure is None and score >= c["departure_percent"]:
                self.departure = time
                self.start = self.last_stance
            if self.departure is not None and score > self.peak:
                self._record_peak(time, score, current)
            if score < c["start_percent"]:
                self.start_run = None
                return
            first, frames = self.start_run or (time, 0)
            self.start_run = (first, frames + 1)
            if frames + 1 >= c["start_confirm_frames"] and time - first >= c["start_minimum_seconds"]:
                self.state = State.MOVEMENT_STARTED
            return

        reliable = all(current.confidence.get(name, 0) >= c["return_minimum_confidence"]
                       for name in self.moving_joints)
        if self.low and reliable:
            first, frames, best_time, best_score, descending = self.low
            if (frames >= c["return_minimum_frames"] and descending
                    and time - first >= c["minimum_valley_seconds"]
                    and score > best_score + c["minimum_valley_rise_percent"]):
                self._complete(best_time)
                return
        if score > self.peak:
            self._record_peak(time, score, current)
            self.low = self.return_entry = None
        returning = time > self.peak_time and self.peak - score >= c["minimum_return_drop"]
        self.state = State.RETURN_TO_INITIAL_POSE if returning else State.TRACKING_MOVEMENT
        return_limit = min(c["return_percent"], self.peak * c["return_peak_fraction"])
        if (not returning or score >= return_limit or not reliable
                or time - self.departure < c["minimum_motion_seconds"]):
            self.low = None
            self.return_entry = None
            return
        if self.return_entry is None:
            self.return_entry = time
        if velocity > c["velocity_percent_per_second"]:
            self.low = None
            return
        first, frames, best_time, best_score, descending = self.low or (time, 0, time, score, False)
        descending |= self.last_score is not None and self.last_score > score
        if score < best_score:
            best_time, best_score = time, score
        self.low = first, frames + 1, best_time, best_score, descending
        if frames + 1 >= c["return_minimum_frames"] and time - first >= c["return_stable_seconds"]:
            self._complete(best_time)

    def _complete(self, end):
        self.result = Trim(self.start, end, self.peak_time, self.peak, self.departure, self.return_entry)
        self.state = State.MOVEMENT_COMPLETED

    def error(self):
        if self.referencePose is None:
            return "Начните видео с устойчивой стойки. Человек должен быть виден целиком."
        if self.state == State.WAIT_FOR_MOVEMENT:
            return "Значительное движение не найдено. Загрузите видео с полным приёмом."
        return "Человек не вернулся в исходную стойку до конца видео. Загрузите видео с полным приёмом."
