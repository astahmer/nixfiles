from queue import Full, Queue
import time

import numpy as np
import sounddevice as sd

def run(audio, trial, duration=None, dry=False):
    mic, mic_rate, sink, sink_rate = audio.devices()
    if (mic_rate, sink_rate) != (48000, 48000):
        raise RuntimeError(f"Trial expects 48 kHz on both devices, got {mic_rate}, {sink_rate}")
    q = Queue(maxsize=12)
    out = audio.OutputBuffer(sink_rate)
    out.target = round(sink_rate * .16)
    out.capacity = round(sink_rate * .40)
    input_drop = 0
    queue_drop = 0
    output_drop = 0
    max_queue = 0
    observed = 0
    wall = []
    started = time.monotonic()
    def capture(indata, frames, timing, status):
        nonlocal input_drop, queue_drop, max_queue
        input_drop += int(status.input_overflow)
        try:
            q.put_nowait(indata[:, 0].copy())
            max_queue = max(max_queue, q.qsize())
        except Full:
            queue_drop += 1
    def output(outdata, frames, timing, status):
        nonlocal output_drop
        output_drop += int(status.output_underflow)
        out.pull(outdata)
    def report(where):
        p95 = 1000 * np.percentile(wall, 95) if wall else float('inf')
        print(f"{where}: input_overruns={input_drop}, capture_queue_drops={queue_drop}, FIFO_gaps={out.underruns}, FIFO_overruns={out.overruns}, "
              f"hardware_gaps={output_drop}, max_capture_queue={max_queue}, p95={p95:.1f}ms, "
              f"processed_s={observed/48000:.1f}", flush=True)
    from contextlib import nullcontext
    playback = nullcontext() if dry else sd.OutputStream(device=sink, samplerate=sink_rate,
                  channels=2, dtype="float32", latency="high", callback=output)
    ready = False
    report_at = started + 15
    bad_windows = 0
    prior_losses = 0
    with playback, sd.InputStream(device=mic, samplerate=mic_rate, channels=1,
              blocksize=1920, dtype="float32", latency="high", callback=capture):
        while duration is None or time.monotonic() - started < duration:
            data = q.get(timeout=2)
            before = time.monotonic()
            samples = trial.process(data)
            if dry:
                assert np.isfinite(samples).all()
            else:
                out.push(np.clip(samples, -1, 1))
            wall.append(time.monotonic() - before)
            observed += len(samples)
            if not dry and out.primed and not ready:
                print("Hybrid READY on BlackHole", flush=True)
                ready = True
            if not dry and time.monotonic() >= report_at:
                report("Hybrid stream")
                losses = input_drop + queue_drop + out.underruns + out.overruns + output_drop
                bad_windows = bad_windows + 1 if losses - prior_losses >= 3 else 0
                if bad_windows >= 2:
                    raise RuntimeError("Audio repeatedly fell behind")
                prior_losses = losses
                wall.clear()
                report_at = time.monotonic() + 15
    if dry:
        report("Hybrid live-capture preflight")
        if input_drop or queue_drop or max_queue > 6 or observed / 48000 < duration * .9:
            raise RuntimeError("Still dropping audio; leaving Nearfield in place")
