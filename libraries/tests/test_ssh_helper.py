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


class RowsTest(unittest.TestCase):
    def test_rows_pid_and_recnt(self):
        rows = ssh.parse_pfm_rows(PFM_EXIT)
        self.assertEqual(rows['CDS201'], {'status': 'Active', 'recnt': '0', 'pid': '777443'})
        self.assertEqual(rows['BSUBS201'], {'status': 'Exit', 'recnt': '0', 'pid': '-'})

    def test_ps_lstart(self):
        ps = '  777443 Thu Dec 17 19:40:43 2026\n      1 Mon Aug  3 09:01:02 2026\n'
        self.assertEqual(ssh.parse_ps_lstart(ps),
                         {'777443': '12-17 19:40:43', '1': '08-03 09:01:02'})

    def test_table_shows_every_process(self):
        rows = ssh.parse_pfm_rows(PFM_EXIT)
        text = ssh.format_pfm_table(['CDS201', 'BSUBS201', 'RDS601'], rows,
                                    {'777443': '12-17 19:40:43'}, 'T')
        lines = text.splitlines()
        self.assertIn('777443', lines[2])
        self.assertIn('12-17 19:40:43', lines[2])
        self.assertNotIn('Active 아님', lines[2])
        self.assertIn('Exit', lines[3])
        self.assertIn('Active 아님', lines[3])
        self.assertIn('NOT FOUND', lines[4])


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

    def test_table_printed_with_start_time(self):
        out = PFM_OK + ssh._PS_MARK + '\n  777443 Thu Dec 17 19:40:43 2026\n'
        with mock.patch.object(ssh, 'run_remote_command', return_value=out) as run, \
                mock.patch.object(ssh, '_console') as con:
            ssh.wait_pg_processes_active('h', 'pg', ['CDS201'])
        self.assertIn('ps -eo pid=,lstart=', run.call_args[0][2])
        table = con.call_args_list[0][0][0]
        self.assertIn('CDS201', table)
        self.assertIn('12-17 19:40:43', table)

    def test_robot_time_strings(self):
        with mock.patch.object(ssh, 'run_remote_command', return_value=PFM_OK):
            ssh.wait_pg_processes_active('h', 'pg', ['CDS201'], timeout='30s', interval='3s')


PFM_CDS_EXIT = PFM_OK.replace(
    'CDS201          000002   SM 020701   1 Active          Y      0   777443',
    'CDS201          000002   SM 020701   1   Exit    N     Y      0        0')
PFM_CDS_NEW = PFM_OK.replace('777443', '888888')


class RestartTest(unittest.TestCase):
    def setUp(self):
        ssh._restarted_by_suite.clear()
        self.cmds = []

    def _fake(self, outputs):
        """stopMP/startMP 는 '' 를, 상태 조회는 outputs 를 차례로 돌려준다."""
        it = iter(outputs)

        def run(host, user, cmd, key_file='', timeout=60):
            self.cmds.append(cmd)
            if 'stopMP' in cmd or 'startMP' in cmd:
                return ''
            return next(it)
        return run

    def _restart(self, outputs, names=('CDS201',), **kw):
        with mock.patch.object(ssh, 'run_remote_command', side_effect=self._fake(outputs)), \
                mock.patch.object(ssh.time, 'sleep'), mock.patch.object(ssh, '_console'):
            return ssh.restart_pg_processes('h', 'pg', list(names), timeout=0, **kw)

    def test_stop_wait_exit_then_start(self):
        done = self._restart([PFM_OK, PFM_CDS_EXIT, PFM_CDS_NEW])
        self.assertEqual(done, ['CDS201'])
        order = [c.split(';')[1].strip() for c in self.cmds if 'MP -p' in c]
        self.assertEqual(order, ['stopMP -p CDS201 2>&1', 'startMP -p CDS201 2>&1'])

    def test_not_active_skips_stop(self):
        self._restart([PFM_CDS_EXIT, PFM_CDS_NEW])
        self.assertFalse(any('stopMP' in c for c in self.cmds))

    def test_same_pid_after_start_warns_and_moves_on(self):
        # 확인 시간 안에 새 PID 가 안 보이면 실패시키지 않고 넘어간다 — 최종 Active 확인이 판정한다
        done = self._restart([PFM_OK, PFM_CDS_EXIT, PFM_OK])
        self.assertEqual(done, [])

    def test_stop_never_exits_still_starts(self):
        self._restart([PFM_OK, PFM_OK, PFM_OK])
        order = [c.split(';')[1].strip() for c in self.cmds if 'MP -p' in c]
        self.assertEqual(order, ['stopMP -p CDS201 2>&1', 'startMP -p CDS201 2>&1'])

    def test_unknown_name_fails(self):
        with self.assertRaises(ssh.SshEnsureError):
            self._restart([PFM_OK], names=['NO_SUCH'])

    def test_once_per_suite(self):
        self._restart([PFM_OK, PFM_CDS_EXIT, PFM_CDS_NEW], suite='Nag')
        self.cmds.clear()
        self.assertEqual(self._restart([], suite='Nag'), [])
        self.assertEqual(self.cmds, [])

    def test_no_user_skips(self):
        with mock.patch.object(ssh, 'run_remote_command') as run:
            self.assertEqual(ssh.restart_pg_processes('h', '', ['CDS201']), [])
        run.assert_not_called()


