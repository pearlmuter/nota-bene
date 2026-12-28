"""Decode local media and extract a compact, timestamped Basic Pitch take."""
import json
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np
import onnxruntime as ort
from scipy.ndimage import median_filter
from scipy.signal import find_peaks

RATE = 22050
HOP = 256


def predict(samples):
    model = next(Path(sys.prefix).glob("lib/python*/site-packages/basic_pitch/saved_models/*/nmp.onnx"))
    config = ort.SessionOptions()
    config.intra_op_num_threads = 3
    session = ort.InferenceSession(str(model), config, providers=["CPUExecutionProvider"])
    # Discard both window edges and retain the middle 140 frames.
    padded = np.pad(samples, (16 * HOP, 43844))
    chunks = []
    for i in range(0, len(samples), 140 * HOP):
        audio = padded[i:i+43844].reshape(1, -1, 1)
        frames, onsets = session.run(["StatefulPartitionedCall:1", "StatefulPartitionedCall:2"],
                                     {session.get_inputs()[0].name: audio})
        chunks.append(np.stack([frames[0, 16:-16], onsets[0, 16:-16]]))
    return np.concatenate(chunks, axis=1)[:, :len(samples)//HOP]


def decode(path, start, length, stereo=False):
    ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
    data = subprocess.check_output([ffmpeg, "-v", "error", "-nostdin", "-ss", str(start),
                                    "-i", str(Path(path).resolve()), "-t", str(length), "-vn",
                                    "-ar", str(44100 if stereo else RATE), "-ac", "2" if stereo else "1", "-f", "f32le", "-"])
    samples = np.frombuffer(data, dtype=np.float32)
    return samples.reshape(-1, 2).T if stereo else samples


def detect(path, start, length, mono):
    return detect_samples(decode(path, start, length), start, mono)


def detect_samples(samples, start, mono):
    if len(samples) < RATE / 12:
        return []
    frames, onsets = predict(samples)
    smooth = median_filter(frames, size=(5, 1))
    active = smooth > (0.24 if mono else 0.31)
    if mono:
        active &= np.arange(88) == np.argmax(smooth, axis=1)[:, None]
    notes = []
    for key, mask in enumerate(active.T):
        edges = np.flatnonzero(np.diff(np.r_[False, mask, False]))
        peaks = find_peaks(onsets[:, key], height=.55, prominence=.22, distance=9)[0]
        for left, right in edges.reshape(-1, 2):
            cuts = [left, *peaks[(peaks > left+7) & (peaks < right-6)], right]
            for a, b in zip(cuts, cuts[1:]):
                if b-a >= 6:
                    notes.append(dict(p=key+21, time=round(start+a*HOP/RATE, 4),
                                      duration=round((b-a)*HOP/RATE, 4),
                                      confidence=round(float(frames[a:b, key].mean()), 3)))
    return sorted(notes, key=lambda n: n["time"])


if __name__ == "__main__":
    print(json.dumps(detect(sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]=="mono")))
