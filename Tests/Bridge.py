"""Run against an open development session. The temporary insert is undone."""
import json
import subprocess
import sys

process = subprocess.Popen([sys.executable, "Scripts/bridge.py"], stdin=subprocess.PIPE,
                           stdout=subprocess.PIPE, text=True)


def call(name, fail=False, **args):
    request = dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=name, arguments=args))
    print(json.dumps(request), file=process.stdin, flush=True)
    result = json.loads(process.stdout.readline())["result"]
    data = json.loads(result["content"][0]["text"])
    assert result["isError"] == fail, data
    return data


before = call("score_read", bar=3)
args = dict(bar=3, voice=4, revision=before["revision"], notes=[dict(t=0,p=76,d=2)])
assert call("score_write", **args)["overlaps"] == 0
changed = call("score_write", preview=False, **args)
try:
    call("score_write", fail=True, preview=False, **args)
    after = call("score_read", bar=3)
    assert len(after["notes"]) == len(before["notes"])+1
    assert after["notes"][-1]["v"] == 4
finally:
    call("score_undo", revision=changed["revision"])
assert call("score_read", bar=3)["notes"] == before["notes"]
process.stdin.close()
process.wait()
print("MCP bar read, preview, commit, stale revision and undo passed")
