"""Verify the exported event streams rather than relying on file extensions."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

import mido
import numpy as np
import soundfile as sf

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Scripts"))
from import_score import read

root=ET.parse(".build/ensemble.musicxml").getroot()
assert len(root.findall("part"))==2
assert root.findtext(".//fifths")=="-2"
assert root.findtext(".//clef[@number='2']/sign")=="TAB"
midi=mido.MidiFile(".build/ensemble.mid")
assert midi.ticks_per_beat==480
notes=[n for n in mido.merge_tracks(midi.tracks) if n.type=="note_on" and n.velocity]
assert len(notes)==74
assert {n.channel for n in notes}=={0,1}
assert [n.note for n in notes if n.channel==1]==[48,55]
for suffix in ("musicxml","mid"):
    result=read(Path(".build/ensemble."+suffix))
    assert len(result["notes"])==72
    assert len(result["otherParts"][0]["notes"])==2
samples,rate=sf.read(".build/mix.wav")
assert samples.shape[1]==2 and rate>=44100 and len(samples)>rate*.5
assert np.isfinite(samples).all() and 0.001<np.max(abs(samples))<1
print("Verified MusicXML, MIDI, reimport and non-silent stereo WAV")
