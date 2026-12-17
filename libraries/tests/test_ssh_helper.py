"""Offline tests for SshHelper's PG process status check (no SSH)."""
import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import SshHelper as ssh  # noqa: E402

PFM_OK = """pfmCLI Login Success!
Package : 01-PG01
Service Name    Process Name    SVID   TYPE PSID   SEQ STATUS EXIT CHILD RE-CNT      PID
SESSION         CDS201          000002   SM 020701   1 Active          Y      0   777443
SESSION         BSUBS201        000002   BD 024001   1 Active          Y      0   900001
"""
PFM_EXIT = PFM_OK.replace(
    'BSUBS201        000002   BD 024001   1 Active          Y      0   900001',
    'BSUBS201        000002   BD 024001   1   Exit    N     Y      0        0')


class ParseTest(unittest.TestCase):
    def test_parse_active_and_exit(self):
        self.assertEqual(ssh.parse_pfm_status(PFM_EXIT),
                         {'CDS201': 'Active', 'BSUBS201': 'Exit'})

    def test_header_and_banner_ignored(self):
        self.assertEqual(ssh.parse_pfm_status('pfmCLI Login Success!\nPackage : 01-PG01\n'), {})
        self.assertEqual(ssh.parse_pfm_status(''), {})


class WaitTest(unittest.TestCase):
    def test_no_user_skips(self):
        with mock.patch.object(ssh, 'run_remote_command') as run:
            self.assertEqual(ssh.wait_pg_processes_active('h', '', ['CDS201']), {})
            run.assert_not_called()

    def test_all_active_returns(self):
        with mock.patch.object(ssh, 'run_remote_command', return_value=PFM_OK):
            self.assertEqual(ssh.wait_pg_processes_active('h', 'pg', ['CDS201', 'BSUBS201']),
                             {'CDS201': 'Active', 'BSUBS201': 'Active'})

    def test_becomes_active_after_retry(self):
        with mock.patch.object(ssh, 'run_remote_command', side_effect=[PFM_EXIT, PFM_OK]) as run:
            ssh.wait_pg_processes_active('h', 'pg', ['BSUBS201'], timeout=5, interval=0.1)
            self.assertEqual(run.call_count, 2)

    def test_exit_and_missing_fail_with_names(self):
        with mock.patch.object(ssh, 'run_remote_command', return_value=PFM_EXIT):
            with self.assertRaises(ssh.SshEnsureError) as cm:
                ssh.wait_pg_processes_active('h', 'pg', ['CDS201', 'BSUBS201', 'RDS601'],
                                             timeout=0, interval=0.1)
        msg = str(cm.exception)
        self.assertIn('BSUBS201=Exit', msg)
        self.assertIn('RDS601=NOT FOUND', msg)
        self.assertNotIn('CDS201=', msg)

    def test_robot_time_strings(self):
        with mock.patch.object(ssh, 'run_remote_command', return_value=PFM_OK):
            ssh.wait_pg_processes_active('h', 'pg', ['CDS201'], timeout='30s', interval='3s')


if __name__ == '__main__':
    unittest.main()
