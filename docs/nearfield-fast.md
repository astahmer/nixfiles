# Nearfield Fast on macOS

The Apple Silicon Mac Home Manager profile installs the app and opens it at
login. Apply the profile with `nixapply`. Allow **Nearfield Fast** to use the
microphone when macOS asks. This app opens the microphone while running, but
processes audio locally in memory and does not record or transmit it.

On the MacBook profile the default is the hybrid engine: Inworld supplies the
audio and Nearfield Fast decides when to pass it to BlackHole. The detector
looks ahead briefly to keep the start of sentences. The hybrid runs until
paused or quit; there is no timed switch back. If it cannot keep up on
startup or repeatedly drops audio, it switches to standalone Fast. Both
models and binary wheels are pinned in Nix and run offline. Set
`services.nearfieldFast.enableHybrid = false;` to use only Fast.

The **NF** menu shows the status and lets you pause, start, or quit. If no
virtual audio device is installed, install the official
[BlackHole 2ch driver](https://existential.audio/blackhole/) once with admin
permission, then select **Start** in the menu. Standalone Home Manager does not
install drivers into the system audio directory. The module does not restart
Core Audio or change the default input or output.

In Meet, Zoom, or Discord, choose **BlackHole 2ch** for the microphone and the
headphones you actually use for output. Never select BlackHole as speaker output:
it is the shared audio bus carrying the filtered microphone. Prefer the
MacBook's built-in mic; the app falls back to a physical input on other Macs.
For a first test, do not run the old Voice-AB live launcher at the same time.
If a calling app has its own noise reduction, turn it off when testing BlackHole
so it does not filter the already-processed microphone a second time.
The engine buffers the model’s uneven output before handing it to BlackHole.
Its self-test runs the real pipeline on synthetic input and checks that
BlackHole-sized reads stay fed through short scheduling stalls.

Set `services.nearfieldFast.enable = false;` in the Mac profile to disable it.
If you also want to stop the currently running session, use **Quit Nearfield**
from the NF menu. Linux profiles are unchanged.
