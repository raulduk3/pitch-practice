import numpy as np
from yin import cents, yin
SR = 44100
def glide(f_start, f_end, seconds):
    t = np.arange(int(SR * seconds)) / SR
    f = f_start * (f_end / f_start) ** (t / seconds)
    phase = 2 * np.pi * np.cumsum(f) / SR
    x = sum(a * np.sin(k * phase) for k, a in enumerate([1.0, 0.8, 0.9, 0.5, 0.35, 0.25, 0.15, 0.1], start=1))
    return 0.5 * x / np.max(np.abs(x)), lambda tt: f_start * (f_end / f_start) ** (tt / seconds)
frame, hop = 2048, 441
w = frame - int(np.ceil(SR / 65.0))
for a, b, s in ((110.0, 880.0, 6.0), (880.0, 110.0, 3.0)):
    x, truth = glide(a, b, s)
    t, hz, conf, _ = yin(x, SR, frame, hop)
    start = t - frame / 2 / SR
    for name, stamp in (("frame_center", t), ("start_plus_half_of_w_plus_tau", start + (w + SR / hz) / 2 / SR), ("start_plus_half_w", start + w / 2 / SR)):
        e = cents(hz, truth(stamp))
        print(a, b, s, name, "median", round(float(np.median(e)), 2), "mean_abs", round(float(np.mean(np.abs(e))), 2), "max_abs", round(float(np.max(np.abs(e))), 2))
