"""Simulate a phone recording in a room: reverb (RT60 0.6 s), 150 Hz - 7 kHz band, pink noise at 25 dB SNR."""
import sys, os, json, numpy as np, soundfile as sf
from scipy.signal import fftconvolve, butter, sosfilt
E = sys.argv[1]
for pid in sorted(os.listdir(E)):
    d = os.path.join(E, pid)
    if not os.path.exists(os.path.join(d, "gt.json")) or os.path.exists(os.path.join(d, "audio_phone.wav")): continue
    x, sr = sf.read(os.path.join(d, "audio.wav"), dtype="float32")
    rng = np.random.default_rng(abs(hash(pid)) % (2**32))
    n = int(0.9 * sr)
    t = np.arange(n) / sr
    ir = rng.standard_normal(n) * np.exp(-6.91 * t / 0.6)
    ir[0] = 0; ir *= 0.6 / np.sqrt(np.sum(ir ** 2))
    ir[0] = 1.0
    y = fftconvolve(x, ir)[: len(x)]
    sos = butter(4, [150, 7000], btype="band", fs=sr, output="sos")
    y = sosfilt(sos, y)
    # pink noise with Paul Kellet's filter (memory-light)
    from scipy.signal import lfilter
    w = rng.standard_normal(len(y)).astype(np.float32)
    pink = lfilter([0.049922035, -0.095993537, 0.050612699, -0.004408786], [1, -2.494956002, 2.017265875, -0.522189400], w)
    pink *= np.sqrt(np.mean(y ** 2) / np.mean(pink ** 2)) * 10 ** (-25 / 20)
    y = y + pink
    y /= max(1e-9, np.max(np.abs(y))) / 0.9
    sf.write(os.path.join(d, "audio_phone.wav"), y.astype(np.float32), sr, subtype="PCM_16")
    print(pid, flush=True)
