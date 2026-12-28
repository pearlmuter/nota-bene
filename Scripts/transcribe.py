"""Speech cues, stem selection and note alignment for the native clip inspector."""
import json
import re
import sys
from pathlib import Path

import numpy as np
from scipy.signal import resample_poly
from scipy.ndimage import median_filter

from analyze import RATE, HOP, decode, detect_samples


def destination(text):
    names = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
    ordinals = "zeroth first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth".split()
    words = re.findall(r"[a-z]+|[0-9]+", text.lower())
    numbers = {name: i for group in [names, ordinals] for i, name in enumerate(group)}
    numbers.update({"to":2, "too":2, "for":4, "won":1})
    found = {}
    for i, word in enumerate(words):
        key = {"bar":"bar", "measure":"bar", "beat":"beat", "voice":"voice", "voicing":"voice"}.get(word)
        if key is None:
            continue
        before = words[i-1] if i else ""
        after = words[i+1:i+4]
        while after and after[0] in ("number", "the", "is"):
            after.pop(0)
        token = before if before in ordinals else next(iter(after), "")
        if token.isdigit() and len(token) <= 4:
            found[key] = int(token)
        elif token in numbers:
            found[key] = numbers[token]
    return found


def split_cue(samples):
    # Analyze the prefix only. A deliberate pause separates instructions from music.
    segment = samples[:RATE*20]
    width = RATE//50
    power = np.sqrt(np.mean(segment[:len(segment)//width*width].reshape(-1, width)**2, axis=1))
    if not len(power):
        raise ValueError("No audio in that range.")
    voiced = np.flatnonzero(power > max(.002, power.max()*.038))
    gaps = np.flatnonzero(np.diff(voiced) >= 23)
    for i in gaps:
        if voiced[i] - voiced[0] >= 24:
            return (voiced[i]+6)*width, (voiced[i+1]-4)*width
    raise ValueError("Say the bar and voice, pause for one second, then sing.")


def speech(samples):
    import torch
    import whisper
    torch.set_num_threads(4)
    model = Path.home()/".cache/whisper/base.en.pt"
    if not model.is_file():
        raise ValueError("Speech model missing. Run Scripts/setup.sh.")
    prefix, skip = split_cue(samples)
    audio = resample_poly(samples[:prefix], 320, 441).astype("float32")
    result = whisper.load_model(str(model), device="cpu").transcribe(
        audio, language="en", temperature=0, initial_prompt="Music notation. Bar number, beat, first voice, second voice, measure.", fp16=False, condition_on_previous_text=False)
    text = result["text"].strip()
    return text, destination(text), skip


def isolate(samples, stem):
    import torch
    from demucs.apply import apply_model
    from demucs.pretrained import get_model
    torch.set_num_threads(4)
    torch.manual_seed(0)
    model = get_model("htdemucs").eval()
    mix = torch.from_numpy(samples.copy())
    mean, std = mix.mean(), mix.std().clamp_min(1e-5)
    with torch.no_grad():
        stems = apply_model(model, ((mix-mean)/std)[None], shifts=0, split=True,
                            overlap=0.25, device="cpu")[0] * std + mean
    index = model.sources.index("vocals" if stem=="backing" else stem)
    chosen = mix-stems[index] if stem=="backing" else stems[index]
    return resample_poly(chosen.mean(0).numpy(), 1, 2).astype("float32")


def track(samples, start):
    """Independent fundamental-frequency track for legato sung notes."""
    import librosa
    f, voiced, prob = librosa.pyin(samples, fmin=55, fmax=1200, sr=RATE,
                                    frame_length=2048, hop_length=HOP)
    keys = median_filter(np.rint(librosa.hz_to_midi(np.nan_to_num(f, nan=440.0))).astype(int), size=9)
    keys[~voiced] = 0
    edges = np.flatnonzero(np.diff(np.r_[0, keys, 0]))
    notes = []
    for a,b in zip(edges, edges[1:]):
        if b-a < 7 or not keys[a]:
            continue
        notes.append(dict(p=int(keys[a]),time=round(start+a*HOP/RATE,4),
                          duration=round((b-a)*HOP/RATE,4),confidence=round(float(prob[a:b].mean()),3)))
    return notes


def verify_attack(samples, notes, start):
    """Flag sustained partials that lack an independent attack.

    An octave above also feeds the even harmonics, so check the fundamental
    and third harmonic. Keep the raw detections for manual recovery.
    """
    size=round(RATE*.070)
    window=np.hanning(size)
    angle=np.arange(size)*2j*np.pi/RATE
    peak=max(.001,float(np.max(abs(samples))))
    floor=peak*0.0008
    kernels={}
    for event in notes:
        pitch=event["p"]
        if pitch not in kernels:
            freq=440*2**((pitch-69)/12)
            kernels[pitch]=[window*np.exp(angle*h*freq)/size for h in (1,3) if h*freq<RATE/2]
        center=round((event["time"]-start)*RATE)
        def level(delta,kernel):
            offset=center+round(delta*RATE)
            if offset<0 or offset+size>len(samples):
                return 0
            return abs(np.dot(samples[offset:offset+size],kernel))
        event["attack"]=bool(center<RATE*.10 or any(
            max(level(t,kernel) for t in (-.02,.02,.06))>=max(floor,level(-.12,kernel)*1.414)
            for kernel in kernels[pitch]))


def tempo(notes):
    """Estimate a pulse using multi-beat phase agreement, tolerating omitted notes."""
    strong=[n for n in notes if n.get("confidence",1)>=.48]
    selected=strong if len(strong)>=4 else notes
    times=np.array(sorted(set(n["time"] for n in selected)))
    if len(times)<4:
        return None
    times=times[np.r_[True,np.diff(times)>.09]][:512]
    if len(times)<4:
        return None
    gaps=np.diff(times)
    gaps=gaps[(gaps>.12)&(gaps<2.5)]
    if len(gaps)<3:
        return None
    distances=np.concatenate([times[k:]-times[:-k] for k in range(1,min(16,len(times)))])
    distances=distances[(distances>.18)&(distances<8)]
    if not len(distances):
        return None
    def cost(bpm):
        beats=gaps*bpm/60
        subdivisions=np.mean(np.min(abs(beats[:,None]-[.25,.5,1,1.5,2,3,4]),axis=1)/beats)
        phase=distances*bpm/30
        err=np.minimum(abs(phase-np.rint(phase)),.25)
        return subdivisions+.02*np.mean(abs(beats-2)<.08)+.045*np.mean(abs(beats-1.5)<.08)+.045*abs(np.log2(bpm/96))+.8*np.mean(err)
    return min(range(40,201),key=cost)

def run(path, start, length, mode, cue, stem):
    if stem != "mix" and length>120:
        raise ValueError("Choose a range of at most 120 seconds for source separation.")
    samples = decode(path,start,length,stereo=stem!="mix")
    if stem!="mix":
        samples = isolate(samples,stem)
    text, target, skip = speech(samples) if cue else ("",{},0)
    samples = samples[skip:]
    start += skip/RATE
    if len(samples)<RATE/12 or np.max(abs(samples))<.0001:
        notes = []
    elif mode=="pitch":
        notes = track(samples,start)
    else:
        notes = detect_samples(samples,start,mode=="mono")
    if mode=="poly" and notes:
        verify_attack(samples, notes, start)
    pulse=tempo([n for n in notes if n.get("attack",True)])
    return dict(notes=notes, instruction=text, target=target, tempo=pulse, musicStart=start)


if __name__ == "__main__":
    try:
        print(json.dumps(run(sys.argv[1],float(sys.argv[2]),float(sys.argv[3]),
                             sys.argv[4],sys.argv[5]=="cue",sys.argv[6])))
    except Exception as error:
        print(json.dumps(dict(error=str(error)[:220])))