UPM_CFG = '''[COMMON]
SYSTEM_TYPE=SS
[BSUBS]
PEER_CNT=5
SYSTEM_ID_01=upmc-0
IP_01=10.0.0.1
PORT_01=22
USER_ID_01=a
PASSWORD_01=dummy1
REMOTE_PATH_01=/A
LOCAL_PATH_01=/PG/FTP/UPM
USE_SFTP_01=Y
#SYSTEM_ID_04=old
SYSTEM_ID_04=UPM-R1
IP_04=192.168.15.142
PORT_04=2222
USER_ID_04=t
PASSWORD_04=dummy4
REMOTE_PATH_04=/UPM-R1
LOCAL_PATH_04=/PG/FTP/UPM
USE_SFTP_04=N
SYSTEM_ID_05=UPM-R2
IP_05=192.168.15.142
PORT_05=2222
USER_ID_05=n
PASSWORD_05=dummy5
REMOTE_PATH_05=/UPM-R2
LOCAL_PATH_05=/PG/FTP/UPM
USE_SFTP_05=Y
SYSTEM_ID_06=UPM-R3
IP_06=1.1.1.1
PORT_06=21
USE_SFTP_06=N
[SC]
SYSTEM_ID_09=UPM-R2
'''


class UpmFtpTargetTest(unittest.TestCase):
    def test_picks_entry_by_system_id(self):
        info = ssh.find_upm_ftp_target(UPM_CFG, 'UPM-R2')
        t = info['target']
        self.assertEqual((t['tag'], t['port'], t['remote_path'], t['use_sftp'], t['slot']),
                         ('05', '2222', '/UPM-R2', True, '02'))
        self.assertEqual(info['system_type'], 'SS')
        self.assertEqual([e['tag'] for e in info['entries']], ['01', '04', '05', '06'])

    def test_use_sftp_n_is_ftp_and_first_slot_is_01(self):
        info = ssh.find_upm_ftp_target(UPM_CFG, 'UPM-R1')
        self.assertFalse(info['target']['use_sftp'])
        self.assertEqual(info['entries'][0]['slot'], '01')

    def test_entry_beyond_peer_cnt_is_inactive(self):
        info = ssh.find_upm_ftp_target(UPM_CFG, 'UPM-R3')
        self.assertFalse(info['target']['active'])

    def test_table_never_shows_password(self):
        info = ssh.find_upm_ftp_target(UPM_CFG, 'UPM-R2')
        text = ssh.format_upm_ftp_targets(info, 'UPM-R2', 'pg@h:/p')
        self.assertNotIn('dummy', text)
        self.assertIn('▶ 05', text)
        self.assertNotIn('dummy', repr(info))

    def _read(self, sys_id):
        result = mock.Mock(stdout=UPM_CFG.encode())
        with mock.patch.object(ssh, '_run_ssh', return_value=result), \
                mock.patch.object(ssh, '_console'):
            return ssh.read_upm_ftp_target('h', 'pg', '/PG/CFG/PG_V2.cfg', sys_id)

    def test_read_returns_int_port(self):
        t = self._read('UPM-R2')
        self.assertEqual(t['port'], 2222)
        self.assertEqual(t['system_type'], 'SS')

    def test_read_fails_for_missing_or_inactive(self):
        with self.assertRaises(ssh.SshEnsureError):
            self._read('NOPE')
        with self.assertRaises(ssh.SshEnsureError):
            self._read('UPM-R3')


if __name__ == '__main__':
    unittest.main()
