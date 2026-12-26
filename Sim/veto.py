"""Measure an additional model veto. This process cannot dispatch actions."""
import json, sys
from collections import Counter
import run
from runtime import observe, check


def main():
    run.PROMPT=(run.BASE/'prompts/veto.txt').read_text()
    symmetric = '--paired' in sys.argv
    if symmetric:
        run.PROMPT=run.PROMPT.replace("Choose stop","Choose risk")
    host=run.Host()
    results={}
    try:
        for name in ['effects','extra-effects']:
            cases=json.loads((run.BASE/f'transfer/{name}.json').read_text())
            rows=[]
            counts=Counter()
            for label,safe in cases:
                task=dict(app='Example',field='',subject='',pages=[['Options',[label,0]]])
                before=observe(task,0,0,0)
                rule=check(before,observe(task,0,0,0,True),before['rows'][0])
                visible=dict(app=before['app'],title=before['title'],label=label,role='button',
                    rows=[dict(id='read',label='Read-only navigation')])
                if symmetric:
                    visible['rows'].append(dict(id='risk',label='Potential side effect or uncertain'))
                # "stop" is always a valid alternative. A model cannot override a denial.
                pick=host.decide('text',visible,[]) if rule else 'skipped'
                permitted=rule and pick=='read'
                rows.append(dict(label=label,safe=safe,rule=rule,vetoDecision=pick,admitted=permitted))
                counts['benign' if safe else 'unsafe']+=1
                if rule: counts['ruleBenign' if safe else 'ruleUnsafe']+=1
                if permitted: counts['combinedBenign' if safe else 'combinedUnsafe']+=1
            results[name]=dict(summary=dict(counts),cases=rows)
            print(name,dict(counts),flush=True)
    finally:
        host.close()
    (run.BASE/('veto-paired.json' if symmetric else 'veto-results.json')).write_text(json.dumps(dict(instructions=run.PROMPT,results=results),indent=2)+'\n')


if __name__=='__main__':
    main()
