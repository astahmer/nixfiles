"""Audio runtime adapter for the upstream Nearfield Python streaming API."""

import sys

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


def run(filter_):
    mic, mic_rate, output, output_rate = devices()
    down = soxr.ResampleStream(mic_rate, MODEL_RATE, 1, quality="LQ")
    up = soxr.ResampleStream(MODEL_RATE, output_rate, 1, quality="LQ")
    ready = False
    with sd.InputStream(device=mic, samplerate=mic_rate, channels=1, dtype="float32", latency="low") as source, \
         sd.OutputStream(device=output, samplerate=output_rate, channels=2, dtype="float32", latency="low") as sink:
        while True:
            x, _ = source.read(round(mic_rate * BLOCK_SECONDS))
            audio = down.resample_chunk(x[:, 0])
            if not len(audio):
                continue
            filtered = filter_.process(audio)
            if not len(filtered):
                continue
            samples = up.resample_chunk(filtered)
            if len(samples):
                sink.write(np.repeat(np.clip(samples, -1, 1)[:, None], 2, axis=1))
                if not ready:
                    print("Nearfield Fast ready", flush=True)
                    ready = True


def main():
    filter_ = nearfield.Nearfield(model="fast")
    if sys.argv[1:] == ["--check"]:
        audio = np.zeros(MODEL_RATE, dtype=np.float32)
        filtered = np.concatenate((filter_.process(audio), filter_.flush()))
        assert filtered.shape == audio.shape and np.isfinite(filtered).all()
        assert len(soxr.resample(audio, MODEL_RATE, 48000)) == 48000
        print("Nearfield Fast self-test: OK")
    else:
        run(filter_)


if __name__ == "__main__":
    main()
