#!/usr/bin/env python3
"""Local, line-delimited MCP stdio transport. No HTTP listener or arbitrary paths."""
import base64
import subprocess
import shutil
import json
import os
import sys
import time
import uuid
from pathlib import Path

ROOT = Path.home() / "Library/Application Support/Nota Bene/Bridge"
integer = {"type": "integer"}
string = {"type": "string"}
boolean = {"type": "boolean"}
tools = []


def tool(name, description, required=(), **fields):
    tools.append(dict(name=name, description=description,
                      inputSchema=dict(type="object", properties=fields, required=list(required),
                                       additionalProperties=False)))


target = dict(bar=integer, beat={"type": "number"}, voice=integer)
edit = dict(revision=string, preview=boolean, replace=boolean, **target)
tool("parts_list", "List instruments and mix settings. Part numbers start at 1.")
tool("part_select", "Focus an existing part for score reads and writes.", ["part"], part=integer)
tool("part_add", "Append and focus a new part. Give an exact name from parts_list.", ["revision","instrument"],revision=string,instrument=string)
tool("mix_set", "Edit the focused part's mix or global hall and phrasing. Level 0–120, pan -100–100, hall and phrasing 0–100.", ["revision"],revision=string,volume=integer,pan=integer,mute=boolean,solo=boolean,room=integer,expression=integer)
tool("note_edit", "Correct one selected-part note by ID from score_read. t is absolute. Set remove=true to delete. Undoable.", ["revision","id"], revision=string,id=string,t=integer,p=integer,d=integer,v=integer,velocity=integer,string=integer,finger=integer,offset=integer,articulation=string,technique=string,remove=boolean)
tool("clip_adjust", "Correct a detected note by ID. Supply semitones or set remove true. Returns a fresh take ID.",["take","id"],take=string,id=string,semitones=integer,remove=boolean)
tool("clip_analyze","Reanalyze the open local source. Explicit start and length in seconds. Poll clip_read until busy is false. Model mono, pitch or poly. Stem mix, backing, vocals, bass or other.",["start","length","model"],start={"type":"number"},length={"type":"number"},model=string,stem=string,cue=boolean,voices=integer)
tool("score_read", "Read 1 to 16 bars from the active score. t = absolute sixteenths from zero, d = sixteenths, p = sounding MIDI key, v = voice. Bar, beat and voice are 1-based.", bar=integer, count=integer)
tool("clip_read", "Read local clipboard notes with timestamps and confidence. Default 64 notes.", offset=integer, count=integer)
tool("clip_place", "Place latest take. Preview by default. To commit set preview false. replace true deletes intersecting notes in that voice. Defaults to current selection.", ["revision","take"], take=string, **edit)
tool("score_write", "Insert phrase. t relative to target in sixteenths. Preview by default. Set preview false to commit. replace true deletes overlapping notes in the target voice.", ["revision","notes"], notes=dict(type="array",items=dict(type="object",properties=dict(t=integer,d=integer,p=integer,velocity=integer,string=integer,offset=integer,articulation=string),required=["t","d","p"],additionalProperties=False)), **edit)
tool("score_select", "Set insertion point (one-based).", ["bar","voice"], **target)
tool("score_undo", "Undo one change on the active document.", ["revision"],revision=string)
tool("score_play", "Play from a bar or the cursor. Set stop true to stop.", bar=integer, stop=boolean)
tool("clip_audition", "Listen to detected notes in the editor.")
tool("clip_audio", "Audio-capable clients only. Requires opt-in per take. Offset in seconds relative to analyzed start, maximum 12 seconds per call.", ["take"], take=string, offset={"type":"number"}, seconds={"type":"number"})
tool("score_transpose", "Transpose notes starting in a range of bars. All voices unless specified. Preview by default.", ["revision","bar","semitones"], revision=string, bar=integer, count=integer, voice=integer, semitones=integer, preview=boolean)
tool("source_seek", "Seek in currently loaded media and play.", ["seconds"], seconds={"type":"number"})


def invoke(name, args):
    if name not in {t["name"] for t in tools} or not ROOT.is_dir():
        raise ValueError("Check tool name and open Nota Bene with MCP enabled.")
    token = uuid.uuid4().hex
    tmp, req, res = (ROOT / (token + ext) for ext in (".tmp",".request",".reply"))
    try:
        tmp.write_text(json.dumps(dict(name=name, args=args, expires=time.time()+8)))
        tmp.rename(req)
        for _ in range(180):
            if res.is_file():
                return json.loads(res.read_text())
            time.sleep(.05)
        raise TimeoutError("No response. Open Nota Bene, enable MCP, and read current state before retrying.")
    finally:
        for f in (req, res, tmp):
            f.unlink(missing_ok=True)


def rpc(request):
    method = request.get("method")
    if "id" not in request:
        return
    out = dict(jsonrpc="2.0", id=request["id"])
    params = request.get("params", {})
    if method == "initialize":
        version = params.get("protocolVersion")
        if version not in ("2024-11-05","2025-03-26","2025-06-18","2025-11-25"):
            version = "2025-06-18"
        out["result"] = dict(protocolVersion=version, capabilities={"tools":{}},
                             serverInfo=dict(name="nota-bene", version="0.1"))
    elif method == "ping":
        out["result"] = {}
    elif method == "tools/list":
        out["result"] = dict(tools=tools)
    elif method == "tools/call":
        try:
            data = invoke(params["name"], params.get("arguments", {}))
            if params["name"] == "clip_audio" and "path" in data:
                ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
                audio = subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-ss", str(data["start"]),
                                        "-i", data["path"], "-t", str(data["seconds"]), "-vn",
                                        "-ar", "24000", "-ac", "1", "-f", "wav", "-"],
                                       capture_output=True, timeout=15)
                if audio.returncode or len(audio.stdout) < 100:
                    raise ValueError("No audio in that range")
                block = dict(type="audio", mimeType="audio/wav", data=base64.b64encode(audio.stdout).decode())
                out["result"] = dict(content=[block], isError=False)
                return out
        except Exception as exc:
            data = dict(error=str(exc))
        out["result"] = dict(content=[dict(type="text", text=json.dumps(data, separators=(",",":")))],
                             isError="error" in data)
    else:
        out["error"] = dict(code=-32601, message="Method not found")
    return out


if __name__ == "__main__":
    os.umask(0o077)
    for line in sys.stdin:
        try:
            response = rpc(json.loads(line))
        except Exception as exc:
            response = dict(jsonrpc="2.0", id=None, error=dict(code=-32600, message=str(exc)))
        if response:
            print(json.dumps(response), flush=True)
