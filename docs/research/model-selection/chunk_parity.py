import sys
import numpy as np
import torch
from demucs.pretrained import get_model

L = 343980
x = np.fromfile(sys.argv[1] + ".in.f32", dtype=np.float32).reshape(1, 2, L)
y = np.fromfile(sys.argv[1] + ".out.f32", dtype=np.float32).reshape(8, -1)[:, :L].reshape(4, 2, L)
bag = get_model("htdemucs")
model = bag.models[0].eval()
print("sources", model.sources, "segment", float(model.segment), "samplerate", model.samplerate)
with torch.no_grad():
    ref = model(torch.from_numpy(x)).numpy()[0]
def db(p): return 10 * np.log10(max(p, 1e-30))
for i, name in enumerate(model.sources):
    print(name, "parity sdr", round(db(np.sum(ref[i] ** 2) / np.sum((ref[i] - y[i]) ** 2)), 2))
print("torch sum vs mix", round(db(np.sum(x[0] ** 2) / np.sum((x[0] - ref.sum(0)) ** 2)), 2))
print("coreml sum vs mix", round(db(np.sum(x[0] ** 2) / np.sum((x[0] - y.sum(0)) ** 2)), 2))
for k in range(0, L, L // 8):
    seg = slice(k, k + L // 8)
    print("  part", k // (L // 8), "vocals parity", round(db(np.sum(ref[3][:, seg] ** 2) / np.sum((ref[3][:, seg] - y[3][:, seg]) ** 2)), 2))
