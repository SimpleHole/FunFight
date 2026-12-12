"""Cancellable native subprocess pipes and timestamped FFmpeg decoding."""
import ctypes
from collections import deque
from contextlib import suppress
from fractions import Fraction
import json
import os
from queue import Empty, Full, Queue
import re
import selectors
import shutil
import signal
import subprocess
import sys
from threading import Event, Thread
import time

from pose_trim import SETTINGS


class Cancelled(Exception):
    pass


def tool(name):
    executable = name + ".exe" if os.name == "nt" else name
    directory = os.environ.get("FUNFIGHT_FFMPEG_DIR")
    if directory:
        return os.path.join(directory, executable)
    return shutil.which(executable) or ("/opt/homebrew/bin/" + name if sys.platform == "darwin" else executable)


def windows_process_times(pid):
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.restype = ctypes.c_void_p
    handle = kernel.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return None
    try:
        created, exited, kernel_time, user_time = (ctypes.c_uint64() for _ in range(4))
        if kernel.GetProcessTimes(ctypes.c_void_p(handle), ctypes.byref(created), ctypes.byref(exited),
                                  ctypes.byref(kernel_time), ctypes.byref(user_time)):
            return exited.value, kernel_time.value + user_time.value
    finally:
        kernel.CloseHandle(ctypes.c_void_p(handle))
    return None


def cpu_ticks(pid):
    if os.name == "nt":
        times = windows_process_times(pid)
        return times[1] if times else None
    if sys.platform == "darwin":
        # rusage_info_v0 starts with UUID, user nanoseconds and system nanoseconds.
        usage = (ctypes.c_uint64 * 16)()
        with suppress(OSError, AttributeError):
            if ctypes.CDLL("/usr/lib/libproc.dylib").proc_pid_rusage(pid, 0, ctypes.byref(usage)) == 0:
                return usage[2] + usage[3]
    elif sys.platform.startswith("linux"):
        with suppress(OSError, ValueError, IndexError):
            with open(f"/proc/{pid}/stat") as file:
                fields = file.read().rsplit(")", 1)[1].split()
            return int(fields[11]) + int(fields[12])
    return None


class PipeProcess:
    def __init__(self, command, check, cwd=None, on_stderr=None, env=None):
        self.command = command
        self.cwd = cwd
        self.env = env
        self.check = check
        self.on_stderr = on_stderr
        self.stderr = deque(maxlen=12)
        self.buffers = {"stdout": bytearray(), "stderr": bytearray()}
        self.eof = set()
        self.last_activity = self.last_sample = time.monotonic()
        self.cpu_time = None

    def __enter__(self):
        options = {"creationflags": subprocess.CREATE_NO_WINDOW} if os.name == "nt" else {"start_new_session": True}
        self.process = subprocess.Popen(self.command, cwd=self.cwd, env=self.env, stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, **options)
        if os.name == "nt":
            # Windows selectors only accept sockets. Read anonymous subprocess pipes in two readers.
            self.events = Queue(maxsize=24)
            self.closed = Event()
            self.readers = [Thread(target=self._read_pipe, args=(channel,), daemon=True)
                            for channel in self.buffers]
            for reader in self.readers:
                reader.start()
        else:
            self.selector = selectors.DefaultSelector()
            for channel in self.buffers:
                pipe = getattr(self.process, channel)
                self.selector.register(pipe, selectors.EVENT_READ, channel)
        return self

    def _read_pipe(self, channel):
        pipe = getattr(self.process, channel)
        while not self.closed.is_set():
            chunk = os.read(pipe.fileno(), 65536)
            while not self.closed.is_set():
                try:
                    self.events.put((channel, chunk), timeout=.2)
                    break
                except Full:
                    continue
            if not chunk:
                return

    def __exit__(self, *_):
        if os.name == "nt":
            self.closed.set()
        else:
            self.selector.close()
        if self.process.poll() is None:
            with suppress(ProcessLookupError):
                if os.name == "nt":
                    self.process.terminate()
                else:
                    os.killpg(self.process.pid, signal.SIGTERM)
            try:
                self.process.wait(timeout=1.0)
            except subprocess.TimeoutExpired:
                with suppress(ProcessLookupError):
                    if os.name == "nt":
                        self.process.kill()
                    else:
                        os.killpg(self.process.pid, signal.SIGKILL)
                self.process.wait()
        if os.name == "nt":
            for reader in self.readers:
                reader.join()
        for pipe in (self.process.stdin, self.process.stdout, self.process.stderr):
            pipe.close()

    def _check_liveness(self):
        now = time.monotonic()
        if now - self.last_sample < 5 or self.process.poll() is not None:
            return
        self.last_sample = now
        sample = cpu_ticks(self.process.pid)
        if sample is None:
            return
        if sample != self.cpu_time:
            self.cpu_time = sample
            self.last_activity = now
        # This is a lack-of-activity test, reset by real CPU work or output.
        # A process actively decoding or computing a pose has no deadline.
        if now - self.last_activity >= SETTINGS["idle_process_seconds"]:
            raise RuntimeError("Процесс " + os.path.basename(self.command[0])
                               + " перестал отвечать. Повторите обработку.")

    def pump(self):
        self.check()
        if os.name == "nt":
            try:
                channel, chunk = self.events.get(timeout=.2)
            except Empty:
                pass
            else:
                self._receive(channel, chunk)
        else:
            for key, _ in self.selector.select(.2):
                chunk = os.read(key.fd, 65536)
                if not chunk:
                    self.selector.unregister(key.fileobj)
                self._receive(key.data, chunk)
        self._check_liveness()

    def _receive(self, channel, chunk):
        if not chunk:
            self.eof.add(channel)
            return
        self.last_activity = time.monotonic()
        buffer = self.buffers[channel]
        buffer.extend(chunk)
        if channel == "stderr":
            while b"\n" in buffer:
                index = buffer.index(b"\n")
                line = bytes(buffer[:index]).decode(errors="replace")
                del buffer[:index + 1]
                self.stderr.append(line)
                if self.on_stderr:
                    self.on_stderr(line)
            if len(buffer) > 16384:
                del buffer[:-16384]

    def line(self):
        buffer = self.buffers["stdout"]
        while b"\n" not in buffer and "stdout" not in self.eof:
            if len(buffer) > 16384:
                raise RuntimeError("Неожиданный ответ обработчика.")
            self.pump()
        end = buffer.index(b"\n") + 1 if b"\n" in buffer else len(buffer)
        data = bytes(buffer[:end])
        del buffer[:end]
        return data

    def read(self, size=None):
        buffer = self.buffers["stdout"]
        while (size is None or len(buffer) < size) and "stdout" not in self.eof:
            self.pump()
        end = len(buffer) if size is None else size
        data = bytes(buffer[:end])
        del buffer[:end]
        return data

    def send(self, data):
        self.check()
        self.process.stdin.write(data)
        self.process.stdin.flush()

    def require_exit(self):
        while self.process.poll() is None or "stderr" not in self.eof:
            self.pump()
        if self.process.returncode != 0:
            detail = (self.buffers["stderr"].decode(errors="replace").strip()
                      or (self.stderr[-1] if self.stderr else ""))
            raise RuntimeError(f"{os.path.basename(self.command[0])}: {detail[-350:] or self.process.returncode}")


