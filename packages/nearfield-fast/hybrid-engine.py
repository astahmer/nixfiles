import importlib.util
import os
import sys
import time

import numpy as np
import torch
import hybrid_audio as callback
from hybrid import Hybrid, ThreadPoolExecutor, check_gate
from inworld import voice_isolation

spec = importlib.util.spec_from_file_location("nearfield_engine", os.environ["NEARFIELD_ENGINE"])
audio = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audio)
pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="nearfield-gate")

class Adapter:
    def __init__(self, model):
        self.model = model
        self.stream = model.stream()

    def process(self, mono):
        with torch.inference_mode():
            x = torch.from_numpy(np.ascontiguousarray(mono))
            return self.stream.push(x).detach().cpu().numpy()

def get_trial():
    torch.set_num_threads(2)
    sample = np.random.default_rng(42).standard_normal(1920).astype(np.float32) * 0.01
    variants = [
        ("mps", "fp32", 96),
        ("mps", "fp16", 96),
        ("mps", "fp16", 48),
        ("cpu", "fp32", 48),
    ]
    for device, precision, cache_frames in variants:
        if device == "mps" and not torch.backends.mps.is_available():
            continue
        try:
            print(f"Preflight: {device} {precision} context={cache_frames} frames", flush=True)
            model = voice_isolation.VoiceIsolator(os.environ["INWORLD_MODEL"],
                mode="streaming", lookahead_frames=2, device=device, precision=precision,
                block_frames=4, cache_frames=cache_frames, window_frames=0)
            test = Hybrid(Adapter(model), audio, pool)
            for _ in range(40):
                test.process(sample)
            duration = []
            seen = 0
            calculate = time.process_time()
            for _ in range(25):
                start = time.perf_counter()
                out = test.process(sample)
                duration.append(time.perf_counter()-start)
                assert np.isfinite(out).all()
                seen += len(out)
            avg, p95 = 1000 * np.array([np.mean(duration), np.percentile(duration, 95)])
            print(f"{device} {precision}: mean={avg:.1f}ms p95={p95:.1f}ms per 40ms; "
                  f"CPU over 1s audio={time.process_time()-calculate:.3f}s; output frames={seen}", flush=True)
            if seen < 48000 * 0.9 or avg >= 37 or p95 >= 50:
                continue
            callback.run(audio, Hybrid(Adapter(model), audio, pool), duration=12, dry=True)
            return Hybrid(Adapter(model), audio, pool), f"{device} {precision} / {cache_frames} frames"
        except Exception as e:
            print(f"{device} {precision}: {type(e).__name__}: {e}", flush=True)
    raise RuntimeError("No Inworld backend kept up with live audio")


def main():
    if "--gate-only" in sys.argv:
        check_gate()
        return
    try:
        # Only one engine opens BlackHole. Close the hybrid streams before falling back.
        trial, device = get_trial()
        print(f"Hybrid LIVE: {device}; no timer", flush=True)
        callback.run(audio, trial)
    except Exception as error:
        print(f"Hybrid unavailable ({error}); switching to Nearfield Fast", flush=True)
    finally:
        pool.shutdown()
    os.execv(os.environ["NEARFIELD_FAST"], [os.environ["NEARFIELD_FAST"]])


if __name__ == "__main__":
    main()
