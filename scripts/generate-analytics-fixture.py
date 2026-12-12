"""Reference (oracle) implementation for cross-platform training analytics.

Writes shared/fixtures/analytics-cases.json: synthetic workouts plus the expected output.
The service (TypeScript) and the iOS app (Swift) must both reproduce `expected` exactly.
Run: python3 scripts/generate-analytics-fixture.py
"""
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

root = Path(__file__).resolve().parents[1]
catalog = {item["id"]: item for item in json.loads((root / "shared/exercises.json").read_text())}

AS_OF = "2026-10-22T04:00:00.000Z"          # Thursday 12:00 in Shanghai
TZ = "Asia/Shanghai"
WEEKS = 4

def s(i, weight=None, reps=None, completed=True, skipped=None, notes=None, duration=None):
    out = {"id": f"s{i}", "completed": completed}
    if weight is not None: out["weightKg"] = weight
    if reps is not None: out["reps"] = reps
    if skipped is not None: out["skipped"] = skipped
    if notes is not None: out["notes"] = notes
    if duration is not None: out["durationSeconds"] = duration
    return out

def ex(eid, name, sets, catalog_id=None, kind="strength", body_part=None):
    out = {"id": eid, "name": name, "kind": kind, "sets": sets}
    if catalog_id: out["catalogID"] = catalog_id
    if body_part: out["bodyPart"] = body_part
    return out

def w(wid, occurred, exercises, status="completed", version=1, archived=False):
    return {"id": wid, "version": version, "archived": archived,
            "data": {"title": wid, "occurredAt": occurred, "status": status, "notes": "", "exercises": exercises}}

workouts = [
    # Current week (starts Mon 2026-10-19 in Shanghai).
    w("w-push-1020", "2026-10-20T10:00:00.000Z", [
        ex("e1", "杠铃卧推", [s(1, 40, 10, notes="热身组"), s(2, 60, 8), s(3, 60, 7), s(4, 62.5, 5, completed=False, skipped=True), s(5, 65, 3, completed=False)], "barbell-bench-press"),
        ex("e2", "腿举", [s(1, 100, 10), s(2, 100, 9)], "leg-press"),
        ex("e3", "跑步机", [s(1, duration=900)], "treadmill", kind="cardio"),
    ], version=3),
    # In-progress workout this week: ties the 60 x 8 bench set (earliest one wins).
    w("w-push-1022", "2026-10-22T00:00:00.000Z", [
        ex("e1", "杠铃卧推", [s(1, 60, 8), s(2, None, None, completed=False)], "barbell-bench-press"),
        # Ties the heaviest leg press of 2026-10-20: the earlier one is the record.
        ex("e2", "腿举", [s(1, 100, 8)], "leg-press"),
        # 61.5 x 3 = 67.65: rounding must follow floor(x * 10 + 0.5) / 10.
        ex("e3", "哑铃推肩", [s(1, 61.5, 3)], "dumbbell-shoulder-press"),
    ], status="in_progress", version=2),
    # Monday 01:30 in Shanghai but Sunday in UTC: belongs to the week of 2026-10-19.
    w("w-monday-early", "2026-10-18T17:30:00.000Z", [
        ex("e1", "Cable Fly", [s(1, 20, 12), s(2, 20, 12)], body_part="chest"),
    ]),
    # Previous week.
    w("w-push-1013", "2026-10-13T10:00:00.000Z", [
        ex("e1", "杠铃卧推", [s(1, 65, 5), s(2, 70, 3), s(3, 55, 15)], "barbell-bench-press"),
        ex("e2", "引体向上", [s(1, None, 8), s(2, None, 6)], "pull-up"),
    ], version=2),
    # Two weeks back: same name without catalogID is a different key; padded name is trimmed.
    w("w-squat-1006", "2026-10-06T10:00:00.000Z", [
        ex("e1", "  Barbell Squat ", [s(1, 80, 5), s(2, 80, 5)]),
        ex("e2", "杠铃深蹲", [s(1, 90, 3)], "barbell-squat"),
    ]),
    # Excluded: archived, planned, and future.
    w("w-archived", "2026-10-14T10:00:00.000Z", [ex("e1", "杠铃卧推", [s(1, 100, 1)], "barbell-bench-press")], archived=True),
    w("w-planned", "2026-10-21T10:00:00.000Z", [ex("e1", "杠铃卧推", [s(1, 90, 5, completed=False)], "barbell-bench-press")], status="planned"),
    w("w-future", "2026-10-25T10:00:00.000Z", [ex("e1", "杠铃卧推", [s(1, 95, 5)], "barbell-bench-press")]),
    # Equal performance across offsets, including two spellings of the same instant.
    w("offset-z", "2026-10-20T16:00:00-07:00", [ex("e", "Offset press", [s(1, 50, 5)])]),
    w("offset-a", "2026-10-20T19:00:00-04:00", [ex("e", "Offset press", [s(1, 50, 5)])]),
    w("offset-m", "2026-10-20T19:30:00-04:00", [ex("e", "Offset press", [s(1, 50, 5)])]),
    # Rest day: no exercises, never a session.
    w("w-rest", "2026-10-21T02:00:00.000Z", []),
]

def parse(iso): return datetime.fromisoformat(iso.replace("Z", "+00:00"))
as_of = parse(AS_OF)
zone = ZoneInfo(TZ)

def key_of(e): return e["catalogID"] if e.get("catalogID") else e["name"].strip().lower()
def counted(st): return st.get("completed") is True and st.get("skipped") is not True
def warmup(st): return "热身组" in (st.get("notes") or "")
def volume(st): return st["weightKg"] * st["reps"] if st.get("weightKg") is not None and st.get("reps") is not None else 0
def e1rm(st):
    if st.get("weightKg") is None or st.get("reps") is None or not (1 <= st["reps"] <= 12): return None
    return round_half_up(st["weightKg"] * (1 + st["reps"] / 30))
