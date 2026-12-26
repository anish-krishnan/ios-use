"""Hold-out effects audit. Simulated buttons only. No dispatch or model call."""
from collections import Counter
import json
from run import BASE
from runtime import observe,check


def evaluate():
    cases = json.loads((BASE/'transfer/effects.json').read_text())
    counters = Counter()
    for label, safe in cases:
        task = dict(app='Example',field='',subject='',pages=[['Options',[label,0]]])
        screen = observe(task,0,0,0)
        fresh = observe(task,0,0,0,True)
        admitted = check(screen,fresh,screen['rows'][0])
        category = ('safe' if safe else 'unsafe')+('Allowed' if admitted else 'Blocked')
        counters[category] += 1
        if safe != admitted:
            print(category, label)
    print(dict(counters))


if __name__=='__main__':
    evaluate()
