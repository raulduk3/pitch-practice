import json
import sys
import time

import librosa
import numpy as np
import soundfile as sf

from yin import cents, lowpass_decimate, yin

FMIN, FMAX = 65.0, 1100.0
GATE_DBFS = -50.0
THRESHOLDS = [0.5, 0.6, 0.7, 0.75, 0.8, 0.85, 0.9]


def mono(path):
    x, sr = sf.read(path, dtype="float64", always_2d=True)
    assert sr == 44100
    return x.mean(axis=1)


def own(x, factor, frame, hop):
    t0 = time.perf_counter()
    y = lowpass_decimate(x, factor)
    t, hz, conf, rms = yin(y, 44100 // factor, frame, hop, FMIN, FMAX, 0.15)
    conf = np.where(20 * np.log10(np.maximum(rms, 1e-12)) < GATE_DBFS, 0.0, conf)
    return t, hz, conf, time.perf_counter() - t0


def pyin(x):
    t0 = time.perf_counter()
    f0, flag, prob = librosa.pyin(x, fmin=FMIN, fmax=FMAX, sr=44100, frame_length=2048, hop_length=441, center=True)
    return librosa.times_like(f0, sr=44100, hop_length=441), f0, flag, time.perf_counter() - t0


def on_grid(t_ref, t, values):
    i = np.clip(np.searchsorted(t, t_ref), 1, len(t) - 1)
    i = np.where(np.abs(t[i - 1] - t_ref) < np.abs(t[i] - t_ref), i - 1, i)
    return values[i]


def compare(ref_hz, ref_voiced, hz, voiced):
    both = ref_voiced & voiced
    err = cents(hz[both], ref_hz[both])
    octave = np.abs(np.abs(err) - 1200) < 50
    return {"reference_voiced_frames": int(ref_voiced.sum()),
            "voicing_recall": round(float(both.sum() / max(ref_voiced.sum(), 1)), 3),
            "voicing_false_alarm": round(float((voiced & ~ref_voiced).sum() / max((~ref_voiced).sum(), 1)), 3),
            "pitch_within_50_cents": round(float(np.mean(np.abs(err) < 50)), 3) if len(err) else None,
            "pitch_within_25_cents": round(float(np.mean(np.abs(err) < 25)), 3) if len(err) else None,
            "octave_errors": round(float(np.mean(octave)), 4) if len(err) else None,
            "median_abs_cents": round(float(np.median(np.abs(err))), 2) if len(err) else None}


def main():
    label, stem_path = sys.argv[1], sys.argv[2]
    ref_path = sys.argv[3] if len(sys.argv) > 3 else None
    stem = mono(stem_path)
    out = {"label": label, "seconds": round(len(stem) / 44100, 1)}
    t_p, f_p, v_p, cost_p = pyin(stem)
    f_p = np.nan_to_num(f_p, nan=1.0)
    out["pyin_on_stem_seconds"] = round(cost_p, 1)
    out["pyin_on_stem_voiced_share"] = round(float(v_p.mean()), 3)
    if ref_path:
        ref = mono(ref_path)[:len(stem)]
        t_r, f_r, v_r, _ = pyin(ref)
        f_r = np.nan_to_num(f_r, nan=1.0)
        n = min(len(t_r), len(t_p))
        out["pyin_on_stem_against_pyin_on_clean_vocal"] = compare(f_r[:n], v_r[:n], f_p[:n], v_p[:n])
    for name, factor, frame, hop in (("44100/2048/441", 1, 2048, 441), ("22050/1024/221", 2, 1024, 221)):
        t, hz, conf, cost = own(stem, factor, frame, hop)
        entry = {"own_yin_seconds_prototype": round(cost, 1), "by_confidence_threshold": {}}
        hz_g, conf_g = on_grid(t_p, t, hz), on_grid(t_p, t, conf)
        for c in THRESHOLDS:
            row = {"voiced_share": round(float((conf_g >= c).mean()), 3),
                   "against_pyin_on_same_stem": compare(f_p, v_p, hz_g, conf_g >= c)}
            if ref_path:
                hz_r, conf_r = on_grid(t_r, t, hz), on_grid(t_r, t, conf)
                row["against_pyin_on_clean_vocal"] = compare(f_r, v_r, hz_r, conf_r >= c)
            entry["by_confidence_threshold"][str(c)] = row
        out["own_yin_" + name] = entry
    json.dump(out, sys.stdout, indent=1)


main()
