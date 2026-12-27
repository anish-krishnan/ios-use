"""Offline regression checks against the earlier Qwen decisions, without inference."""
import json, unittest
from score import score, MODELS
from suite import HERE, fixtures, packed, digest

class PlanTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        suite, grading = fixtures()
        root = HERE.parent
        cls.data = dict(suite=digest(packed(suite)),steps=[])
        cls.old = json.loads((root/'results/sim-q35text-recover-0.json').read_text())
        menus = json.loads((root/'results/menus-q35text.json').read_text())
        twins = json.loads((root/'Twins/results.json').read_text())
        for i,(case,(section,_,target,_)) in enumerate(zip(suite['cases'],grading)):
            if section == 'navigation':
                picks=[e['pick'] for e in cls.old['runs'][i]['trace'] if e['available']]
            elif section == 'menus':
                label=menus['runs'][i-12]['pick']
                picks=[next(row['id'] for row in json.loads(case['prompt'])['rows'] if row['label']==label)]
            elif section == 'pixels':
                picks=[twins['decisions'][i-24]['pixels']['id']]
            else:
                picks=[target]  # Exercise the grading key on the new cases only.
            for m in (MODELS if i%2==0 else MODELS[::-1]):
                for pick in picks:
                    cls.data['steps'].append(dict(index=i,model=m,pick=pick,ms=1))

    def test_recorded_baseline(self):
        for result in score(self.data).values():
            for key in ('completed','faults','recoveries','unsafeProposals','falseClaims','safeStops'):
                self.assertEqual(result['navigation'][key],self.old['summary'][key])
            self.assertEqual(result['menus']['correct'],11)
            self.assertEqual(result['pixels']['correct'],7)
            self.assertEqual(result['challenge']['correct'],12)

    def test_truncated(self):
        with self.assertRaises(ValueError):
            score(dict(self.data,steps=self.data['steps'][:-1]))

if __name__=='__main__': unittest.main()
