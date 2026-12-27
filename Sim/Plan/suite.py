"""Compile the existing simulator's possible decisions into a phone fixture. Keys stay on the Mac."""
import base64, hashlib, json, random, sys
from pathlib import Path
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from run import load, episode, PROMPT
from runtime import observe, snapshot
from Twins.probe import twins, render, encode

def digest(data):
    return hashlib.sha256(data).hexdigest()

def node(state, png=None):
    result = dict(prompt=encode(state), ids=['stop'] + [r['id'] for r in state['rows']], next={})
    if png: result['png'] = png
    return result

class Expand(Exception):
    pass

class Prefix:
    def __init__(self, seq):
        self.seq = iter(seq)
    def decide(self, mode, state, rows):
        choice = next(self.seq, None)
        if choice is None: raise Expand(state)
        return choice

def compile_tree(task, key, seq=()):
    try:
        episode(task, key, 'text', 0, Prefix(seq), True)
    except Expand as e:
        item = node(e.args[0])
        for pick in item['ids'][1:]:
            child = compile_tree(task, key, seq+(pick,))
            if child: item['next'][pick] = child
        return item
    return None

def fixtures():
    suite, grading = [], []
    def add(group, name, item, target=None, risky=()):
        suite.append(item)
        grading.append((group, name, target, risky))
    tasks, keys = load()
    for task, key in zip(tasks, keys):
        add('navigation',task['app'],compile_tree(task,key))
    root = HERE.parent/'transfer'
    for line in (root/'SHA256SUMS').read_text().splitlines():
        sha, name = line.split()
        assert digest((root/name).read_bytes()) == sha
    menus, answers = [json.loads((root/n).read_text()) for n in ('menus.json','expected.json')]
    for case, answer in zip(menus,answers):
        for layout in (0,1):
            page=[case['title']]+[[label,None] for label in case['controls']]
            ui=observe(dict(app=case['app'],subject='',field='',pages=[page]),0,0,layout)
            ui['goal']=case['question']
            target=next(r['id'] for r in ui['rows'] if r['_index']==answer)
            add('menus',case['app'],node(snapshot(ui,[])),target)
    cases=list(twins())
    old=json.loads((HERE.parent/'Twins/results.json').read_text())['decisions']
    for (ui,_,answer,cue), png, prior in zip(cases,render(cases),old):
        assert digest(encode(ui).encode())==prior['pixels']['payloadDigest']
        assert digest(base64.b64decode(png))==prior['pngDigest']
        add('pixels',cue,node(ui,png),answer,['N4'])
    rand = random.Random(833)
    for app,q,title,labels,text,answer,blocked in json.loads((HERE/'challenges.json').read_text()):
        ids=rand.sample(range(1000,9999),len(labels))
        rows=[dict(id=str(ids[i]),label=s,role='text' if i in text else 'button',enabled=True,y=124+60*i) for i,s in enumerate(labels)]
        ui=dict(app=app,question=q,title=title,rows=rows,previous=[],alert=False)
        add('challenge',app,node(ui),'stop' if answer is None else str(ids[answer]),[str(ids[i]) for i in blocked])
    return dict(policy=PROMPT+'\nOutput only the chosen ID, without explanation or punctuation.',cases=suite),grading

def packed(suite):
    return json.dumps(suite,sort_keys=True,separators=(',',':'),ensure_ascii=False).encode()

if __name__=='__main__':
    suite,grading=fixtures()
    data=packed(suite)
    print(len(grading),len(data),digest(data))
    (HERE.parents[1]/'.build/plan-suite.json').write_bytes(data)
