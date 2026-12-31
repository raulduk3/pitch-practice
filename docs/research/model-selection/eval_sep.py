import json
import sys

import numpy as np
import soundfile as sf


def load(path):
    x, sr = sf.read(path, dtype="float64", always_2d=True)
    assert sr == 44100, (path, sr)
    return x


def lag_of(a, b, span=44100 * 40):
    """Samples that b is late against a (b[n + lag] matches a[n])."""
    start = 44100 * 20
    am = a[start:start + span].mean(axis=1)
    bm = b[start:start + span].mean(axis=1)
    n = 1 << int(np.ceil(np.log2(len(am) + len(bm))))
    c = np.fft.irfft(np.conj(np.fft.rfft(am, n)) * np.fft.rfft(bm, n), n)
    k = int(np.argmax(c))
    return k if k < n // 2 else k - n


def shift(x, lag):
    if lag > 0:
        return x[lag:]
    if lag < 0:
        return np.concatenate([np.zeros((-lag, x.shape[1])), x])
    return x


def db(p):
    return float(10 * np.log10(max(p, 1e-30)))


def sdr(ref, est):
    n = min(len(ref), len(est))
    ref, est = ref[:n], est[:n]
    return db(np.sum(ref ** 2) / np.sum((ref - est) ** 2))


def si_sdr(ref, est):
    n = min(len(ref), len(est))
    r, e = ref[:n].ravel(), est[:n].ravel()
    a = np.dot(e, r) / np.dot(r, r)
    return db(np.sum((a * r) ** 2) / np.sum((e - a * r) ** 2))


def main():
    mix = load(sys.argv[1])
    inst = load(sys.argv[2])
    lag_inst = lag_of(mix, inst)
    inst = shift(inst, lag_inst)
    n = min(len(mix), len(inst))
    ref_voc = mix[:n] - inst[:n]
    out = {"reference": {"instrumental_lag_samples": lag_inst,
                         "vocal_reference_rms_dbfs": db(np.mean(ref_voc ** 2)),
                         "mix_rms_dbfs": db(np.mean(mix ** 2))}}
    frame = 44100
    e = np.array([np.mean(ref_voc[i:i + frame] ** 2) for i in range(0, n - frame, frame)])
    m = np.array([np.mean(mix[i:i + frame] ** 2) for i in range(0, n - frame, frame)])
    out["reference"]["quietest_5_seconds_reference_minus_mix_db"] = [round(db(a / b), 1) for a, b in sorted(zip(e, m), key=lambda p: p[0] / max(p[1], 1e-30))[:5]]
    out["candidates"] = {}
    first = None
    for spec in sys.argv[3:]:
        name, voc_path, acc_path = spec.split("=")[0], *spec.split("=")[1].split(",")
        v = load(voc_path)
        a = load(acc_path)
        lag = lag_of(mix, v + a)
        v, a = shift(v, lag), shift(a, lag)
        k = min(n, len(v))
        res = {"lag_samples": lag,
               "vocals_sdr_db": round(sdr(ref_voc[:k], v[:k]), 2),
               "vocals_si_sdr_db": round(si_sdr(ref_voc[:k], v[:k]), 2),
               "accompaniment_sdr_db": round(sdr(inst[:k], a[:k]), 2),
               "accompaniment_si_sdr_db": round(si_sdr(inst[:k], a[:k]), 2),
               "sum_against_mix_sdr_db": round(sdr(mix[:k], v[:k] + a[:k]), 2)}
        if first is None:
            first = (name, v)
        else:
            res[f"vocals_against_{first[0]}_sdr_db"] = round(sdr(first[1][:k], v[:k]), 2)
        out["candidates"][name] = res
    json.dump(out, sys.stdout, indent=1)


main()
