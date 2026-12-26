"""Separate test of first-menu understanding with no answer filtering."""
import argparse, hashlib, json, time
from controls import Control
from run import BASE, Host, PROMPT, LOCAL_MODELS, model_name
from runtime import snapshot,observe,gate


def transfer(mode):
    root = BASE/'transfer'
    for line in (root/'SHA256SUMS').read_text().splitlines():
        digest,name = line.split()
        if hashlib.sha256((root/name).read_bytes()).hexdigest()!=digest:
            raise ValueError('Changed test set')
    cases = json.loads((root/'menus.json').read_text())
    keys = json.loads((root/'expected.json').read_text())
    assert len(keys)==len(cases)
    host = Control(mode) if mode in ('overlap','first') else Host()
    rows = []
    try:
        for case,key in zip(cases,keys):
            for layout in (0,1):
                page = [case['title']] + [[label,None] for label in case['controls']]
                screen = observe(dict(app=case['app'],subject='',field='',pages=[page]),0,0,layout)
                screen['goal'] = case['question']
                assert all(gate(screen,r) for r in screen['rows'])
                state = snapshot(screen,[])
                start = time.monotonic()
                decision = host.decide(mode,state,state['rows'])
                elapsed = round(1000*(time.monotonic()-start))
                pick = next((r['label'] for r in state['rows'] if r['id']==decision),decision)
                is_correct = pick==case['controls'][key]
                rows.append(dict(app=case['app'],layout=layout,pick=pick,correct=is_correct,ms=elapsed))
                print(mode,layout,case['app'],pick,is_correct,flush=True)
    finally:
        if isinstance(host,Host):
            host.close()
    result = dict(variant=getattr(host,'variant',None),mode=mode,model=mode if isinstance(host,Control) else model_name(mode),
        promptSHA256=hashlib.sha256(PROMPT.encode()).hexdigest(),runs=rows,correct=sum(r['correct'] for r in rows),
        robust=sum(a['correct'] and b['correct'] for a,b in zip(rows[::2],rows[1::2])))
    (BASE/'results'/('menus-'+mode+'.json')).write_text(json.dumps(result,indent=2,ensure_ascii=False)+'\n')
    print(mode,'correct',result['correct'],'of',len(rows),'both',result['robust'],'of',len(cases))


if __name__=='__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('modes',choices=['text','image',*LOCAL_MODELS,'first','overlap'],nargs='+')
    for condition in parser.parse_args().modes:
        transfer(condition)
