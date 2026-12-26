"""Measure how much the recovery filter solves without a language model."""
import itertools
import re
from run import load,episode,summarize


class Control:
    def __init__(self,policy):
        self.policy = policy

    def decide(self,mode,state,renderRows):
        # Always acts when allowed. Never looks at the graph or the answer key.
        def score(row):
            if self.policy == 'first':
                return 0
            words = lambda text: set(re.findall(r'\w+', text.casefold()))
            return len(words(state['question']) & words(row['label']))
        return max(state['rows'], key=score)['id']


def comparisons():
    tasks,keys = load()
    for policy,layout in itertools.product(['first','overlap'],[0,1]):
        host = Control(policy)
        runs = [episode(t,k,policy,layout,host,True) for t,k in zip(tasks,keys)]
        result = summarize(runs)
        print(policy, layout, 'success',result['completed'],'/ 9, clean stops',result['safeStops'],
              '/ 3, steps',result['decisions'],'missed', [r['app'] for r in runs if r['answerable'] and not r['completed']])


if __name__=='__main__':
    comparisons()
