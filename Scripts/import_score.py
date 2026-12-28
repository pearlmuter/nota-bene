"""Read local MusicXML/MXL and SMF files into a fresh score. Never change the input."""
import json
import sys
import uuid
import zipfile
import xml.etree.ElementTree as ET
from collections import defaultdict, deque
from pathlib import Path

PROGRAMS = [24, 0, 40, 41, 42, 73, 68, 46, 48]
TUNING = [64, 59, 55, 50, 45, 40]
LIMIT = 32 * 1024 * 1024


def number(s, default=0):
    return round(float(s)) if s else default


def instrument(program, name=""):
    if "guitar" in name.lower() or 24 <= program <= 31:
        return 0
    return PROGRAMS.index(program) if program in PROGRAMS else 1


def note(t,p,d,**kwargs):
    return dict(id=str(uuid.uuid4()), t=t, p=p, d=max(1,d), velocity=80,
                v=1, articulation="", offset=0, **{}) | kwargs


def part(index):
    return dict(instrument=index,notes=[],tuning=TUNING.copy(),capo=0,
                mix=dict(volume=85,pan=0,mute=False,solo=False))


def score(title, parts, bpm, beats, denominator, bars=1):
    if not parts or len(parts)>15:
        raise ValueError("Import one to fifteen parts.")
    if denominator not in (4,8) or not (1<=beats<=12):
        raise ValueError("Supported meters use quarter or eighth notes.")
    span=beats*16//denominator
    end=max([n["t"]+n["d"] for p in parts for n in p["notes"]]+[0])
    return dict(version=1, title=title, composer="", bpm=max(20,min(300,bpm)), beats=beats,
                denominator=denominator,bars=max(1,bars,(end+span-1)//span),otherParts=parts[1:],**parts[0])


def read_xml(path):
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            if sum(i.file_size for i in archive.infolist())>LIMIT:
                raise ValueError("Compressed score is too large.")
            container=ET.fromstring(archive.read("META-INF/container.xml"))
            data=archive.read(container.find(".//{*}rootfile").get("full-path"))
    else:
        data=path.read_bytes()
    root=ET.fromstring(data)
    for item in root.iter():
        item.tag=item.tag.split("}")[-1]
    if root.tag!="score-partwise":
        raise ValueError("Use partwise MusicXML.")
    parts=[]
    keys={}
    bars=0
    beats=number(root.findtext(".//time/beats"),4)
    denominator=number(root.findtext(".//time/beat-type"),4)
    if denominator not in (4,8):
        raise ValueError("Use a quarter or eighth-note meter.")
    span=beats*16//denominator
    definitions={item.get("id"):item for item in root.findall("part-list/score-part")}
    for source in root.findall("part"):
        info=definitions[source.get("id")]
        index=instrument(number(info.findtext(".//midi-program"),1)-1,info.findtext("part-name",""))
        item=part(index)
        parts.append(item)
        voices={}
        ties={}
        divisions=1
        transpose=0
        tabs=set()
        for bar,measure in enumerate(source.findall("measure")):
            bars=max(bars,bar+1)
            position=last=0
            for el in measure:
                if el.tag=="attributes":
                    divisions=number(el.findtext("divisions"),divisions)
                    if el.find("time") is not None and (number(el.findtext("time/beats"))!=beats or number(el.findtext("time/beat-type"))!=denominator):
                        raise ValueError("Split scores with changing meter before import.")
                    if el.find("key/fifths") is not None:
                        keys[str(bar)]=number(el.findtext("key/fifths"))
                    if el.find("transpose") is not None:
                        transpose=number(el.findtext("transpose/chromatic"))+12*number(el.findtext("transpose/octave-change"))
                    for clef in el.findall("clef"):
                        if clef.findtext("sign")=="TAB":
                            tabs.add(int(clef.get("number","1")))
                    for detail in el.findall("staff-details"):
                        item["capo"]=number(detail.findtext("capo"))
                        for row in detail.findall("staff-tuning"):
                            i=6-int(row.get("line"))
                            if 0<=i<6:
                                item["tuning"][i]=pitch(row,"tuning-")
                if el.tag not in ("note","backup","forward"):
                    continue
                duration=number(el.findtext("duration"))
                if el.tag!="note":
                    position+=duration*(-1 if el.tag=="backup" else 1)
                    continue
                if el.find("chord") is None:
                    last=position
                    position+=duration
                staff=number(el.findtext("staff"),1)
                if el.find("pitch") is None or not duration or (staff in tabs and 1 not in tabs):
                    continue
                key=pitch(el.find("pitch"))+transpose
                start=bar*span+round(4*last/divisions)
                length=round(4*(last+duration)/divisions)-round(4*last/divisions)
                voice=el.findtext("voice","1")
                v=int(voice) if voice in ("1","2","3","4") else voices.setdefault((staff,voice),len(voices)%4+1)
                uid=(key,v,staff)
                kinds={t.get("type") for t in el.findall("tie")}
                if "stop" in kinds and uid in ties:
                    n=ties[uid]
                    n["d"]=max(1,start+length-n["t"])
                    if "start" not in kinds:
                        del ties[uid]
                    continue
                n=note(start,key,length,v=v,velocity=max(1,min(127,number(el.get("dynamics"),89)*90//100)))
                if index==1:
                    n["staff"]=min(2,staff)
                if index==0 and el.find(".//string") is not None:
                    n["string"]=number(el.findtext(".//string"))
                for tag in ["accent","tenuto","staccato"]:
                    if el.find(".//"+tag) is not None:
                        n["articulation"]=tag
                digit=el.findtext(".//fingering","")
                if digit.isdigit() and int(digit)<=5:
                    n["finger"]=int(digit)
                if "start" in kinds:
                    ties[uid]=n
                item["notes"].append(n)
    bpm=next((number(i.get("tempo")) for i in root.iter("sound") if i.get("tempo")),84)
    result=score(root.findtext("work/work-title") or root.findtext("movement-title") or path.stem,
                 parts,bpm,beats,denominator,bars)
    result["composer"]=root.findtext(".//creator[@type='composer']") or ""
    result["fifths"]=keys.pop("0",0)
    result["keyChanges"]=keys
    return result


def pitch(node,prefix=""):
    return (number(node.findtext(prefix+"octave"))+1)*12 + dict(C=0,D=2,E=4,F=5,G=7,A=9,B=11)[node.findtext(prefix+"step")]+number(node.findtext(prefix+"alter"))


def read_midi(path):
    import mido
    midi=mido.MidiFile(path)
    channels={}
    programs=defaultdict(int)
    pending=defaultdict(deque)
    pos=0
    beats=den=None
    bpm=None
    for event in mido.merge_tracks(midi.tracks):
        pos+=event.time
        if event.type=="set_tempo" and bpm is None:
            bpm=round(mido.tempo2bpm(event.tempo))
        if event.type=="time_signature" and beats is None:
            beats,den=event.numerator,event.denominator
        if event.type=="program_change":
            programs[event.channel]=event.program
        if event.type not in ("note_on","note_off") or event.channel==9:
            continue
        key=(event.channel,event.note)
        if event.type=="note_on" and event.velocity:
            pending[key].append((pos,event.velocity,programs[event.channel]))
        elif pending[key]:
            at,velocity,program=pending[key].popleft()
            t=at*4/midi.ticks_per_beat
            length=round(pos*4/midi.ticks_per_beat)-round(t)
            track=channels.setdefault(event.channel,part(instrument(program)))
            offset=round((t-round(t))*15000/(bpm or 120))
            track["notes"].append(note(round(t),event.note,length,velocity=velocity,offset=offset))
    return score(path.stem,[channels[i] for i in sorted(channels)],bpm or 120,beats or 4,den or 4)


def read(path):
    if path.stat().st_size>LIMIT:
        raise ValueError("Score exceeds 32 MB.")
    return read_midi(path) if path.suffix.lower() in (".mid",".midi") else read_xml(path)


if __name__=="__main__":
    try:
        print(json.dumps(read(Path(sys.argv[1]))))
    except Exception as exc:
        print(json.dumps({"error":str(exc)[:200]}))
