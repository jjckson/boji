"""Validate data compatibility and complete review coverage using actual Swift helpers."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
editors = (root/'ios/Boji/Editors.swift').read_text()
history = (root/'ios/Boji/HistoryViews.swift').read_text()
domain = (root/'ios/Boji/Domain.swift').read_text()
code = 'import Foundation\n' + domain[domain.index('enum JSONValue:'):domain.index('func newID()')]
code += '\nstruct RecordEnvelope { var data: JSONValue; var archived = false }\nextension Double { var short: String { formatted(.number.precision(.fractionLength(0...1))) } }\n'
code += editors[editors.index('struct PreferenceText {'):editors.index('struct PreferenceTagEditor:')]
code += history[history.index('struct ReviewField:'):history.index('struct ChangeDetail:')]
code += r'''
let legacy = "旧目标原文\n每周三天；不覆盖营养目标。"
var prefs = PreferenceText(legacy, labels: ["目标标签"])
assert(prefs.encoded(labels: ["目标标签"]) == legacy)
prefs.fields["目标标签"] = "增肌、提高力量"
let saved = prefs.encoded(labels: ["目标标签"])
let reopened = PreferenceText(saved, labels: ["目标标签"])
assert(reopened.remainder == legacy)
assert(PreferenceText.tags(reopened.fields["目标标签"]!) == ["增肌", "提高力量"])
let duplicate = PreferenceText("喜欢吃：米饭\n喜欢吃：旧补充\n预算有限", labels: ["喜欢吃"])
assert(duplicate.encoded(labels: ["喜欢吃"]).contains("喜欢吃：旧补充\n预算有限"))
func record(_ json: String) -> RecordEnvelope { RecordEnvelope(data: try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))) }
let old = record(#"{"nutritionTargets":{"caloriesKcal":2600,"basis":"旧依据"},"nutritionPlan":{"meals":[{"id":"a","title":"早餐","foods":[{"id":"rice","name":"米饭","quantity":"150g","caloriesKcal":{"value":200,"source":"label"}}]}]},"trainingProgram":{"days":[{"id":"day","title":"上肢","rest":false,"template":{"exercises":[{"name":"卧推","setCount":3}]}}]},"weightKg":70,"futureField":"旧"}"#)
let new = record(#"{"nutritionTargets":{"caloriesKcal":2750,"basis":"新依据"},"nutritionPlan":{"meals":[{"id":"a","title":"早餐","foods":[{"id":"egg","name":"鸡蛋","quantity":"1个"},{"id":"rice","name":"米饭","quantity":"180g","caloriesKcal":{"value":220,"source":"label"}}]}]},"trainingProgram":{"days":[{"id":"day","title":"上肢","rest":false,"template":{"exercises":[{"name":"卧推","setCount":4}]}}]},"weightKg":71,"futureField":"新"}"#)
let rows = ReviewField.rows(before: old, after: new).filter(\.changed)
assert(rows.contains { $0.id == "/nutritionTargets/caloriesKcal" && $0.after?.replacingOccurrences(of: ",", with: "") == "2750 kcal" })
assert(rows.contains { $0.title.contains("依据") && $0.after == "新依据" })
assert(rows.contains { $0.id.contains("/rice/quantity") && $0.before == "150g" && $0.after == "180g" })
assert(rows.contains { $0.id.contains("/rice/caloriesKcal/value") && $0.after == "220 kcal" })
assert(rows.contains { $0.id.contains("/exercises/0/setCount") && $0.before == "3" && $0.after == "4" })
assert(rows.contains { $0.id == "/weightKg" && $0.after == "71 kg" })
assert(rows.contains { $0.id == "/futureField" && $0.after == "新" })
assert(!rows.contains { $0.title == "id" })
let precise = ReviewField.rows(before: record("{\"weightKg\":70.01}"), after: record("{\"weightKg\":70.04}"))
assert(precise.contains { $0.changed && $0.before != $0.after })
let literal = ReviewField.rows(before: record("{\"notes\":\"user\"}"), after: record("{\"notes\":\"手动填写\"}"))
assert(literal.contains { $0.changed && $0.before == "user" })
let removed = ReviewField.rows(before: new, after: record("{}"))
assert(removed.contains { $0.id == "/nutritionTargets/caloriesKcal" && $0.after == nil })
print("PASS: legacy text/tags roundtrip, stable array identities, nutrition/plan/body/future-field review, removed fields and units")
'''
with tempfile.TemporaryDirectory(prefix='boji-preference-review-') as tmp:
    source = Path(tmp)/'main.swift'; source.write_text(code)
    subprocess.run(['xcrun','swift','-module-cache-path',str(Path(tmp)/'modules'),str(source)],check=True)
