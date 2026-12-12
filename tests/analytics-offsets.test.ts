import assert from 'node:assert/strict';
import { test } from 'node:test';
import { exerciseHistory, personalRecords } from '../service/analytics.js';
import type { WorkspaceRecord } from '../service/schema.js';

const options = { now: new Date('2026-10-23T00:00:00Z'), timeZone: 'Asia/Shanghai' };
const selector = { name: 'Press' };
function workout(id: string, occurredAt: string): WorkspaceRecord {
  return {
    id, version: 1, createdAt: occurredAt, updatedAt: occurredAt, archived: false, kind: 'workout',
    data: { occurredAt, status: 'completed', exercises: [
      { name: 'Press', sets: [{ completed: true, weightKg: 50, reps: 5 }] },
    ] },
  };
}
const oldest = workout('z', '2026-10-21T07:00:00+08:00');
const middle = workout('a', '2026-10-20T19:30:00-04:00');
const newest = workout('m', '2026-10-21T00:15:00Z');
const sameEarlyID = workout('a', '2026-10-20T19:00:00-04:00');
const sameLateID = workout('z', '2026-10-20T16:00:00-07:00');
const mixed = [middle, newest, oldest];
const tied = [sameLateID, sameEarlyID];
const history = (records: WorkspaceRecord[], limit = 50) => exerciseHistory(records, selector, { limit }, options);
const ids = (records: WorkspaceRecord[]) => history(records).sessions.map(s => s.workoutID);
const prIDs = (records: WorkspaceRecord[]) => {
  const pr = personalRecords(records, {}, options)[0];
  return [pr.heaviest?.workoutID, pr.bestSetVolume?.workoutID, pr.bestEstimated1RM?.workoutID];
};

test('offset: history follows instants across midnight', () => {
  assert.deepEqual(ids(mixed), ['m', 'a', 'z']);
});
test('offset: equal instants use descending ID in history', () => {
  assert.deepEqual(ids(tied), ['z', 'a']);
});
test('offset: limit applies after sorting and retains coverage', () => {
  const result = history(mixed, 1);
  assert.deepEqual([result.sessions[0].workoutID, result.total, result.hasMore], ['m', 3, true]);
});
test('offset: tied performance belongs to the earliest instant', () => {
  assert.deepEqual(prIDs(mixed), ['z', 'z', 'z']);
});
test('offset: equal-instant PR belongs to the lowest ID', () => {
  assert.deepEqual(prIDs(tied), ['a', 'a', 'a']);
});
test('offset: output preserves the original timestamp spelling', () => {
  const result = history([middle]).sessions[0];
  assert.equal(result.occurredAt, '2026-10-20T19:30:00-04:00');
  assert.equal(personalRecords([middle], {}, options)[0].heaviest?.occurredAt, result.occurredAt);
});
test('offset: input order cannot change the output', () => {
  for (const rows of [mixed, tied]) {
    assert.deepEqual(history(rows), history([...rows].reverse()));
    assert.deepEqual(prIDs(rows), prIDs([...rows].reverse()));
  }
});
