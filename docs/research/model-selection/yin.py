import numpy as np


def lowpass_decimate(x, factor, taps=63):
    if factor == 1:
        return x
    n = np.arange(taps) - (taps - 1) / 2
    h = np.sinc(n / factor * 0.9) * 0.9 / factor * np.hamming(taps)
    h /= h.sum()
    return np.convolve(x, h, mode="same")[::factor]


def yin(x, sr, frame, hop, fmin=65.0, fmax=1100.0, threshold=0.15):
    """Own YIN (de Cheveigne and Kawahara 2002, steps 1 to 5).

    Returns times (frame center), hz, confidence = 1 - d'(tau), rms.
    """
    tau_max = int(np.ceil(sr / fmin))
    tau_min = max(2, int(np.floor(sr / fmax)))
    w = frame - tau_max
    assert w > 0
    n_frames = 1 + (len(x) - frame) // hop
    idx = np.arange(frame)[None, :] + hop * np.arange(n_frames)[:, None]
    hz = np.zeros(n_frames)
    conf = np.zeros(n_frames)
    rms = np.zeros(n_frames)
    nfft = 1 << int(np.ceil(np.log2(frame + w)))
    for s in range(0, n_frames, 2048):
        f = x[idx[s:s + 2048]].astype(np.float64)
        rms[s:s + len(f)] = np.sqrt((f * f).mean(axis=1))
        spec_all = np.fft.rfft(f, nfft, axis=1)
        spec_head = np.fft.rfft(f[:, :w], nfft, axis=1)
        cross = np.fft.irfft(spec_all * np.conj(spec_head), nfft, axis=1)[:, :tau_max + 1]
        csum = np.concatenate([np.zeros((len(f), 1)), np.cumsum(f * f, axis=1)], axis=1)
        taus = np.arange(tau_max + 1)
        energy_shift = csum[:, taus + w] - csum[:, taus]
        d = energy_shift[:, :1] + energy_shift - 2 * cross
        d[:, 0] = 0
        running = np.cumsum(d[:, 1:], axis=1)
        dn = np.ones_like(d)
        dn[:, 1:] = d[:, 1:] * taus[1:] / np.maximum(running, 1e-20)
        for i in range(len(f)):
            c = dn[i]
            tau = -1
            t = tau_min
            while t < tau_max:
                if c[t] < threshold:
                    while t + 1 < tau_max and c[t + 1] < c[t]:
                        t += 1
                    tau = t
                    break
                t += 1
            if tau < 0:
                tau = tau_min + int(np.argmin(c[tau_min:tau_max]))
            if 0 < tau < tau_max:
                a, b, cc = c[tau - 1], c[tau], c[tau + 1]
                den = a - 2 * b + cc
                shift = 0.5 * (a - cc) / den if den > 0 else 0.0
                shift = min(max(shift, -1.0), 1.0)
                best = b - 0.25 * (a - cc) * shift
            else:
                shift, best = 0.0, c[tau]
            hz[s + i] = sr / (tau + shift)
            conf[s + i] = 1.0 - best
    times = (np.arange(n_frames) * hop + frame / 2) / sr
    return times, hz, np.clip(conf, 0.0, 1.0), rms


def cents(a, b):
    return 1200.0 * np.log2(a / b)
