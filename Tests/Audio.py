"""Local integration test with synthesized test signals, no recording required."""
import base64
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from Scripts import bridge
from Scripts.analyze import detect

with tempfile.TemporaryDirectory() as folder:
    movie = Path(folder) / "test.mp4"
    subprocess.run([
        "ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=navy:s=320x240:r=12:d=2",
        "-f", "lavfi", "-i", "aevalsrc=0.22*sin(2*PI*330*t)+0.18*sin(2*PI*440*t):s=44100:d=2",
        "-c:v", "mpeg4", "-c:a", "aac", "-shortest", str(movie)
    ], check=True)
    notes = detect(movie, 0, 2, False)
    assert {n["p"] for n in notes} == {64, 69}, notes
    assert all(n["duration"] > 1.8 for n in notes), notes
    with patch.object(bridge, "invoke", return_value=dict(path=str(movie), start=0, seconds=1)):
        result = bridge.rpc(dict(id=1, method="tools/call", params=dict(name="clip_audio")))
        audio = result["result"]["content"][0]
        assert audio["type"] == "audio" and base64.b64decode(audio["data"])[:4] == b"RIFF"
print("Polyphonic MP4 detection and MCP WAV encoding passed")
