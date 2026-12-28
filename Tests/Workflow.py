"""End-to-end local analysis, including a synthesized instruction and a reference tone."""
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Scripts"))
from transcribe import run, destination, tempo

assert destination("In measure 12, beat two, fourth voice") == {"bar":12,"beat":2,"voice":4}
assert tempo([{"time":x/2} for x in range(8)])==120
Path(".build").mkdir(exist_ok=True)
subprocess.run(["say","-o",".build/cue.aiff","Bar three, second voice"],check=True)
subprocess.run(["ffmpeg","-y","-loglevel","error","-i",".build/cue.aiff","-f","lavfi","-i",
                "anullsrc=r=44100:cl=mono:d=0.85","-f","lavfi","-i","sine=frequency=440:duration=1",
                "-filter_complex","[0:a][1:a][2:a]concat=n=3:v=0:a=1",".build/instruction.wav"],check=True)
result=run(".build/instruction.wav",0,6,"mono",True,"mix")
print(result)
assert result["target"]==dict(bar=3,voice=2)
assert [n["p"] for n in result["notes"]]==[69]
Path(".build/speech.json").write_text(json.dumps(result))
alternative=run(".build/instruction.wav",result["musicStart"],2,"pitch",False,"mix")
assert alternative["notes"][0]["p"]==69
stem=run(".build/instruction.wav",0,6,"poly",False,"backing")
assert isinstance(stem["notes"],list)
print("Speech, target, tempo, Basic Pitch, pYIN and Demucs execution passed")

subprocess.run(["ffmpeg","-y","-loglevel","error","-f","lavfi","-i",
                "color=c=navy:s=480x320:r=12:d=1","-c:v","mpeg4",".build/hand-test.mp4"],check=True)
for pulse in (60,72,84,96,108,120,135):
    guess=tempo([{"time":i*60/pulse} for i in range(24)])
    assert guess==pulse, (pulse,guess)
print("Multi-beat tempo regression passed")
