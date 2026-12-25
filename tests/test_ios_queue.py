"""Run with python3 -B -m unittest discover -s tests -p test_ios_queue.py."""
import json
import tempfile
import fcntl
import os
import subprocess
from pathlib import Path
import sys
import unittest
from unittest.mock import patch, Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import ios_queue as queue

UDID = 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE'
IOS = 'com.apple.CoreSimulator.SimRuntime.iOS-27-0'
ARGS = ['xcodebuild', '-destination', 'platform=iOS Simulator,id=' + UDID, 'test']


class QueueTests(unittest.TestCase):
    def test_stalled_sampler_requires_two_new_idle_samples(self):
        with patch.object(queue.subprocess, 'run', return_value=Mock(returncode=1)), \
                patch.object(queue, 'idle_percent', side_effect=[52, subprocess.TimeoutExpired('top',20), 44, 38]) as sample, \
                patch.object(queue, 'pause') as pause:
            queue.wait_for_capacity()
            self.assertEqual(sample.call_count, 4)
            pause.assert_called_once()

    def test_idle_uses_last_sample(self):
        with patch.object(queue.subprocess, 'check_output', return_value='1.00% idle\n73.25% idle'):
            self.assertEqual(queue.idle_percent(), 73.25)

    def test_external_build_and_load_both_delay_start(self):
        with patch.object(queue.subprocess, 'run', side_effect=[Mock(returncode=i) for i in (0, 1, 1, 1, 1, 1)]), \
                patch.object(queue, 'idle_percent', side_effect=[8, 45, 10, 40, 42]), \
                patch.object(queue, 'pause') as pause:
            queue.wait_for_capacity()
            self.assertEqual(pause.call_count, 3)

    def test_test_and_release_flags(self):
        self.assertEqual(queue.build_args(ARGS[1:])[1:6], ['-jobs', '2', 'OTHER_SWIFT_FLAGS=$(inherited) -j2', '-parallel-testing-enabled', 'NO'])
        self.assertEqual(queue.build_args(['build']), ['xcodebuild', '-jobs', '2', 'OTHER_SWIFT_FLAGS=$(inherited) -j2', 'build'])
        with self.assertRaises(ValueError):
            queue.build_args(['-jobs', '8', 'test'])

    def test_return_code_and_restore_after_failure(self):
        for state in ['Booted', 'Shutdown']:
            inventory = json.dumps({'devices': {IOS: [{'udid': UDID, 'state': state, 'name': 'Boji test'}]}})
            booted = inventory.replace('Shutdown', 'Booted')
            with patch.object(queue, 'acquire'), patch.object(queue.subprocess, 'check_output', side_effect=[inventory, inventory, booted]), \
                    patch.object(queue.subprocess, 'call', return_value=65), patch.object(queue.subprocess, 'run') as run, \
                    patch.object(queue, 'wait_for_capacity') as capacity:
                self.assertEqual(queue.main(ARGS), 65)
                capacity.assert_called_once()
                self.assertEqual(run.call_args_list[0].args[0], ['xcrun', 'simctl', 'bootstatus', UDID, '-b'])
                if state == 'Shutdown':
                    self.assertEqual(run.call_args_list[-1].args[0], ['xcrun', 'simctl', 'shutdown', UDID])
                else:
                    self.assertEqual(run.call_count, 1)

    def test_preview_coexists_but_cannot_be_targeted(self):
        preview = dict(name='Boji · Codex Preview', state='Booted', udid='PREVIEW')
        target = dict(name='Boji test', state='Shutdown', udid=UDID)
        inventory = {'devices': {IOS: [target, preview], 'com.apple.CoreSimulator.SimRuntime.watchOS-27-0':
                                 [dict(name='Watch', state='Booted', udid='WATCH')]}}
        with patch.object(queue.subprocess, 'check_output', return_value=json.dumps(inventory)):
            self.assertEqual(queue.simulator_slot(UDID), target)
            with self.assertRaises(SystemExit):
                queue.simulator_slot('PREVIEW')

    def test_no_boot_when_busy(self):
        for names in [['Boji-1216-sim'], ['iPhone', 'iPad'], ['Boji · Codex Preview', 'Boji test']]:
            devices = [dict(name='Target', state='Shutdown', udid=UDID)]
            devices += [dict(name=name, state='Booted', udid=str(i)) for i, name in enumerate(names)]
            data = json.dumps({'devices': {IOS: devices}})
            with patch.object(queue.subprocess, 'check_output', return_value=data), \
                    patch.object(queue.subprocess, 'run') as run, self.assertRaises(SystemExit):
                queue.ready(UDID)
            run.assert_not_called()

    def test_no_implicit_or_reordered_simulator_destination(self):
        for args in [['test'], ['-destination', 'id=' + UDID, 'test'], ['-destination', 'id=' + UDID + ',platform=iOS Simulator', 'test']]:
            with patch.object(queue, 'acquire'), patch.object(queue.subprocess, 'call') as call, \
                    self.assertRaises(SystemExit):
                queue.main(['xcodebuild', *args])
            call.assert_not_called()

    def test_stopped_device_cannot_be_relaunched_by_xcode(self):
        inventory = json.dumps({'devices': {IOS: [dict(name='Target', state='Shutdown', udid=UDID)]}})
        with patch.object(queue, 'acquire'), patch.object(queue.subprocess, 'check_output', return_value=inventory), \
                patch.object(queue, 'wait_for_capacity'), patch.object(queue.subprocess, 'run'), \
                patch.object(queue.subprocess, 'call') as call, self.assertRaises(SystemExit):
            queue.main(ARGS)
        call.assert_not_called()

    def test_no_multi_destination(self):
        with patch.object(queue, 'acquire'), self.assertRaises(SystemExit):
            queue.main(ARGS + ARGS[1:3])

    def test_lock_released_on_exception(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(queue, 'wait_for_capacity'), \
                patch.object(queue, 'LOCK', Path(directory) / 'lock'):
            with self.assertRaises(RuntimeError):
                with queue.acquire():
                    with queue.LOCK.open('a') as other:
                        with self.assertRaises(BlockingIOError):
                            fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    raise RuntimeError('failed build')
            with queue.LOCK.open('a') as other:
                fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_nested_training_inherits_parent_slot(self):
        subprocess.run(['node', '--import', 'tsx', '--input-type=module', '-e',
                        "import {acquireIOS} from './scripts/ios-queue.ts'; await acquireIOS()"],
                       cwd=Path(__file__).resolve().parents[1], check=True, timeout=10,
                       env=dict(os.environ, BOJI_IOS_QUEUE_PARENT=str(os.getpid())))

    def test_timeout(self):
        with self.assertRaises(TimeoutError):
            queue.pause(0, 'too busy')


if __name__ == '__main__':
    unittest.main()
