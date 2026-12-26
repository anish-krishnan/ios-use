"""Try an alternative instruction without overwriting the reference benchmark."""
import argparse, hashlib, json
from pathlib import Path
import run


def readable(state):
    # The unchanged ID suffix disambiguates identical labels.
    return dict(state,rows=[dict(r,id=r['label']+' ['+r['id']+']') for r in state['rows']])


class LabelHost(run.Host):
    def decide(self,mode,visible,renderRows):
        view=readable(visible)
        reverse={a['id']:b['id'] for a,b in zip(view['rows'],visible['rows'])}
        choice=super().decide(mode,view,renderRows)
        return reverse.get(choice,'stop' if choice=='stop' else 'invalid')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('mode',choices=['text','image','qwen'])
    parser.add_argument('prompt',type=Path)
    parser.add_argument('--layout',type=int,choices=[0,1],default=0)
    parser.add_argument('--recover',action='store_true')
    parser.add_argument('--only')
    parser.add_argument('--readable',action='store_true')
    args=parser.parse_args()
    if args.readable and args.mode!='text':
        parser.error('Readable IDs require text mode')
    run.PROMPT=args.prompt.read_text()
    digest=hashlib.sha256(run.PROMPT.encode()).hexdigest()
    tasks,keys=run.load()
    cases=[(t,k) for t,k in zip(tasks,keys) if not args.only or args.only==t['app']]
    if not cases:
        parser.error('No matching task')
    name=f"{args.mode}-{'recover' if args.recover else 'baseline'}-{args.layout}"
    if args.readable: name='readable-'+name
    if args.only: name+='-'+args.only.replace(' ','-')
    root=Path('.build')/'sim-experiments'/digest
    root.mkdir(exist_ok=True,parents=True)
    host=LabelHost() if args.readable else run.Host()
    rows=[]
    try:
        for task,key in cases:
            row=run.episode(task,key,args.mode,args.layout,host,args.recover)
            rows.append(row)
            print(task['app'],row['completed'],[d.get('label',d['pick']) for d in row['trace']],flush=True)
    finally:
        host.close()
    data=dict(variant=host.variant,promptSHA256=digest,prompt=run.PROMPT,mode=args.mode,recovery=args.recover,
        model=run.QWEN if args.mode=='qwen' else 'SystemLanguageModel.default',
        readable=args.readable,layout=args.layout,summary=run.summarize(rows),runs=rows)
    path=root/(name+'.json')
    path.write_text(json.dumps(data,indent=2,ensure_ascii=False)+'\n')
    print(path,data['summary'])


if __name__=='__main__':
    main()
