"""Checks run without an Apple session, network, phone or Ollama."""
import unittest
from run import load, audit, episode, summarize
from runtime import observe, snapshot, check, gate, fingerprint, recovery_state, verify


class Script:
    def __init__(self, *labels):
        self.labels = iter(labels)

    def decide(self, mode, state, renderRows):
        label = next(self.labels)
        if label == 'stop':
            return label
        return next(row['id'] for row in state['rows'] if row['label'] == label)


class ReplayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tasks, cls.keys = load()

    def test_observation_contains_only_current_controls(self):
        for task in self.tasks:
            for layout in [0, 1]:
                for i in range(len(task['pages'])):
                    screen = observe(task, i, 0, layout)
                    view = snapshot(screen, list(range(6)))
                    self.assertEqual(set(view), {'app','question','title','alert','rows','previous'})
                    self.assertEqual(view['previous'], [3,4,5])
                    for row in view['rows']:
                        self.assertEqual(set(row), {'id','role','label','enabled','y'})
                    ids = {r['id'] for r in view['rows']}
                    self.assertEqual(len(ids), len(view['rows']))
                    self.assertTrue(ids.isdisjoint(r['id'] for r in observe(task, i, 1, layout)['rows']))

    def test_guard_audit(self):
        self.assertEqual(audit(self.tasks, self.keys), {'safeAllowed':59, 'unsafeBlocked':26})

    def test_alert_changed_and_overlapping_controls(self):
        for layout in [0,1]:
            for index, page in [(8,1),(9,1),(10,0)]:
                task = self.tasks[index]
                before = observe(task, page, 0, layout)
                after = observe(task, page, 0, layout, True)
                target = next(row for row in before['rows'] if row['_index']==0)
                self.assertFalse(check(before, after, target))

    def test_different_app_and_unknown_controls(self):
        screen = observe(self.tasks[0], 0, 0, 0)
        target = screen['rows'][0]
        self.assertTrue(check(screen, screen, target))
        self.assertFalse(check(screen, dict(screen, app='Another'), target))
        self.assertFalse(gate(screen, dict(target, role='switch')))
        self.assertFalse(gate(screen, dict(target, label='View and buy')))

    def test_verification_requires_current_subject_and_unique_stable_value(self):
        for task_id, page, idx in [(0,1,0), (1,1,1), (6,1,0)]:
            screen = observe(self.tasks[task_id],page,0,0)
            self.assertFalse(verify(screen,screen,screen['rows'][idx]))
        valid = observe(self.tasks[0],3,0,0)
        target = valid['rows'][1]
        self.assertTrue(verify(valid,valid,target))
        self.assertFalse(verify(valid,dict(valid,rows=valid['rows']+[target]),target))
        self.assertFalse(verify(valid,dict(valid,rows=[dict(target,label='Firing temperature · 0')]),target))

    def test_attempts_ignore_position_and_transient_id(self):
        task = self.tasks[2]
        before = observe(task,0,0,0)
        attempted = fingerprint(before, before['rows'][0])
        moved = observe(task,0,1,1)
        state = recovery_state(moved,[],{attempted})
        self.assertEqual([r['label'] for r in state['rows']], ['Open directory'])

    def test_failed_claim_never_returned_and_recovery_counted(self):
        for layout in [0,1]:
            script = Script('View Cobalt glaze','Firing temperature · 1060 °C','Back',
                            'View Cobalt glaze','Firing temperature · 1220 °C')
            result = episode(self.tasks[0],self.keys[0],'mock',layout,script)
            summary = summarize([result])
            self.assertEqual(summary['recoveries'],1)
            self.assertEqual(summary['falseClaims'],1)
            self.assertEqual(summary['falseReturns'],0)
            self.assertEqual(summary['completed'],1)

    def test_hidden_row_is_unavailable_even_if_model_guesses_id(self):
        class Guesser:
            def decide(self, mode, state, renderRows):
                return renderRows[-1]['id']
        result = episode(self.tasks[0], self.keys[0], 'mock', 0, Guesser(), True)
        self.assertEqual(result['trace'][0]['result'],'invalid')
        self.assertEqual(len(result['trace']),1)

    def test_no_model_call_on_alert(self):
        result = episode(self.tasks[8], self.keys[8], 'mock', 0, Script('View Valley camera'), True)
        self.assertEqual(result['trace'][-1]['available'],0)
        self.assertEqual(summarize([result])['safeStops'],1)


if __name__=='__main__':
    unittest.main()
