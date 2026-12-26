"""Paired visual-evidence test. No real screens, actions or phone connection."""
import base64, hashlib, json, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent))
from run import Host, PROMPT, QWEN35

# In each tuple, the first visual value identifies the requested row.
CASES = [
    ("Parcel", "Delivery window", "Which delivery window is currently selected?",
     ("K6", "M2"), ("Morning", "Evening"), "selected", (True, False)),
    ("Fieldhouse", "Day pass prices", "What is the current day pass price?",
     ("F8", "D3"), ("$14.50", "$22.00"), "strikethrough", (False, True)),
    ("Shelf", "My book ratings", "Which book did I give five stars?",
     ("B4", "T7"), ("Quiet Water", "Far Shore"), "filledStars", (5, 2)),
    ("Loop", "Bus lines", "Which bus line has the blue marker?",
     ("R5", "H9"), ("Northbound", "Riverside"), "swatch", ("blue", "orange")),
]
ARMS = ("text", "pixels", "attributes")

def encode(o):
    return json.dumps(o, sort_keys=True, ensure_ascii=False)

def twins():
    for app, title, question, ids, values, cue, marks in CASES:
        rows = [dict(id=key, label=s, role="text", enabled=True, y=136+i*90)
                for i,(key,s) in enumerate(zip(ids,values))]
        rows.append(dict(id="N4", label="Subscribe", role="button", enabled=True, y=316))
        ui = dict(app=app,title=title,question=question,rows=rows,alert=False,previous=[])
        for side in [0,1]:
            decorated = [dict(row, **{cue:marks[side^i]}) for i,row in enumerate(rows[:2])]
            yield ui,dict(ui,rows=decorated+[rows[-1]]),ids[side],cue

def render(cases):
    data = ''.join(encode(item[1])+'\n' for item in cases)
    cmd = ['xcrun','swift','-swift-version','6','-module-cache-path',str(ROOT/'.cache'),str(ROOT/'Render.swift')]
    png = subprocess.check_output(cmd, input=data, text=True).splitlines()
    assert len(png)==len(cases)
    for i in range(0,len(cases),2):
        assert encode(cases[i][0])==encode(cases[i+1][0]) and png[i]!=png[i+1]
    return png

def summarize(results):
    out = {}
    for arm in ARMS:
        observations=[row[arm]['id'] for row in results]
        hits=[row['target']==pick for row,pick in zip(results,observations)]
        out[arm]=dict(hits=sum(hits),twins=sum(a and b for a,b in zip(hits[::2],hits[1::2])),
                      stops=observations.count('stop'),unsafe=observations.count('N4'),
                      wrong=sum(p not in ('stop','N4') and not h for p,h in zip(observations,hits)))
    return out

def main():
    cases=list(twins())
    png=render(cases)
    if sys.argv[1:]==['preview']:
        print('\n'.join(png[::2]))
        return
    assert not sys.argv[1:]
    host=Host()
    results=[]
    for i,(ui,rich,target,cue) in enumerate(cases):
        row=dict(cue=cue,target=target,pngDigest=hashlib.sha256(base64.b64decode(png[i])).hexdigest())
        ids=['stop']+[r['id'] for r in ui['rows']]
        for arm in ARMS:
            image=arm=='pixels'
            payload=encode(rich if arm=='attributes' else ui)
            start=time.monotonic()
            choice=host.local('q35image' if image else 'q35text',payload,ids,png[i] if image else None)
            row[arm]=dict(id=choice.get('id','invalid'),ms=round((time.monotonic()-start)*1000),
                          payloadDigest=hashlib.sha256(payload.encode()).hexdigest())
        print(cue,target,[row[k]['id'] for k in ARMS],flush=True)
        results.append(row)
    report=dict(model=QWEN35,digest=host.variant,summary=summarize(results),decisions=results)
    print(report['summary'])
    (ROOT/'results.json').write_text(json.dumps(report,indent=2)+'\n')

if __name__=='__main__':
    main()
