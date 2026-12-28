"""Compare the app's eight-bar exercise against a user-selected local rendering of that score."""
import sys
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Scripts"))
from transcribe import run
from import_score import read

score=read(Path(sys.argv[1]))
result=run(sys.argv[2],0,60,"poly",False,"mix")
ref={(n["t"],n["p"]) for n in score["notes"]}
print("Reference events",len(ref),"tempo",score["bpm"],"estimated",result["tempo"])
for label,selected in [
    ("raw",result["notes"]),
    ("filtered",[n for n in result["notes"] if n["confidence"]>=.50 and n["attack"]])
]:
    bpm=result["tempo"] or score["bpm"]
    start=min(n["time"] for n in selected)
    detected={(round((n["time"]-start)*bpm/30)*2,n["p"]) for n in selected}
    print(label, "match", len(ref & detected), "extra",len(detected-ref),"missing",len(ref-detected))
