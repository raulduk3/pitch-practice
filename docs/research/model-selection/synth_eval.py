import json
import sys
import time

import numpy as np

from yin import cents, lowpass_decimate, yin

SR = 44100
RNG = np.random.default_rng(7)


def harmonic(phase, kind):
    if kind == "sine":
        return np.sin(phase)
    out = np.zeros_like(phase)
    weights = {"voice": [1.0, 0.8, 0.9, 0.5, 0.35, 0.25, 0.15, 0.1],
               "weak_fundamental": [0.1, 1.0, 0.8, 0.6, 0.4, 0.3, 0.2, 0.1]}[kind]
    for k, a in enumerate(weights, start=1):
        out += a * np.sin(k * phase)
    return out / np.max(np.abs(out))


def tone(f0, seconds, kind):
    t = np.arange(int(SR * seconds)) / SR
    return 0.5 * harmonic(2 * np.pi * f0 * t, kind)


def glide(f_start, f_end, seconds, kind):
    t = np.arange(int(SR * seconds)) / SR
    f = f_start * (f_end / f_start) ** (t / seconds)
    phase = 2 * np.pi * np.cumsum(f) / SR
    return 0.5 * harmonic(phase, kind), lambda tt: f_start * (f_end / f_start) ** (tt / seconds)


def vibrato(f0, depth_cents, rate, seconds, kind):
    t = np.arange(int(SR * seconds)) / SR
    f = f0 * 2 ** (depth_cents / 1200 * np.sin(2 * np.pi * rate * t))
    phase = 2 * np.pi * np.cumsum(f) / SR
    return 0.5 * harmonic(phase, kind), lambda tt: f0 * 2 ** (depth_cents / 1200 * np.sin(2 * np.pi * rate * tt))


def add_noise(x, snr_db):
    p = np.mean(x * x)
    return x + RNG.normal(0, np.sqrt(p / 10 ** (snr_db / 10)), len(x))


CONFIGS = [
    {"name": "44100/2048/441", "factor": 1, "frame": 2048, "hop": 441},
    {"name": "22050/1024/221", "factor": 2, "frame": 1024, "hop": 221},
    {"name": "22050/2048/221", "factor": 2, "frame": 2048, "hop": 221},
    {"name": "14700/1024/147", "factor": 3, "frame": 1024, "hop": 147},
]
TONES = [82.41, 110.0, 146.83, 220.0, 329.63, 440.0, 523.25, 659.25, 880.0, 1046.5]


def run(cfg, x, threshold):
    y = lowpass_decimate(x, cfg["factor"])
    return yin(y, SR // cfg["factor"], cfg["frame"], cfg["hop"], threshold=threshold)


def stats(err):
    err = np.asarray(err)
    return {"n": int(len(err)), "median": round(float(np.median(err)), 2),
            "mean_abs": round(float(np.mean(np.abs(err))), 2),
            "max_abs": round(float(np.max(np.abs(err))), 2),
            "over_50_cents": int(np.sum(np.abs(err) > 50))}


def main():
    threshold = 0.15
    report = {"threshold": threshold, "fmin": 65.0, "fmax": 1100.0, "configs": []}
    for cfg in CONFIGS:
        entry = {"config": cfg["name"], "tones": [], "confidence": {}}
        t0 = time.perf_counter()
        seconds = 0.0
        low_conf = []
        for kind in ("sine", "voice", "weak_fundamental"):
            for snr in (None, 20):
                errs = []
                worst = None
                for f0 in TONES:
                    x = tone(f0, 1.0, kind)
                    if snr is not None:
                        x = add_noise(x, snr)
                    seconds += 1.0
                    _, hz, conf, _ = run(cfg, x, threshold)
                    e = cents(hz, f0)
                    errs.extend(e)
                    low_conf.append(float(conf.min()))
                    m = float(np.max(np.abs(e)))
                    if worst is None or m > worst[1]:
                        worst = (f0, round(m, 2))
                entry["tones"].append({"kind": kind, "snr_db": snr, "cents_error": stats(errs),
                                       "worst_tone_hz": worst[0]})
        entry["confidence"]["min_on_tones"] = round(min(low_conf), 3)

        for kind in ("sine", "voice"):
            x, truth = glide(110.0, 880.0, 6.0, kind)
            times, hz, conf, _ = run(cfg, x, threshold)
            e = cents(hz, truth(times))
            entry[f"glide_110_880_6s_{kind}"] = stats(e)
            seconds += 6.0
        x, truth = glide(880.0, 110.0, 3.0, "voice")
        times, hz, conf, _ = run(cfg, x, threshold)
        entry["glide_880_110_3s_voice"] = stats(cents(hz, truth(times)))
        x, truth = vibrato(440.0, 50.0, 5.5, 3.0, "voice")
        times, hz, conf, _ = run(cfg, x, threshold)
        entry["vibrato_440_50c_5.5hz_voice"] = stats(cents(hz, truth(times)))
        seconds += 6.0
        elapsed = time.perf_counter() - t0

        noise = RNG.normal(0, 0.1, SR * 3)
        _, _, conf_noise, _ = run(cfg, noise, threshold)
        entry["confidence"]["white_noise_p50"] = round(float(np.median(conf_noise)), 3)
        entry["confidence"]["white_noise_p99"] = round(float(np.quantile(conf_noise, 0.99)), 3)
        entry["confidence"]["white_noise_max"] = round(float(conf_noise.max()), 3)
        x = add_noise(tone(220.0, 3.0, "voice"), 0)
        _, hz, conf, _ = run(cfg, x, threshold)
        entry["confidence"]["voice_at_0db_snr_p01"] = round(float(np.quantile(conf, 0.01)), 3)
        entry["voice_at_0db_snr_cents"] = stats(cents(hz, 220.0))
        entry["prototype_seconds_per_audio_second"] = round(elapsed / seconds, 4)
        report["configs"].append(entry)
    json.dump(report, sys.stdout, indent=1)


main()