def probe(path, check):
    command = [tool("ffprobe"), "-v", "error", "-select_streams", "V:0",
               "-show_entries", "stream=nb_frames,duration:format=duration", "-of", "json", str(path)]
    with PipeProcess(command, check) as process:
        output = process.read()
        process.require_exit()
        metadata = json.loads(output)
    streams = metadata.get("streams", [])
    if not streams:
        raise ValueError("В файле нет видеодорожки.")
    stream = streams[0]
    try:
        frames = int(stream.get("nb_frames", 0))
    except ValueError:
        frames = 0
    try:
        seconds = float(stream.get("duration", metadata.get("format", {}).get("duration", 0)))
    except ValueError:
        seconds = 0
    return frames, seconds


class Decoder:
    def __init__(self, path, check):
        self.time_base = None
        self.timestamps = deque()
        command = [tool("ffmpeg"), "-nostdin", "-hide_banner", "-loglevel", "info",
                   "-filter_threads", "1", "-threads", "2", "-i", str(path), "-map", "0:V:0",
                   "-vf", "scale='min(720,iw)':'min(720,ih)':force_original_aspect_ratio=decrease,"
                   "setsar=1,format=rgb24,showinfo=checksum=0",
                   "-fps_mode", "passthrough", "-c:v", "ppm", "-threads:v", "1",
                   "-f", "image2pipe", "pipe:1"]
        self.pipe = PipeProcess(command, check, on_stderr=self._timestamp)

    def _timestamp(self, line):
        if "showinfo" not in line:
            return
        base = re.search(r"config in time_base: (\d+/\d+)", line)
        if base:
            self.time_base = Fraction(base[1])
        frame = re.search(r"\bn:\s*(\d+)\s+pts:\s*(-?\d+)", line)
        if frame and self.time_base:
            self.timestamps.append((int(frame[1]), int(frame[2]) * self.time_base))

    def __enter__(self):
        self.pipe.__enter__()
        return self

    def __exit__(self, *args):
        self.pipe.__exit__(*args)

    def frames(self):
        index = 0
        while True:
            header = self.pipe.line()
            if not header:
                break
            if header != b"P6\n":
                raise ValueError("Не удалось прочитать кадр видео.")
            width, height = map(int, self.pipe.line().split())
            if not (8 <= width <= 720 and 8 <= height <= 720) or self.pipe.line().strip() != b"255":
                raise ValueError("Некорректный размер кадра.")
            size = width * height * 3
            pixels = self.pipe.read(size)
            if len(pixels) != size:
                raise ValueError("Видео оборвалось при чтении кадра.")
            while not self.timestamps and "stderr" not in self.pipe.eof:
                self.pipe.pump()
            if not self.timestamps:
                raise ValueError("У кадра отсутствует временная метка.")
            number, pts = self.timestamps.popleft()
            if number != index:
                raise ValueError("Нарушена последовательность кадров или видео меняет разрешение.")
            yield float(pts), width, height, pixels
            index += 1
        self.pipe.require_exit()
