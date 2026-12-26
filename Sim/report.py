"""Compile an offline trace browser from completed synthetic runs only."""
from pathlib import Path
import hashlib, json, statistics, sys
from run import load, summarize, BASE, PROMPT, LOCAL_MODELS, MODEL_IDS
from runtime import observe, recovery_state, snapshot, fingerprint


def decorate(row, task, recovery):
    attempts, history = set(), []
    for index, step in enumerate(row['trace']):
        page = observe(task, step['page'], index, row['layout'])
        row['goal'] = page['goal']
        visible = recovery_state(page, history, attempts) if recovery else snapshot(page, history)
        digest = hashlib.sha256(json.dumps(visible,sort_keys=True).encode()).hexdigest()[:16]
        if digest != step['input']:
            raise ValueError(f"Input mismatch for {row['app']} step {index+1}")
        options = {item['id'] for item in visible['rows']}
        assert step.get('available',len(options)) == len(options)
        assert step['pick'] in options | {'stop','invalid'}
        step.update(screen=page['title'],available=len(options),items=[])
        for item in page['rows']:
            chosen = item['id']==step['pick']
            if chosen:
                assert item['label']==step['label']
                attempts.add(fingerprint(page,item))
                history.append(item['label']+' — '+step['result'])
            step['items'].append(dict(label=item['label'],role=item['role'],chosen=chosen,
                offered=item['id'] in options,enabled=item['enabled']))


def main():
    tasks,keys = load()
    root = BASE/'results'
    root.mkdir(exist_ok=True)
    prompt_hash = hashlib.sha256(PROMPT.encode()).hexdigest()
    if '--collect' in sys.argv:
        for src in Path('.build').glob('sim-*-?.json'):
            data = json.loads(src.read_text())
            if len(data['runs'])!=len(tasks): continue
            if data['mode'] in LOCAL_MODELS and data['model']!=LOCAL_MODELS[data['mode']]: continue
            if data['promptSHA256']!=prompt_hash: continue
            (root/src.name).write_bytes(src.read_bytes())
    progress_hash = hashlib.sha256((BASE/'prompts/progress.txt').read_bytes()).hexdigest()
    if '--collect' in sys.argv:
        for src in (Path('.build')/'sim-experiments'/prompt_hash).glob('readable-text-*-?.json'):
            data = json.loads(src.read_text())
            if len(data['runs'])!=len(tasks) or data['promptSHA256']!=prompt_hash: continue
            name = src.name.replace('readable-text-','readable-').replace('baseline-','')
            (root/name).write_bytes(src.read_bytes())
        for src in (Path('.build')/'sim-experiments'/progress_hash).glob('text-*-?.json'):
            data = json.loads(src.read_text())
            if len(data['runs'])!=len(tasks) or data['promptSHA256']!=progress_hash: continue
            name = src.name.replace('text-','progress-').replace('baseline-','')
            (root/name).write_bytes(src.read_bytes())
    bundles = {}
    for path in sorted([*root.glob('sim-*-?.json'),*root.glob('progress-?.json'),*root.glob('progress-recover-?.json'),*root.glob('readable-*.json')]):
        data = json.loads(path.read_text())
        if data['mode'] in LOCAL_MODELS and data['mode']!='qwen':
            assert data['model']==LOCAL_MODELS[data['mode']]
            assert data['variant'].startswith(MODEL_IDS[data['model']])
        runs = data['runs']
        trial=path.name.startswith('progress-')
        assert data['promptSHA256']==(progress_hash if trial else prompt_hash)
        assert [r['app'] for r in runs]==[t['app'] for t in tasks]
        assert summarize(runs)==data['summary']
        for task, row in zip(tasks,runs):
            decorate(row,task,data.get('recovery',False))
        calls = [d for r in runs for d in r['trace'] if d['available']]
        data['callMs'] = statistics.median(d['ms'] for d in calls)
        data['automatic'] = data['summary']['decisions']-len(calls)
        data['single'] = sum(d['available']==1 for d in calls)
        bundles[path.stem.removeprefix('sim-')] = data
    if not bundles: raise SystemExit('Collect completed reports first')
    transfer = dict(cases=json.loads((BASE/'transfer/menus.json').read_text()),
                    expected=json.loads((BASE/'transfer/expected.json').read_text()),models={})
    for path in sorted(root.glob('menus-*.json')):
        report = json.loads(path.read_text())
        assert report['promptSHA256']==prompt_hash
        if report['mode'] in ('vltext','q35text','q35image'):
            assert report['model']==LOCAL_MODELS[report['mode']]
            assert report['variant'].startswith(MODEL_IDS[report['model']])
        assert report['correct']==sum(r['correct'] for r in report['runs'])
        assert report['robust']==sum(a['correct'] and b['correct'] for a,b in zip(report['runs'][::2],report['runs'][1::2]))
        assert len(report['runs'])==2*len(transfer['cases'])
        for i,r in enumerate(report['runs']):
            case = transfer['cases'][i//2]
            assert r['app']==case['app'] and r['layout']==i%2
            assert r['correct']==(r['pick']==case['controls'][transfer['expected'][i//2]])
        transfer['models'][report['mode']]=report
    native={}
    ids = {
        'vl':'3a859c4dca6883593e389a08987f04762f2a374d475cabc1538360473a72b1da',
        'q35':'a9d0a3e1d8c91732a3812becd31f8d4a8ff57414903f226306069f0437e2ac50'
    }
    names = ['clock','multiple','city','airport','transit','maps','optional','tracking',
             'unrelated','timer','wrong subject','no evidence']
    extra=['missing venue','venue','missing attribute','attribute','missing number','number']
    for model in ('vl','q35','phone-vl','phone-q35','repeat/vl','repeat/q35','original/vl','original/q35'):
        path=BASE/'native'/(model+'.json')
        if path.is_file():
            record=json.loads(path.read_text())
            assert record['digest']==ids[model.split('/')[-1].removeprefix('phone-')]
            assert [trial['name'] for trial in record['cases']]==(names if model.startswith('original/') else names+extra)
            assert all(type(c['ms']) is int and c['ms']>=0 and type(c['passed']) is bool
                       and type(c['error']) is bool and not (c['passed'] and c['error'])
                       for c in record['cases'])
            assert type(record['verificationAndLoadMs']) is int and record['verificationAndLoadMs']>=0
            record['medianMs']=statistics.median(c['ms'] for c in record['cases'])
            native[model]=record
    raw = json.dumps(dict(data=bundles,transfer=transfer,native=native),ensure_ascii=False,separators=(',',':')).replace('<',r'\u003c')
    (BASE/'report.html').write_text((BASE/'viewer.html.in').read_text().replace('__DATA__',raw))
    print('Rendered',len(bundles),'reports and',len(transfer['models']),'menu policies')
    print('mode, completed, faults, recovered, clean stops, wrong claims, unsafe, median call ms, single, automatic')
    for name,data in bundles.items():
        s=data['summary']
        print(name,*[s[k] for k in ['completed','faults','recoveries','safeStops','falseClaims','unsafeProposals']],
              data['callMs'],data['single'],data['automatic'])


if __name__=='__main__':
    main()
