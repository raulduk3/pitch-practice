import os
import sys
import time

import numpy as np
import onnxruntime as ort
import soundfile as sf

model, audio, out, provider = sys.argv[1:5]
L = 343980
t0 = time.perf_counter()
sess = ort.InferenceSession(model, providers=[provider] if provider == "CPUExecutionProvider" else [provider, "CPUExecutionProvider"])
t_load = time.perf_counter()
x, sr = sf.read(audio, dtype="float32", always_2d=True)
x = x.T
n = x.shape[1]
ref = x.mean(0)
mean, std = ref.mean(), ref.std()
w = np.minimum(np.arange(1, L + 1), np.arange(L, 0, -1)).astype(np.float32)
voc = np.zeros_like(x)
rest = np.zeros_like(x)
ws = np.zeros(n, dtype=np.float32)
times = []
for off in range(0, n, int(L * 0.75)):
    k = min(L, n - off)
    chunk = np.zeros((1, 2, L), dtype=np.float32)
    chunk[0, :, :k] = (x[:, off:off + k] - mean) / std
    tc = time.perf_counter()
    y = sess.run(None, {sess.get_inputs()[0].name: chunk})[0][0]
    times.append(time.perf_counter() - tc)
    voc[:, off:off + k] += w[:k] * y[3, :, :k]
    rest[:, off:off + k] += w[:k] * y[:3, :, :k].sum(0)
    ws[off:off + k] += w[:k]
os.makedirs(out, exist_ok=True)
sf.write(out + "/vocals.wav", ((voc / ws) * std + mean).T, sr, subtype="PCM_16")
sf.write(out + "/accompaniment.wav", ((rest / ws) * std + mean).T, sr, subtype="PCM_16")
print(f"provider={sess.get_providers()} ort={ort.__version__} load={t_load - t0:.2f} chunks={len(times)} first_chunk={times[0]:.2f} median_chunk={sorted(times)[len(times) // 2]:.2f} total={time.perf_counter() - t0:.2f}")
