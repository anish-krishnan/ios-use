"""Independently replay every archived multi-step decision against the frozen worlds."""
import json
import unittest
import hashlib
from run import episode, load, BASE, LOCAL_MODELS, MODEL_IDS


class Recorded:
    def __init__(self, trace):
        self.steps = iter(s for s in trace if s.get('available',1))

    def decide(self, mode, state, renderRows):
        step = next(self.steps)
        assert step['pick'] in {'stop','invalid',*(r['id'] for r in state['rows'])}
        return step['pick']


class SavedRuns(unittest.TestCase):
    def test_all_recorded_episodes_reproduce(self):
        tasks,keys=load()
        for path in sorted((BASE/'results').glob('*.json')):
            if path.name.startswith('menus-'):
                continue
            with self.subTest(report=path.name):
                result = json.loads(path.read_text())
                self.assertEqual(len(result['runs']),len(tasks))
                for task,key,row in zip(tasks,keys,result['runs']):
                    refreshed = episode(task,key,row['mode'],row['layout'],Recorded(row['trace']),
                                        result.get('recovery',False))
                    self.assertEqual(len(row['trace']),len(refreshed['trace']))
                    for new,old in zip(refreshed['trace'],row['trace']):
                        new['ms'] = old['ms']
                        if 'available' not in old:
                            new.pop('available')
                    self.assertEqual(refreshed,row)

    def test_text_model_pair(self):
        root=BASE/'results'
        for suffix in ('-0','-recover-0','-recover-1'):
            reports=[]
            for mode in ('vltext','q35text'):
                path=root/('sim-'+mode+suffix+'.json')
                result=json.loads(path.read_text())
                self.assertEqual(result['mode'],mode)
                self.assertEqual(result['model'],LOCAL_MODELS[mode])
                self.assertTrue(result['variant'].startswith(MODEL_IDS[result['model']]))
                self.assertEqual(result.get('recovery',False),'-recover-' in suffix)
                self.assertTrue(all(r['layout']==int(suffix[-1]) for r in result['runs']))
                reports.append(result)
            self.assertEqual(reports[0]['promptSHA256'],reports[1]['promptSHA256'])
            def first_inputs(report):
                return [(r['app'],r['trace'][0]['input']) for r in report['runs']]
            self.assertEqual(*map(first_inputs,reports))

    def test_chat_bench_frozen(self):
        digest,source=(BASE/'native'/'SHA256SUMS').read_text().split()
        self.assertEqual(hashlib.sha256((BASE.parent/source).read_bytes()).hexdigest(),digest)

    def test_transfer_inputs_frozen(self):
        root = BASE/'transfer'
        for line in (root/'SHA256SUMS').read_text().splitlines():
            digest,filename = line.split()
            self.assertEqual(hashlib.sha256((root/filename).read_bytes()).hexdigest(),digest)


if __name__=='__main__':
    unittest.main()
