"""Audio runtime adapter for the upstream Nearfield Python streaming API."""

import sys
import time
from collections import deque
from threading import Lock

import nearfield
import numpy as np
import sounddevice as sd
import soxr

MODEL_RATE = 16000
BLOCK_SECONDS = 0.04


def devices():
    items = sd.query_devices()
    output = next(
        (i for i, d in enumerate(items)
         if d["name"] == "BlackHole 2ch" and d["max_output_channels"] >= 2),
        None,
    )
    if output is None:
        print("BlackHole 2ch not found", file=sys.stderr, flush=True)
        sys.exit(2)

    physical = [
        i for i, d in enumerate(items)
        if d["max_input_channels"] > 0
        and not any(word in d["name"].lower() for word in
                    ("blackhole", "background music", "hue sync", "parrot"))
    ]
    builtin = next((i for i in physical if "macbook" in items[i]["name"].lower()), None)
    if not physical:
        sys.exit(3)
    current = sd.default.device[0]
    mic = builtin if builtin is not None else (current if current in physical else physical[0])
    return mic, int(items[mic]["default_samplerate"]), output, int(items[output]["default_samplerate"])


class OutputBuffer:
    """Hold processed mono frames while BlackHole pulls at its own clock rate."""

    def __init__(self, rate):
        self.target = round(rate * 0.1)
        self.capacity = round(rate * 0.3)
        self.chunks = deque()
        self.pending = 0
        self.primed = False
        self.underruns = 0
        self.overruns = 0
        self.lock = Lock()

    def push(self, samples):
        if not len(samples):
            return
        with self.lock:
            self.chunks.append(samples)
            self.pending += len(samples)
            if self.pending > self.capacity:
                self.overruns += 1
                while self.pending > self.target and len(self.chunks) > 1:
                    self.pending -= len(self.chunks.popleft())

    def pull(self, output):
        output.fill(0)
        with self.lock:
            if not self.primed:
                if self.pending < self.target:
                    return
                self.primed = True
            pos = 0
            while pos < len(output) and self.chunks:
                chunk = self.chunks.popleft()
                count = min(len(chunk), len(output) - pos)
                output[pos:pos + count] = chunk[:count, None]
                self.pending -= count
                pos += count
                if count < len(chunk):
                    self.chunks.appendleft(chunk[count:])
            if pos < len(output):
                self.underruns += 1
                self.primed = False


def pipeline(filter_, mic_rate, output_rate):
    down = soxr.ResampleStream(mic_rate, MODEL_RATE, 1, quality="LQ")
    up = soxr.ResampleStream(MODEL_RATE, output_rate, 1, quality="LQ")

    def process(mono):
        audio = down.resample_chunk(mono)
        filtered = filter_.process(audio) if len(audio) else audio
        return up.resample_chunk(filtered) if len(filtered) else filtered

    return process


def run(filter_):
    mic, mic_rate, output, output_rate = devices()
    process = pipeline(filter_, mic_rate, output_rate)
    buffer = OutputBuffer(output_rate)
    hardware_underflows = 0
    input_overflows = 0
    started = time.monotonic()
    report = True

    def send(out, frames, timing, status):
        nonlocal hardware_underflows
        if status.output_underflow:
            hardware_underflows += 1
        buffer.pull(out)

    ready = False
    with sd.InputStream(device=mic, samplerate=mic_rate, channels=1, dtype="float32", latency="low") as source, \
         sd.OutputStream(device=output, samplerate=output_rate, channels=2, dtype="float32", latency="high", callback=send):
        while True:
            x, overflow = source.read(round(mic_rate * BLOCK_SECONDS))
            input_overflows += int(overflow)
            samples = process(x[:, 0])
            buffer.push(np.clip(samples, -1, 1))
            if buffer.primed and not ready:
                print("Nearfield Fast ready", flush=True)
                ready = True
            if report and time.monotonic() - started >= 15:
                print(f"Nearfield 15 s: input overruns={input_overflows}, output FIFO gaps={buffer.underruns}, "
                      f"FIFO overruns={buffer.overruns}, CoreAudio output gaps={hardware_underflows}", flush=True)
                report = False


def check_buffer(filter_):
    rate = 48000
    process = pipeline(filter_, rate, rate)
    source = np.sin(np.arange(rate * 4, dtype=np.float64) * (2 * np.pi * 440 / rate)).astype(np.float32)
    buffer = OutputBuffer(rate)
    out = np.empty((480, 2), dtype=np.float32)
    pending = []
    unsmoothed = 0
    unsmoothed_gaps = 0
    active = False
    for tick in range(400):
        # The real resampling + model pipeline produces variable chunks every
        # 40 ms. A periodic 30 ms scheduling stall delays their delivery.
        if tick % 4 == 0:
            samples = process(source[tick * 480:(tick + 4) * 480])
            pending.append((tick + (3 if tick % 32 == 0 else 0), samples))
        while pending and pending[0][0] <= tick:
            samples = pending.pop(0)[1]
            buffer.push(samples)
            unsmoothed += len(samples)
            active |= bool(len(samples))
        buffer.pull(out)
        assert np.isfinite(out).all() and np.array_equal(out[:, 0], out[:, 1])
        if active and unsmoothed < len(out):
            unsmoothed_gaps += 1
        unsmoothed = max(0, unsmoothed - len(out))
    assert buffer.primed and buffer.underruns == 0 and buffer.overruns == 0
    assert unsmoothed_gaps > 0
    print(f"Nearfield buffer test: 0 gaps, unbuffered simulation: {unsmoothed_gaps} gaps")


def main():
    # Keep separation and leveling intact; restore some consonant detail.
    filter_ = nearfield.Nearfield(model="fast", post=nearfield.Post(tilt_db=-1.5))
    if sys.argv[1:] == ["--check"]:
        audio = np.zeros(MODEL_RATE, dtype=np.float32)
        filtered = np.concatenate((filter_.process(audio), filter_.flush()))
        assert filtered.shape == audio.shape and np.isfinite(filtered).all()
        assert len(soxr.resample(audio, MODEL_RATE, 48000)) == 48000
        filter_.reset()
        check_buffer(filter_)
        print("Nearfield Fast self-test: OK")
    else:
        run(filter_)


if __name__ == "__main__":
    main()