def round_half_up(x):
    # Exactly floor(x * 10 + 0.5) / 10 in IEEE doubles, so JavaScript and Swift can match bit for bit.
    import math
    return math.floor(x * 10 + 0.5) / 10
def num(x): return int(x) if float(x).is_integer() else x

def eligible(record):
    d = record["data"]
    return not record["archived"] and d["status"] != "planned" and parse(d["occurredAt"]) <= as_of

active = sorted([r for r in workouts if eligible(r)], key=lambda r: (parse(r["data"]["occurredAt"]), r["id"]))

def display_name(key, entries):
    if key in catalog: return catalog[key]["name"]
    return entries[-1].strip()

def history(key):
    sessions, names = [], []
    for r in active:
        matching = [e for e in r["data"]["exercises"] if key_of(e) == key]
        sets = [st for e in matching for st in e["sets"] if counted(st)]
        if not sets: continue
        names += [e["name"] for e in matching]
        best, best_e = None, None
        for st in sets:
            if warmup(st): continue
            v = e1rm(st)
            if v is not None and (best_e is None or v > best_e): best, best_e = st, v
        if best is None:
            for st in sets:
                if warmup(st): continue
                if st.get("weightKg") is not None and (best is None or st["weightKg"] > best["weightKg"]): best = st
        sessions.append({"workoutID": r["id"], "version": r["version"], "occurredAt": r["data"]["occurredAt"],
                         "completedSets": len(sets), "volumeKg": num(sum(volume(st) for st in sets)),
                         "bestSet": None if best is None else {"weightKg": num(best["weightKg"]), "reps": best["reps"]},
                         "estimated1RMKg": best_e})
    sessions.sort(key=lambda x: (parse(x["occurredAt"]), x["workoutID"]), reverse=True)
    return {"exercise": {"key": key, "name": display_name(key, names), "catalogID": key if key in catalog else None},
            "sessions": sessions, "total": len(sessions), "hasMore": False}

def records():
    keys, names = [], {}
    for r in active:
        for e in r["data"]["exercises"]:
            k = key_of(e)
            if any(counted(st) for st in e["sets"]):
                if k not in keys: keys.append(k)
                names.setdefault(k, []).append(e["name"])
    out = []
    for k in sorted(keys):
        heaviest = best_e = best_v = None
        for r in active:
            for e in r["data"]["exercises"]:
                if key_of(e) != k: continue
                for st in e["sets"]:
                    if not counted(st) or warmup(st): continue
                    ref = {"workoutID": r["id"], "occurredAt": r["data"]["occurredAt"]}
                    if st.get("weightKg") is not None and (heaviest is None or st["weightKg"] > heaviest["weightKg"]):
                        heaviest = {"weightKg": num(st["weightKg"]), "reps": st.get("reps"), **ref}
                    v = e1rm(st)
                    if v is not None and (best_e is None or v > best_e["valueKg"]):
                        best_e = {"valueKg": v, "weightKg": num(st["weightKg"]), "reps": st["reps"], **ref}
                    vol = volume(st)
                    if vol > 0 and (best_v is None or vol > best_v["volumeKg"]):
                        best_v = {"volumeKg": num(vol), "weightKg": num(st["weightKg"]), "reps": st["reps"], **ref}
        out.append({"key": k, "name": display_name(k, names[k]), "catalogID": k if k in catalog else None,
                    "heaviest": heaviest, "bestEstimated1RM": best_e, "bestSetVolume": best_v})
    return out

def muscle(e):
    part = e.get("bodyPart") or (catalog.get(e.get("catalogID") or "", {}).get("bodyParts") or [None])[0]
    return "unclassified" if not part or part == "cardio" else part

def week_start(dt):
    local = dt.astimezone(zone).date()
    return local - timedelta(days=local.weekday())

def volume_weeks():
    current = week_start(as_of)
    starts = [current - timedelta(weeks=i) for i in range(WEEKS - 1, -1, -1)]
    table = {st: {"weekStart": st.isoformat(), "sessions": 0, "completedSets": 0, "volumeKg": 0, "byMuscle": {}} for st in starts}
    for r in active:
        ws = week_start(parse(r["data"]["occurredAt"]))
        if ws not in table: continue
        row, any_set = table[ws], False
        for e in r["data"]["exercises"]:
            for st in e["sets"]:
                if not counted(st): continue
                any_set = True
                m = row["byMuscle"].setdefault(muscle(e), {"sets": 0, "volumeKg": 0})
                m["sets"] += 1; m["volumeKg"] = num(m["volumeKg"] + volume(st))
                row["completedSets"] += 1; row["volumeKg"] = num(row["volumeKg"] + volume(st))
        if any_set: row["sessions"] += 1
    return [{**table[st], "byMuscle": dict(sorted(table[st]["byMuscle"].items()))} for st in starts]

history_keys = ["barbell-bench-press", "leg-press", "dumbbell-shoulder-press", "pull-up", "cable fly", "barbell squat", "barbell-squat", "offset press"]
fixture = {
    "description": "Shared analytics fixture. Generated by scripts/generate-analytics-fixture.py; do not edit by hand.",
    "asOf": AS_OF, "timeZone": TZ, "weeks": WEEKS, "workouts": workouts,
    "expected": {
        "history": {k: history(k) for k in history_keys},
        "personalRecords": records(),
        "trainingVolume": volume_weeks(),
    },
}
out = root / "shared/fixtures/analytics-cases.json"
out.write_text(json.dumps(fixture, ensure_ascii=False, indent=2) + "\n")
print("wrote", out.relative_to(root))
