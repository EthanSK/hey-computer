"""Produce the public walkthrough from the isolated native UI captures and narration.
Usage: python3 scripts/walkthrough/render.py CAPTURES BEATS SCRATCH OUTPUT
Keep speech credentials and voice generation completely separate from rendering.
"""
import json, math, subprocess as sp, sys, textwrap, re, array
from pathlib import Path

here=Path(__file__).resolve().parent
shots, audio, scratch, out=map(lambda path:Path(path).resolve(),sys.argv[1:5])
scratch.mkdir(exist_ok=True,parents=True)
out.mkdir(exist_ok=True,parents=True)
fps=24
def tsv(file):
    return [line.split('\t') for line in (here/file).read_text().splitlines()]
def stamp(frame):
    ms=round(frame*1000/fps)
    return f'{ms//3600000:02}:{ms//60000%60:02}:{ms//1000%60:02}.{ms%1000:03}'

tour=tsv('tour.tsv')
art=tsv('shots.tsv')
assert len(art)==len(tour)
clips, timing, captions, chapters=[],[],['WEBVTT\n'],['WEBVTT\n']
pos=0
for i,((section,title,narration),(first,second,example,note)) in enumerate(zip(tour,art)):
    beat=audio/f'{i:02}.mp3'
    assert beat.is_file() and (audio/f'{i:02}.txt').read_text().strip()==narration
    for name in (first,second):
        assert re.fullmatch(r'[-A-Za-z]+',name) and (shots/(name+'.png')).is_file(), name
    duration=float(sp.check_output(['ffprobe','-loglevel','error','-show_entries','format=duration','-of','csv=p=0',beat]))
    speech=math.ceil(duration*fps)
    lead=25 if not i else 9
    count=lead+speech+(50 if i==len(tour)-1 else 8)
    timing.append(dict(section=section,title=title,first=first,second=second,example=example,note=note,frames=count))
    chapters.append(f'{stamp(pos)} --> {stamp(pos+count)}\n{section}\n')
    # Keep captions in phrase-sized groups and align them to their own audio beat.
    groups=[]
    for sentence in re.split(r'(?<=[.!?])\s+',narration):
        groups+=textwrap.wrap(sentence,66,break_long_words=False,break_on_hyphens=False)
    total=sum(map(len,groups)); used=0
    for part in groups:
        begin=pos+lead+round(used*speech/total)
        used+=len(part)
        end=pos+lead+round(used*speech/total)
        captions.append(f'{stamp(begin)} --> {stamp(end)}\n'+textwrap.fill(part,36,break_long_words=False,break_on_hyphens=False)+'\n')
    pos+=count
    clips.extend(['-i',str(beat)])
    timing[-1].update(lead=lead)
for file,lines in [('walkthrough.vtt',captions),('chapters.vtt',chapters)]:
    (out/file).write_text('\n'.join(lines))
(scratch/'plan.json').write_text(json.dumps(timing))
filters=[f'[{i}:a]aresample=48000,aformat=channel_layouts=mono,adelay={t["lead"]*2000}S:all=1,apad,atrim=end_sample={t["frames"]*2000},asetpts=N/SR/TB[b{i}]' for i,t in enumerate(timing)]
filters.append(''.join(f'[b{i}]' for i in range(len(timing)))+f'concat=n={len(timing)}:v=0:a=1[a]')
ff=['ffmpeg','-loglevel','error','-nostdin','-y']
sp.run(ff+clips+['-filter_complex',';'.join(filters),'-map','[a]','-c:a','aac','-b:a','160k',str(scratch/'voice.m4a')],check=True)
# Use only the recorded voiceover to animate the bars. Never touch a live input.
pcm=array.array('h',sp.check_output(ff+['-i',str(scratch/'voice.m4a'),'-ar','12000','-ac','1','-f','s16le','-']))
strength=[]
for frame in range(pos):
    chunk=pcm[500*frame:500*(frame+1)]
    rms=math.sqrt(sum(x*x for x in chunk)/max(1,len(chunk)))
    strength.append(max(0.76*(strength[-1] if strength else 0), min(1, rms/4500)))
(scratch/'levels.json').write_text(json.dumps(strength))
renderer=scratch/'draw'
sp.run(['xcrun','swiftc','-O',here/'Draw.swift','-o',renderer],check=True)
args=[renderer,shots,here.parent.parent/'docs/app-icon.png',scratch/'plan.json']
def draw(stream,extra):
    with sp.Popen(args+stream,stdout=sp.PIPE) as p:
        sp.run(ff+['-f','rawvideo','-pixel_format','bgra','-video_size','1600x900','-framerate',str(fps),'-i','-']+extra,stdin=p.stdout,check=True)
        assert p.wait()==0

draw(['preview'],['-vf','scale=400:225,tile=4x9:padding=3:color=gray','-frames:v','1',str(scratch/'proof.png')])
draw(['poster'],['-frames:v','1','-q:v','2',str(out/'walkthrough.jpg')])
print(f'{len(tour)} chapters, {pos} frames, {pos/fps:.2f} seconds',flush=True)
if '--preview' not in sys.argv:
    draw([],['-i',str(scratch/'voice.m4a'),'-map','0:v','-map','1:a','-c:v','libx264','-crf','18','-preset','veryfast',
             '-threads','4','-pix_fmt','yuv420p','-c:a','copy','-movflags','+faststart','-metadata','title=Hey Mac',
             str(out/'walkthrough.mp4')])
