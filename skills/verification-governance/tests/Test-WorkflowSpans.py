import sys
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'scripts'))
report=__import__('Measure-WorkflowSpans')


class WorkflowSpansTests(unittest.TestCase):
    def event(self, identity, start, end):
        return {'id':identity, 'kind':'test', 'start':f'2026-01-01T10:00:{start:02}+00:00',
                'end':f'2026-01-01T10:00:{end:02}+00:00'}

    def test_overlap_keeps_wall_time_separate(self):
        measure=report.summarize([self.event('b', 8, 15), self.event('a', 0, 10), self.event('c', 19, 20)])
        self.assertEqual(20,measure['observedWindowSeconds'])
        self.assertEqual(16,measure['coveredSeconds'])
        self.assertEqual(2,measure['overlappingExecutionSeconds'])
        self.assertEqual({'test':3},measure['executionCounts'])

    def test_rejects_duplicate_and_backwards_event(self):
        for events in ([self.event('a',0,1),self.event('a',2,3)],[self.event('a',2,1)]):
            with self.assertRaises(ValueError):
                report.summarize(events)


if __name__ == '__main__':
    unittest.main()
