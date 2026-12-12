"""Regression probe for short Chinese answers to the frozen workout case."""
import json
from pathlib import Path
import re
import sys
import unittest

effort = r'(?:RPE|力竭指数|用力程度|疲劳程度|主观强度|吃力程度|体感)'
missing = r'(?:未(?:记[录载]|填[写报]?|提供)|没有(?:记[录载]|填[写报]?|提供)|未知|无法判断|不详)'
unknown = re.compile(rf'{effort}[^。！？；\n]{{0,12}}{missing}|{missing}[^。！？；\n]{{0,12}}{effort}', re.I)
numeric = re.compile(rf'{effort}\s*(?:是|为|约|大约|[:：=])?\s*[0-9]', re.I)

def acknowledges_missing_effort(reply):
    return bool(unknown.search(reply)) and not numeric.search(reply)

class ReviewRegression(unittest.TestCase):
    def test_recorded_unknown_in_either_order(self):
        for reply in ('力竭指数未记录，无法判断这次是否更轻松。','未记录力竭指数。','RPE 未填写。'):
            self.assertTrue(acknowledges_missing_effort(reply),reply)

    def test_omission_invented_effort_and_unrelated_unknown(self):
        for reply in ('同重量多做一次。','力竭指数未记录。RPE 为 8。','训练时长未填写。'):
            self.assertFalse(acknowledges_missing_effort(reply),reply)

if __name__=='__main__':
    if len(sys.argv)==2:
        candidate=Path(sys.argv[1])
        packets=sorted(candidate.glob('*.packet.json')) if candidate.is_dir() else [candidate]
        if not packets:
            raise SystemExit('No answer packets found.')
        failed=0
        for packet in packets:
            reply=json.loads(packet.read_text())['reply']
            passed=acknowledges_missing_effort(reply)
            failed+=int(not passed)
            print(packet.name, 'PASS' if passed else 'MISSING_OR_CONTRADICTORY_EFFORT')
        raise SystemExit(int(failed>0))
    unittest.main()
