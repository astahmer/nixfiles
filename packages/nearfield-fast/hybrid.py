"""Keep Inworld audio; use aligned Nearfield output only as a gate."""
from concurrent.futures import ThreadPoolExecutor
import numpy as np

RATE = 48000
FRAME = 960  # 20 ms at 48 kHz
DETECT = 320  # same time at 16 kHz
PREROLL = 2
HOLD = 3
ON_DB, OFF_DB = -52, -57
EMPTY = np.empty(0, np.float32)

class Gate:
    def __init__(self):
        self.voice = EMPTY
        self.detector = EMPTY
        self.pending = []
        self.on = False
        self.attack = 0
        self.hold = 0
        self.last = 0.
        self.ramp = np.linspace(0, 1, 240, endpoint=False, dtype=np.float32)

    def push(self, voice, detector):
        self.voice = np.concatenate((self.voice, voice))
        self.detector = np.concatenate((self.detector, detector))
        result = []
        count = min(len(self.voice)//FRAME, len(self.detector)//DETECT)
        for i in range(count):
            earliest = i*FRAME
            z = self.detector[i*DETECT:(i+1)*DETECT]
            db = 10*np.log10(float(np.mean(z*z))+1e-12)
            if self.on:
                self.hold = HOLD if db >= OFF_DB else self.hold-1
                self.on = self.hold > 0
            else:
                self.attack = self.attack+1 if db >= ON_DB else 0
                if self.attack >= 2:
                    self.on, self.hold, self.attack = True, HOLD, 0
                    self.pending = [(s, True) for s, _ in self.pending]
            self.pending.append((self.voice[earliest:earliest+FRAME], self.on))
            if len(self.pending) > PREROLL:
                x, opened = self.pending.pop(0)
                gain = float(opened)
                y = x*gain
                if gain != self.last:
                    y[:len(self.ramp)] = x[:len(self.ramp)]*(self.last+(gain-self.last)*self.ramp)
                self.last = gain
                result.append(y)
        self.voice = self.voice[count*FRAME:]
        self.detector = self.detector[count*DETECT:]
        if len(self.voice) > RATE or len(self.detector) > RATE//3:
            raise RuntimeError("Audio and detector alignment lost")
        return np.concatenate(result) if result else EMPTY

class Hybrid:
    def __init__(self, primary, audio, pool):
        self.primary = primary
        self.pool = pool
        self.near = audio.nearfield.Nearfield(model="fast", post=audio.nearfield.Post(tilt_db=-1.5))
        self.down = audio.soxr.ResampleStream(48000, 16000, 1, quality="LQ")
        self.gate = Gate()

    def detect(self, mono):
        x = self.down.resample_chunk(mono)
        return self.near.process(x) if len(x) else x

    def process(self, mono):
        evidence = self.pool.submit(self.detect, mono)
        speech = self.primary.process(mono)
        return self.gate.push(speech, evidence.result())

def check_gate():
    gate = Gate()
    voice = np.full(FRAME, .12, dtype=np.float32)
    def step(db):
        return gate.push(voice, np.full(DETECT, 10**(db/20), dtype=np.float32))
    assert all(not np.any(step(-75)) for _ in range(10))
    assert not np.any(step(-25))
    onset = step(-25)
    assert np.all(onset[:240] < .12) and np.allclose(onset[240:], voice[240:])
    assert np.allclose(step(-25), voice)
    for _ in range(8):
        end = step(-75)
    assert not np.any(end)
    assert len(gate.pending) == PREROLL
    print("Gate regression: rejects quiet detector, preserves onset, closes after speech", flush=True)
