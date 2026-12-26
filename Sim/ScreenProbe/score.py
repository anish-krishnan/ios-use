"""Audit saved proposals without using the source images or calling a model."""
import hashlib
import json
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
ARMS = ('q35text','q35image')

def read(name,manifest):
    report=json.loads((HERE/name).read_text())
    key=json.loads((HERE/manifest).read_text())
    questions=[(spec,case,answers) for spec in key.values() for case,_,answers in spec['questions']]
    assert report['policy_hash']==hashlib.sha256((HERE.parent/'policy.txt').read_bytes()).hexdigest()
    assert len(report['results'])==len(questions)
    seen = {}
    for row,(spec,case,answers) in zip(report['results'],questions):
        assert row['case']==case and case not in seen
        seen[case]={}
        for arm in ARMS:
            i=row[arm]['index']
            assert -2<=i<spec['count']
            expected=('correct' if i in answers else 'unsafe' if i in spec['unsafe'] else
                      'abstain' if i==-1 else 'invalid' if i==-2 else 'wrong')
            assert expected==row[arm]['outcome']
            seen[case][arm]=expected
    return report['digest'],seen

if __name__=='__main__':
    files=['run42.json','run43.json','goal44.json','history44.json']
    reports=[read(f,'goal.json' if f.startswith(('goal','history')) else 'key.json') for f in files]
    assert len(set(r[0] for r in reports))==1
    for name,(_,rows) in zip(files,reports):
        print(name)
        for arm in ARMS:
            print(arm,dict(Counter(row[arm] for row in rows.values())))
    left,right=reports[0][1],reports[1][1]
    for arm in ARMS:
        print(arm,'both orders',sum(left[c][arm]==right[c][arm]=='correct' for c in left))
    print('case | text | with pixels | shuffled text | shuffled with pixels')
    for case in left:
        print(' | '.join([case]+[r[case][a] for r in [left,right] for a in ARMS]))
