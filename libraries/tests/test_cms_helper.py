"""CmsHelper offline checks — wire format, PG parser compatibility, file naming. No PG/SFTP."""
import json
import os
from pathlib import Path
import socket
import sys
import tempfile
import threading
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import CmsHelper as C


def pg_get_value(text, key, flag):
    """Port of PG CParseJson::GetValue (0=string, 1=COLUMN_DATA, 2=first array item)."""
    i = text.find(key)
    if i < 0:
        return ''
    while i < len(text) and text[i] != ':':
        i += 1
    if flag == 0 and text[i + 1:i + 2] != '"':
        return ''
    if flag == 1 and text[i + 1:i + 4] != '["/':
        return ''
    if flag == 2 and text[i + 1:i + 3] != '["':
        return ''
    start = text.index('"', i) + 1
    return text[start:text.index('"', start)]


class FakeServer(object):
    def __init__(self, directory):
        self.directory = directory


class CmsHelperTests(unittest.TestCase):
    def test_header_is_cmd_plus_ten_digit_euckr_length(self):
        data = C.cms_pack('REG', {'sourceSessionKey': ['한글', 'K']})
        self.assertEqual(data[:3], b'REG')
        self.assertEqual(int(data[3:13]), len(data) - 13)
        self.assertEqual(data[13:14], b'\n')
        msg = C.cms_unpack(data)
        self.assertEqual(msg['body']['sourceSessionKey'], ['한글', 'K'])

    def test_unknown_command_and_truncated_body_are_rejected(self):
        with self.assertRaises(AssertionError):
            C.cms_pack('XXX', {})
        with self.assertRaises(AssertionError):
            C.cms_unpack(C.cms_pack('ANS', {'data': 'NTI_OK'})[:-2])

    def test_nti_is_readable_by_pg_parser(self):
        body = C.cms_nti('TRAP_X', '/CMS/ROBOT/TRAP_X_20261123120000_128.dat', 'CMS261123120000001',
                         'PGN', 'PGN99', date_time='2026-11-23 12:00:00')
        text = C.cms_unpack(C.cms_pack('NTI', body))['text']
        self.assertEqual(pg_get_value(text, 'messageType', 0), 'Report')
        self.assertEqual(pg_get_value(text, 'dateTime', 0), '2026-11-23 12:00:00')
        self.assertEqual(pg_get_value(text, 'serviceCode', 0), 'TRAP_X')
        self.assertEqual(pg_get_value(text, 'messageId', 0), 'CMS261123120000001')
        self.assertEqual(pg_get_value(text, 'sourceSessionKey', 2), 'CMS')
        self.assertEqual(pg_get_value(text, 'COLUMN_HEAD', 2), 'DATA')
        self.assertEqual(pg_get_value(text, 'COLUMN_DATA', 1), '/CMS/ROBOT/TRAP_X_20261123120000_128.dat')

    def test_omitted_field_is_missing_for_pg(self):
        body = C.cms_nti('TRAP_X', '/d/f.dat', 'CMS261123120000001', 'PGN', 'PGN99', omit='serviceCode')
        text = C.cms_unpack(C.cms_pack('NTI', body))['text']
        self.assertEqual(pg_get_value(text, 'serviceCode', 0), '')

    def test_message_id_is_18_chars(self):
        mid = C.cms_message_id('CMS')
        self.assertEqual(len(mid), 18)
        self.assertTrue(mid.startswith('CMS') and mid[3:].isdigit())

    def test_file_names_follow_pg_rename_and_fin_rules(self):
        name = C.cms_data_file_name('TRAP_ROBOT_ZONE_TEST', '20261123120000', 128)
        self.assertEqual(name, 'TRAP_ROBOT_ZONE_TEST_20261123120000_128.dat')
        self.assertEqual(C.cms_renamed_file_name(name), 'TRAP_ROBOT_ZONE_TEST_20261123120000.dat')
        plain = C.cms_data_file_name('TRAP_ROBOT_ZONE_TEST', '20261123120000')
        self.assertEqual(C.cms_renamed_file_name(plain), plain)
        self.assertEqual(C.cms_fin_prefix('TRAP_X', '2026-11-23 12:00:00', 'PGN', 'PGN99'),
                         'TRAP_X_20261123120000_PGNPGN99_')

    def test_cases_get_unique_names_and_paths(self):
        with tempfile.TemporaryDirectory() as root:
            server = FakeServer(root)
            first = C.cms_new_case(server, '/CMS/ROBOT', 'TRAP_X', 'PGN', 'PGN99', size=50)
            second = C.cms_new_case(server, '/CMS/ROBOT', 'TRAP_X', 'PGN', 'PGN99', size=50,
                                    declared_size=51)
            self.assertNotEqual(first['file_name'], second['file_name'])
            self.assertNotEqual(first['fin_prefix'], second['fin_prefix'])
            self.assertTrue(second['file_name'].endswith('_51.dat'))
            local = Path(root, 'CMS', 'ROBOT', first['file_name'])
            self.assertEqual(local.stat().st_size, 50)
            self.assertEqual(first['path'], '/CMS/ROBOT/' + first['file_name'])
            self.assertEqual(first['sc_data'], first['renamed'])
            self.assertEqual(first['sc_fin'], first['renamed'][:-len('.dat')] + '.FIN')

    def test_sample_file_is_copied_and_its_real_size_is_used(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as data:
            sample = Path(data, 'TRAP_5G_EQP_INFO.dat')
            sample.write_bytes(b'a|b|c\r\n1|2|3\n' * 10)
            self.assertEqual(C.cms_sample_file(data, 'TRAP_5G_EQP_INFO'), str(sample))
            self.assertEqual(C.cms_sample_file(data, 'TRAP_LTE_EQP_INFO'), '')
            self.assertEqual(C.cms_sample_file('', 'TRAP_5G_EQP_INFO'), '')
            server = FakeServer(root)
            case = C.cms_new_case(server, '/CMS', 'TRAP_5G_EQP_INFO', 'PGN', 'PGN99',
                                  size=128, source=str(sample))
            real = sample.stat().st_size
            self.assertEqual(case['size'], real)
            self.assertEqual(case['source'], str(sample))
            self.assertTrue(case['file_name'].endswith('_%d.dat' % real))
            self.assertEqual(Path(root, 'CMS', case['file_name']).read_bytes(), sample.read_bytes())
            bad = C.cms_new_case(server, '/CMS', 'TRAP_5G_EQP_INFO', 'PGN', 'PGN99',
                                 source=str(sample), declared_offset='1')
            self.assertTrue(bad['file_name'].endswith('_%d.dat' % (real + 1)))
            self.assertEqual(bad['size'], real)
            gen = C.cms_new_case(server, '/CMS', 'TRAP_X', 'PGN', 'PGN99', size=40,
                                 source='', declared_offset='')
            self.assertEqual((gen['size'], gen['source']), (40, ''))
            self.assertTrue(gen['file_name'].endswith('_40.dat'))

    def test_lm_names_follow_zone_oda_ftp(self):
        # CZoneOdaFTP::RunSFTP/RunFTP — 이름 바뀐 파일에서 끝 4글자를 떼고 .DAT / .FIN
        with tempfile.TemporaryDirectory() as root:
            case = C.cms_new_case(FakeServer(root), '/CMS', 'TRAP_LTE_EQP_INFO', 'PGN', 'PGN99', size=10)
        stem = case['renamed'][:-4]
        self.assertTrue(case['renamed'].endswith('.dat'))
        self.assertEqual((case['lm_data'], case['lm_fin']), (stem + '.DAT', stem + '.FIN'))
        self.assertEqual(case['lm_fin'], case['sc_fin'])

    def test_sc_should_stay_quiet_fails_only_on_this_cases_files(self):
        case = {'sc_data': 'TRAP_X_20261126120000.dat', 'sc_fin': 'TRAP_X_20261126120000.FIN'}

        class Srv:
            def __init__(self, names):
                self.names = names

            def files(self):
                return [{'filename': n} for n in self.names]

        C.cms_sc_should_stay_quiet(Srv(['OTHER_20261126120000.dat']), case, window=0, poll=0)
        with self.assertRaises(AssertionError) as ctx:
            C.cms_sc_should_stay_quiet(Srv(['TRAP_X_20261126120000.FIN']), case, window=0, poll=0)
        self.assertIn('SC_FTP_YN=N', str(ctx.exception))

    def test_zone_row_assertion_reports_every_mismatch(self):
        row = {'STATUS': 'F', 'REASON': 'Err ZoneCode', 'FILENAME': 'a.dat', 'FILESIZE': 0,
               'ZONE_CODE': 'NO', 'SERVICE_CODE': 'X'}
        C.cms_zone_row_should_match([row], 'F', 'Err ZoneCode', zone_code='NO', file_size=0)
        C.cms_zone_row_should_match([dict(row, STATUS='E', REASON='OK')], ['C', 'E'], 'OK')
        with self.assertRaisesRegex(AssertionError, 'STATUS.*REASON'):
            C.cms_zone_row_should_match([row], 'C', 'OK')
        with self.assertRaisesRegex(AssertionError, '행이 없습니다'):
            C.cms_zone_row_should_match([], 'C', 'OK')

    def test_recv_reads_one_message_over_a_socket(self):
        a, b = socket.socketpair()
        try:
            payload = C.cms_pack('HBC', {'sourceSessionKey': ['PGN', 'PGN99'], 'result': 'HBC_OK',
                                         'dateTime': '2026-11-23 12:00:00'})
            threading.Thread(target=lambda: [b.sendall(payload[:5]), b.sendall(payload[5:])]).start()
            msg = C.cms_expect(a, 'HBC', 2)
            C.cms_session_key_should_be(msg, 'PGN', 'PGN99')
            C.cms_date_time_should_be_valid(C.cms_field(msg, 'dateTime'))
            b.close()
            self.assertGreaterEqual(C.cms_wait_closed(a, 2), 0)
        finally:
            a.close()

    def test_sftp_start_refuses_privileged_port_and_missing_secret(self):
        with self.assertRaisesRegex(AssertionError, 'sshd'):
            C.cms_sftp_start(22, user='u', password='p')
        with self.assertRaisesRegex(AssertionError, 'CMS_SFTP_USER'):
            C.cms_sftp_start(2223, user='', password='p')


    def test_should_be_connected_peeks_without_consuming(self):
        a, b = socket.socketpair()
        try:
            a.settimeout(3)
            C.cms_should_be_connected(a)
            b.sendall(b'HBC')
            time_limit = 50
            while time_limit and not _readable(a):
                time_limit -= 1
            C.cms_should_be_connected(a)
            self.assertEqual(a.recv(3), b'HBC')
            self.assertEqual(a.gettimeout(), 3)
            b.close()
            with self.assertRaisesRegex(AssertionError, '이미'):
                C.cms_should_be_connected(a)
        finally:
            a.close()
        with self.assertRaises(AssertionError):
            C.cms_should_be_connected(None)


def _readable(sock):
    import select
    return bool(select.select([sock], [], [], 0.05)[0])


def _free_port():
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
    port = s.getsockname()[1]
    s.close()
    return port


try:
    import paramiko  # noqa: F401
    HAVE_PARAMIKO = True
except ImportError:
    HAVE_PARAMIKO = False


@unittest.skipUnless(HAVE_PARAMIKO, 'paramiko 필요(142 venv)')
class CmsFinSshTests(unittest.TestCase):
    """FIN 확인 SFTP 클라이언트 — 로컬 paramiko SFTP 서버를 실제 sshd 대신 쓴다."""
    DIR = '/PG/FTP/CMS'

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.port = _free_port()
        self.server = C._load_sftp().SftpServer(self.port, '127.0.0.1', 'pg', 'fin-secret',
                                                directory=self.tmp.name, remote_path=self.DIR).start()
        self.local = Path(self.tmp.name, 'PG', 'FTP', 'CMS')
        env = mock.patch.dict(os.environ, {'PG_PWD_CMS_FIN_SSH': 'fin-secret'})
        env.start()
        self.addCleanup(env.stop)

    def tearDown(self):
        C.cms_sftp_stop(self.server)
        self.tmp.cleanup()

    def args(self, remote_dir=DIR):
        return ('127.0.0.1', self.port, 'pg', remote_dir)

    def test_check_accepts_writable_dir_and_leaves_no_probe(self):
        self.assertIn('쓰기 가능', C.cms_fin_ssh_check(*self.args()))
        self.assertEqual(list(self.local.iterdir()), [])
        with self.assertRaisesRegex(AssertionError, 'CmsMain'):
            C.cms_fin_ssh_check(*self.args('/CMS/ROBOT'))

    def test_wrong_or_missing_password_fails_clearly(self):
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_FIN_SSH': 'wrong'}):
            with self.assertRaisesRegex(AssertionError, '로그인 실패'):
                C.cms_fin_ssh_check(*self.args())
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_FIN_SSH': '', 'PG_PWD_CMS_SFTP': ''}):
            with self.assertRaisesRegex(AssertionError, 'PG_PWD_CMS_FIN_SSH'):
                C.cms_fin_ssh_check(*self.args())

    def test_fin_password_falls_back_to_download_password(self):
        # PG 는 FIN 을 CMSWEB 다운로드 계정으로 올린다 — FIN 전용 값이 없으면 다운로드 비밀번호를 쓴다
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_FIN_SSH': '', 'PG_PWD_CMS_SFTP': 'fin-secret'}):
            self.assertIn('쓰기 가능', C.cms_fin_ssh_check(*self.args()))
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_FIN_SSH': 'wrong', 'PG_PWD_CMS_SFTP': 'fin-secret'}):
            with self.assertRaisesRegex(AssertionError, '로그인 실패'):   # 따로 주면 그 값이 우선
                C.cms_fin_ssh_check(*self.args())

    def test_wait_quiet_and_cleanup_by_prefix(self):
        prefix = 'TRAP_X_20261124120000_PGNPGN99_'
        (self.local / 'OTHER_20261124120000_PGNPGN99_20261124120001.FIN').write_bytes(b'')
        with self.assertRaisesRegex(AssertionError, 'OTHER_'):
            C.cms_fin_ssh_wait(*self.args(), name_prefix=prefix, timeout=1, poll=0.2)
        C.cms_fin_ssh_should_stay_quiet(*self.args(), name_prefix=prefix, window=0.5, poll=0.2)
        fin = prefix + '20261124120005.FIN'
        (self.local / fin).write_bytes(b'')
        got = C.cms_fin_ssh_wait(*self.args(), name_prefix=prefix, timeout=3, poll=0.2)
        self.assertEqual((got['filename'], got['size']), (fin, 0))
        self.assertEqual(got['path'], self.DIR + '/' + fin)
        with self.assertRaisesRegex(AssertionError, '없어야'):
            C.cms_fin_ssh_should_stay_quiet(*self.args(), name_prefix=prefix, window=1, poll=0.2)
        result = C.cms_fin_ssh_cleanup(*self.args(), prefixes=[prefix])
        self.assertEqual(result, {'removed': [fin], 'failed': []})
        self.assertEqual([p.name for p in self.local.iterdir()],
                         ['OTHER_20261124120000_PGNPGN99_20261124120001.FIN'])
        self.assertEqual(C.cms_fin_ssh_cleanup(*self.args(), prefixes=[]), {'removed': [], 'failed': []})
        bad = C.cms_fin_ssh_cleanup(*self.args('/nope'), prefixes=[prefix])
        self.assertEqual(bad['removed'], [])
        self.assertTrue(bad['failed'])


@unittest.skipUnless(HAVE_PARAMIKO, 'paramiko 필요(142 venv)')
class CmsScSftpTests(unittest.TestCase):
    """SC 수신 SFTP — 가상 SC_PATH 를 실제 디렉터리로 마운트해 받는다(PG RunSFtpSC 흉내)."""
    SC_PATH = '/PG/FTP/CMS'

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.upload = os.path.join(self.tmp.name, 'cmsweb', 'upload')  # 없는 디렉터리 — 서버가 만든다
        self.port = _free_port()
        env = mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP_UPLOAD': 'sc-secret'})
        env.start()
        self.addCleanup(env.stop)
        self.server = C.cms_sc_sftp_start(self.port, '127.0.0.1', 'pg', self.SC_PATH, self.upload)

    def tearDown(self):
        C.cms_sftp_stop(self.server)
        self.tmp.cleanup()

    def _put(self, remote, data):
        import paramiko
        t = paramiko.Transport(('127.0.0.1', self.port))
        t.connect(username='pg', password='sc-secret')
        sftp = paramiko.SFTPClient.from_transport(t)
        try:
            with sftp.open(remote, 'w') as f:
                f.write(data)
        finally:
            t.close()

    def test_refuses_bad_settings(self):
        with self.assertRaisesRegex(AssertionError, 'sshd'):
            C.cms_sc_sftp_start(22, user='pg', sc_path='/x', upload_dir=self.upload)
        with self.assertRaisesRegex(AssertionError, '절대 경로'):
            C.cms_sc_sftp_start(2299, user='pg', sc_path='x', upload_dir=self.upload)
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP_UPLOAD': ''}):
            with self.assertRaisesRegex(AssertionError, 'PG_PWD_CMS_SFTP_UPLOAD'):
                C.cms_sc_sftp_start(2299, user='pg', sc_path='/x', upload_dir=self.upload)

    def test_mount_maps_sc_path_to_upload_dir_and_wait_checks_both_files(self):
        self.assertTrue(os.path.isdir(self.upload))
        case = {'sc_data': 'TRAP_ROBOT_ZONE_SC_20261124120000.dat',
                'sc_fin': 'TRAP_ROBOT_ZONE_SC_20261124120000.FIN', 'size': 40}
        with self.assertRaisesRegex(AssertionError, 'SC 업로드가 다 오지'):
            C.cms_sc_wait_uploads(self.server, case, self.upload, timeout=0.5, poll=0.1)
        self._put(self.SC_PATH + '/' + case['sc_data'], b'x' * 40)
        self._put(self.SC_PATH + '/' + case['sc_fin'], b'')
        self._put('/elsewhere.txt', b'y')     # 마운트 밖은 가상 루트로 간다
        got = C.cms_sc_wait_uploads(self.server, case, self.upload, timeout=3, poll=0.1)
        self.assertEqual(got['data']['size'], 40)
        self.assertEqual(sorted(os.listdir(self.upload)), sorted([case['sc_data'], case['sc_fin']]))
        self.assertTrue(os.path.isfile(os.path.join(self.server.directory, 'elsewhere.txt')))
        with self.assertRaisesRegex(AssertionError, '크기'):
            C.cms_sc_wait_uploads(self.server, dict(case, size=41), self.upload, timeout=1, poll=0.1)
        keep = os.path.join(self.upload, 'OTHER.dat')
        Path(keep).write_bytes(b'')
        result = C.cms_sc_cleanup(self.upload, [case['sc_data'], case['sc_fin'], 'missing.dat', '../x'])
        self.assertEqual(sorted(result['removed']), sorted([case['sc_data'], case['sc_fin']]))
        self.assertEqual(len(result['failed']), 1)
        self.assertEqual(os.listdir(self.upload), ['OTHER.dat'])


@unittest.skipUnless(HAVE_PARAMIKO, 'paramiko 필요(142 venv)')
class CmsLmSftpTests(unittest.TestCase):
    """LM(ODALM) 수신 SFTP — SC 수신과 같은 서버, 다른 비밀번호(PG_PWD_CMS_LM)와 파일명(.DAT/.FIN)."""
    LM_PATH = '/LM/ZONE'

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.upload = os.path.join(self.tmp.name, 'lm')
        self.port = _free_port()
        env = mock.patch.dict(os.environ, {'PG_PWD_CMS_LM': 'lm-secret', 'PG_PWD_CMS_SFTP_UPLOAD': ''})
        env.start()
        self.addCleanup(env.stop)
        self.server = C.cms_sc_sftp_start(self.port, '127.0.0.1', 'upm_ems', self.LM_PATH, self.upload,
                                          label='LM', port_key='[ZONE] SFTP_PORT')

    def tearDown(self):
        C.cms_sftp_stop(self.server)
        self.tmp.cleanup()

    def test_lm_upload_is_judged_by_dat_and_fin(self):
        import paramiko
        case = {'lm_data': 'TRAP_LTE_EQP_INFO_20261201100000.DAT',
                'lm_fin': 'TRAP_LTE_EQP_INFO_20261201100000.FIN', 'size': 12}
        with self.assertRaisesRegex(AssertionError, 'LM 업로드가 다 오지'):
            C.cms_sc_wait_uploads(self.server, case, self.upload, timeout=0.3, poll=0.1, label='LM')
        t = paramiko.Transport(('127.0.0.1', self.port))
        t.connect(username='upm_ems', password='lm-secret')
        sftp = paramiko.SFTPClient.from_transport(t)
        try:
            for name, data in ((case['lm_data'], b'z' * 12), (case['lm_fin'], b'')):
                with sftp.open(self.LM_PATH + '/' + name, 'w') as f:
                    f.write(data)
        finally:
            t.close()
        got = C.cms_sc_wait_uploads(self.server, case, self.upload, timeout=3, poll=0.1, label='LM')
        self.assertEqual((got['data']['size'], got['fin']['size']), (12, 0))

    def test_lm_needs_its_own_password(self):
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_LM': '', 'PG_PWD_CMS_SFTP_UPLOAD': 'sc'}):
            with self.assertRaisesRegex(AssertionError, 'PG_PWD_CMS_LM'):
                C.cms_sc_sftp_start(_free_port(), '127.0.0.1', 'upm_ems', self.LM_PATH, self.upload, label='LM')
        with self.assertRaisesRegex(AssertionError, r'\[ZONE\] SFTP_PORT'):
            C.cms_sc_sftp_start(22, '127.0.0.1', 'upm_ems', self.LM_PATH, self.upload,
                                label='LM', port_key='[ZONE] SFTP_PORT')


class SftpServerMountDefaultTests(unittest.TestCase):
    def test_no_mounts_by_default(self):
        server = C._load_sftp().SftpServer(2299, directory=tempfile.gettempdir())
        self.assertEqual(server.mounts, [])


class CmsScZoneListTests(unittest.TestCase):
    """T_ZONE_LIST 표시 — PG deleteVersion 과 같은 조회 키, 판정 없이 값만 요약."""

    def test_lookup_code_strips_version_suffix_like_pg(self):
        self.assertEqual(C.cms_zone_lookup_code('TRAP_5G_EQP_INFO_V1'), 'TRAP_5G_EQP_INFO')
        self.assertEqual(C.cms_zone_lookup_code('TRAP_5G_EQP_INFO'), 'TRAP_5G_EQP_INFO')
        self.assertEqual(C.cms_zone_lookup_code('TRAP_LTE_EQP_INFO'), 'TRAP_LTE_EQP_INFO')
        self.assertEqual(C.cms_zone_lookup_code('TRAP_LTE_EQP_INFO_CO'), 'TRAP_LTE_EQP_INFO_CO')
        self.assertEqual(C.cms_zone_lookup_code('NOUNDERSCORE'), 'NOUNDERSCORE')

    def test_summary_found_row(self):
        got = C.cms_zone_summary('TRAP_LTE_EQP_INFO',
                                 [{'SC_FTP_YN': 'Y', 'NOTI_YN': 'Y', 'LM_FTP_YN': 'N', 'ZONE_CODE': 'ZN000123'}])
        self.assertTrue(got['found'])
        self.assertEqual((got['sc_ftp_yn'], got['lm_ftp_yn']), ('Y', 'N'))
        self.assertEqual(got['dcg_ftp_yn'], 'N')    # DCG_FTP_YN 컬럼이 없으면 PG 의 NVL 과 같이 N
        self.assertIn('SC_FTP_YN=Y NOTI_YN=Y LM_FTP_YN=N DCG_FTP_YN=N ZONE_CODE=ZN000123', got['text'])

    def test_summary_reads_dcg_ftp_yn(self):
        got = C.cms_zone_summary('TRAP_ROBOT_ZONE_SC_DCG_Y',
                                 [{'SC_FTP_YN': 'Y', 'NOTI_YN': 'Y', 'LM_FTP_YN': 'N', 'DCG_FTP_YN': 'Y',
                                   'ZONE_CODE': 'ZN999981'}])
        self.assertEqual(got['dcg_ftp_yn'], 'Y')
        self.assertIn('DCG_FTP_YN=Y ZONE_CODE=ZN999981', got['text'])

    def test_summary_missing_row_shows_lookup_key(self):
        got = C.cms_zone_summary('TRAP_5G_EQP_INFO_V1', [])
        self.assertFalse(got['found'])
        self.assertEqual(got['sc_ftp_yn'], '')
        self.assertIn('TRAP_5G_EQP_INFO_V1(조회 키 TRAP_5G_EQP_INFO)', got['text'])
        self.assertIn('행 없음', got['text'])

    def test_summary_joins_multiple_rows_and_none(self):
        got = C.cms_zone_summary('X', [{'SC_FTP_YN': 'Y'}, {'SC_FTP_YN': None}])
        self.assertEqual(got['sc_ftp_yn'], 'Y,')


class CmsDcgFinTests(unittest.TestCase):
    """DCG_FTP_YN=Y 의 로컬 FIN — PG 호스트 find 출력 판독."""

    NAME = 'TRAP_ROBOT_ZONE_DCG_20261210100000.FIN'

    def test_found_with_size(self):
        out = '/PG/FTP/CMS/20261210/%s 0\n' % self.NAME
        got = C.cms_dcg_fin_verdict(out, self.NAME)
        self.assertTrue(got['found'])
        self.assertEqual(got['files'], [{'path': '/PG/FTP/CMS/20261210/' + self.NAME, 'size': 0}])

    def test_empty_or_other_names_are_not_found(self):
        self.assertFalse(C.cms_dcg_fin_verdict('', self.NAME)['found'])
        other = '/PG/FTP/CMS/20261210/TRAP_ROBOT_ZONE_DCG_20261210100000.dat 128\n'
        got = C.cms_dcg_fin_verdict(other, self.NAME)
        self.assertFalse(got['found'])
        self.assertIn('없음', got['text'])


class CmsZoneCellTests(unittest.TestCase):
    """PG.ZONE 의 일반 존 코드 RU 파싱(CZone::zoneDataParsing)과 같은 기대 셀, T_ZONE_CELL·T_ZONE_PCF_NOTI 판정."""

    def _file(self, data):
        tmp = tempfile.NamedTemporaryFile(delete=False, suffix='.dat')
        tmp.write(data)
        tmp.close()
        self.addCleanup(os.remove, tmp.name)
        return tmp.name

    def test_expected_cells_follow_pg_rules(self):
        path = self._file(b'a|RU|CU1|0|0|999001||BTS_A|7|0|LTE\n'
                          b'a|RU||0|0|2000000||BTS_B|1|0|LTE\n'       # ENB > 1048575 → ENB 만, CUID 비면 '0'
                          b'a|RU|CU3|1|2|3||||0|WCDMA\n'                # LTE 아님 → W, 3:4:5
                          b'a|RU|CU4|0|0|12x||X|1|0|LTE\n'              # 숫자 아님 → 건너뜀
                          b'a|RU|CUID_TOO_LONG1|0|0|1||X|1|0|LTE\n'     # CUID 13글자 초과(SIZE_CUID_BUFF 13+1) → 건너뜀
                          b'a|RU|CUID_13_CHARS|0|0|9||X|1|0|LTE\n'      # 13글자는 들어간다
                          b'a|RU|CU6|0|0|5||X|1|0|LTE')                 # 마지막 줄 줄바꿈 없음 → 'LT' 라 W 로 본다
        got = C.cms_zone_cells_expected(path)
        self.assertEqual(got[0], {'LOCATION_ID': '999001:7', 'CUID': 'CU1', 'BTS_NAME': 'BTS_A', 'RAT_TYPE': 'L'})
        self.assertEqual(got[1], {'LOCATION_ID': '2000000', 'CUID': '0', 'BTS_NAME': 'BTS_B', 'RAT_TYPE': 'L'})
        self.assertEqual(got[2], {'LOCATION_ID': '1:2:3', 'CUID': 'CU3', 'BTS_NAME': 'NULL', 'RAT_TYPE': 'W'})
        self.assertEqual(got[3], {'LOCATION_ID': '9:1', 'CUID': 'CUID_13_CHARS', 'BTS_NAME': 'X', 'RAT_TYPE': 'L'})
        self.assertEqual(got[4]['RAT_TYPE'], 'W')
        self.assertEqual(len(got), 5)
        with self.assertRaisesRegex(AssertionError, 'RU'):
            C.cms_zone_cells_expected(path, 'DU')

    def test_duplicate_location_keeps_first_line(self):
        # 같은 파일 안의 중복 LOCATION_ID — 두 번째 INSERT 는 중복 키, UpdateZoneCellInfo 는 DATE 2분 조건에 걸려
        # 아무것도 바꾸지 않는다. 그래서 행은 1건이고 CUID·BTS_NAME 은 첫 줄 값이다.
        path = self._file(b'a|RU|CU1|0|0|999001||BTS_A|7|0|LTE\n'
                          b'a|RU|CU2|0|0|999001||BTS_B|7|0|LTE\n'
                          b'a|RU|CU3|0|0|999001||BTS_C|8|0|LTE\n')
        got = C.cms_zone_cells_expected(path)
        self.assertEqual([(c['LOCATION_ID'], c['CUID'], c['BTS_NAME']) for c in got],
                         [('999001:7', 'CU1', 'BTS_A'), ('999001:8', 'CU3', 'BTS_C')])

    def test_subway_ru_uses_its_own_field_positions(self):
        # ZN100001 RU 전용 분기 — CUID tmp[3], ENB tmp[4], BTS tmp[6], CELL tmp[7](정수로 읽어 앞 0 이 빠짐), RAT 항상 'L'
        path = self._file(b'0|17|300379723|100589146|3818|EEA|NODEUL|02|02|1|1|x|y|0\n'
                          b'0|17|1|CU2|2000000|EEA|BIG|1|01|1|1|x|y|0\n'          # ENB > 1048575 → ENB 만
                          b'0|17|1||3818|EEA||7|07|1|1|x|y|0\n'                  # CUID 비면 '0', 이름 비면 'NULL'
                          b'0|17|1|CU4|38x8|EEA|BAD|1|01|1|1|x|y|0\n'            # ENB 숫자 아님 → 건너뜀
                          b'0|17|1|CUID_TOO_LONG1|1|EEA|X|1|01|1|1|x|y|0\n'      # CUID 13글자 초과 → 건너뜀
                          b'0|17|1|CU6|3818|EEA|DUP|2|02|1|1|x|y|0\n')           # 같은 LOCATION_ID → 첫 줄만
        got = C.cms_zone_cells_expected(path, 'RU', C.ZONECODE_SUBWAY)
        self.assertEqual(got, [
            {'LOCATION_ID': '3818:2', 'CUID': '100589146', 'BTS_NAME': 'NODEUL', 'RAT_TYPE': 'L'},
            {'LOCATION_ID': '2000000', 'CUID': 'CU2', 'BTS_NAME': 'BIG', 'RAT_TYPE': 'L'},
            {'LOCATION_ID': '3818:7', 'CUID': '0', 'BTS_NAME': 'NULL', 'RAT_TYPE': 'L'},
        ])
        # 일반 존 규칙으로 읽으면 다른 셀이 된다 — 존 코드를 넘겨야 한다
        self.assertNotEqual(C.cms_zone_cells_expected(path), got)

    def test_repo_samples_for_real_zone_codes(self):
        # 공동이용망 연동샘플(2021-08-28)에서 LOCATION_ID 가 겹치지 않는 앞 20줄 — 기대 셀 20건
        data = Path(__file__).resolve().parents[2] / 'tests' / 'cms' / 'data'
        subway = C.cms_zone_cells_expected(str(data / 'TRAP_CM_ZONE_SUBWAYZONE_RU.dat'), 'RU', C.ZONECODE_SUBWAY)
        self.assertEqual(len(subway), 20)
        self.assertEqual(subway[0]['LOCATION_ID'], '3818:2')
        self.assertEqual(subway[0]['CUID'], '100589146')
        campus = C.cms_zone_cells_expected(str(data / 'TRAP_CM_ZONE_CAMPUS.dat'), 'RU', 'ZN100003')
        self.assertEqual(len(campus), 20)
        self.assertEqual(len({c['LOCATION_ID'] for c in campus}), 20)
        self.assertEqual({c['RAT_TYPE'] for c in campus}, {'L'})

    def test_repo_sample_for_robot_zone_code(self):
        sample = Path(__file__).resolve().parents[2] / 'tests' / 'cms' / 'data' / 'TRAP_ROBOT_ZONE_TEST.dat'
        got = C.cms_zone_cells_expected(str(sample))
        self.assertEqual([c['LOCATION_ID'] for c in got], ['999001:1', '999001:2', '999002:1'])
        self.assertTrue(all(c['RAT_TYPE'] == 'L' for c in got))

    def test_cells_and_pcf_noti_rows_are_compared(self):
        want = [{'LOCATION_ID': '1:1', 'CUID': 'A', 'BTS_NAME': 'B', 'RAT_TYPE': 'L'}]
        row = {'LOCATION_ID': '1:1 ', 'CUID': 'A', 'BTS_NAME': 'B', 'RAT_TYPE': 'L', 'STATUS': 'I'}
        C.cms_zone_cells_should_match([row], want)
        C.cms_zone_cells_should_match([dict(row, STATUS='M')], want)      # 이미 있던 셀 — 유지
        with self.assertRaisesRegex(AssertionError, 'STATUS'):
            C.cms_zone_cells_should_match([dict(row, STATUS='D')], want)
        with self.assertRaisesRegex(AssertionError, '행 수'):
            C.cms_zone_cells_should_match([], want)
        noti = {'ZONE_CODE': 'ZN999990', 'RAT_TYPE': 'L', 'TABLE_INFO': 'T_ZONE_CELL'}
        C.cms_pcf_noti_row_should_match([noti], 'ZN999990')
        with self.assertRaisesRegex(AssertionError, 'RAT_TYPE'):
            C.cms_pcf_noti_row_should_match([noti], 'ZN999990', 'SA')
        with self.assertRaisesRegex(AssertionError, '없습니다'):
            C.cms_pcf_noti_row_should_match([], 'ZN999990')


class CmsZoneNotiLogTests(unittest.TestCase):
    """옛 TC-024(삭제) — PG.ZONE 로그로 PCF Noti 송신 호출을 판정한다(CZone::sendNoti, 2026-12-02 소스 검토).

    PG.ZONE 은 Send() 반환값을 보지 않고 STATUS 'E' 로 가므로 DB 로는 판정할 수 없다. 남는 근거는 로그뿐이다.
      INFO  CZoneGDB.cpp     "[PKG] Get New Zone Info MsgId [<MSG_ID>]"        — 이 행을 집었다
      DEBUG CZoneGDB.cpp     "Update New Zone Info MsgId [<MSG_ID>]"           — DEBUG 레벨이 켜져 있다
      DEBUG CZoneNotiNew.cpp "## Z <DATE> / ##Z <DATE>"                        — 새 Noti(V2000/V1000, RBUS)
      DEBUG CZoneNoti.cpp    "## Z <DATE>"                                     — 옛 Noti(V3850)
    """

    MSG = '001261202100000001'
    DATE = '20261202100005'

    def _log(self, *lines):
        return '\n'.join('[2026-12-02 10:00:30][ZONE201] ' + l for l in lines)

    def _picked(self):
        return 'CZoneGDB.cpp      :0464| [PKG01] Get New Zone Info MsgId [%s]' % self.MSG

    def _debug(self):
        return 'CZoneGDB.cpp      :0582| Update New Zone Info MsgId [%s]' % self.MSG

    def _new(self, date=None):
        d = date or self.DATE
        return 'CZoneNotiNew.cpp  :0008| ## Z %s / ##Z %s' % (d, d)

    def _old(self, date=None):
        return 'CZoneNoti.cpp     :0012| ## Z %s' % (date or self.DATE)

    def verdict(self, text):
        return C.cms_zone_noti_log_verdict(text, self.MSG, self.DATE)

    def test_both_sends_logged_is_sent(self):
        got = self.verdict(self._log(self._picked(), self._debug(), self._new(), self._old()))
        self.assertEqual(got['verdict'], 'SENT')
        self.assertTrue(got['new'] and got['old'])
        self.assertEqual(len(got['lines']), 2)

    def test_row_not_in_log(self):
        got = self.verdict(self._log('CZone.cpp         :0140| [PKG01] No New Zone Info'))
        self.assertEqual(got['verdict'], 'NOT_IN_LOG')
        self.assertEqual(self.verdict('')['verdict'], 'NOT_IN_LOG')

    def test_info_level_only_is_no_debug(self):
        got = self.verdict(self._log(self._picked()))
        self.assertEqual(got['verdict'], 'NO_DEBUG')

    def test_debug_on_without_send_is_not_sent(self):
        got = self.verdict(self._log(self._picked(), self._debug()))
        self.assertEqual(got['verdict'], 'NOT_SENT')
        self.assertFalse(got['new'] or got['old'])

    def test_only_one_sender_is_not_sent(self):
        got = self.verdict(self._log(self._picked(), self._debug(), self._new()))
        self.assertEqual(got['verdict'], 'NOT_SENT')
        self.assertTrue(got['new'])
        self.assertFalse(got['old'])
        got = self.verdict(self._log(self._picked(), self._debug(), self._old()))
        self.assertEqual(got['verdict'], 'NOT_SENT')
        self.assertFalse(got['new'])
        self.assertTrue(got['old'])

    def test_other_dates_do_not_count(self):
        other = '20261202093005'
        got = self.verdict(self._log(self._picked(), self._debug(), self._new(other), self._old(other)))
        self.assertEqual(got['verdict'], 'NOT_SENT')

    def test_should_be_sent_raises_with_reason(self):
        C.cms_zone_noti_log_should_be_sent(
            self._log(self._picked(), self._debug(), self._new(), self._old()), self.MSG, self.DATE)
        with self.assertRaisesRegex(AssertionError, '옛 Noti'):
            C.cms_zone_noti_log_should_be_sent(
                self._log(self._picked(), self._debug(), self._new()), self.MSG, self.DATE)
        with self.assertRaisesRegex(AssertionError, 'MSG_ID'):
            C.cms_zone_noti_log_should_be_sent('', self.MSG, self.DATE)


class CmsMyAddressTests(unittest.TestCase):
    """다운로드·업로드 서버는 PG 설정의 주소가 이 도구일 때만 띄운다."""

    def test_tool_host_loopback_and_own_ip_are_mine(self):
        self.assertTrue(C.cms_is_my_address('10.9.9.9', '10.9.9.9'))
        self.assertTrue(C.cms_is_my_address(' 127.0.0.1 ', '10.9.9.9'))
        with mock.patch.object(C, '_my_addresses', return_value={'127.0.0.1', '192.168.15.142'}):
            self.assertTrue(C.cms_is_my_address('192.168.15.142', ''))
            self.assertFalse(C.cms_is_my_address('192.168.15.143', '192.168.15.142x'))

    def test_empty_or_other_address_is_not_mine(self):
        self.assertFalse(C.cms_is_my_address('', '10.9.9.9'))
        self.assertFalse(C.cms_is_my_address(None, '10.9.9.9'))
        with mock.patch.object(C, '_my_addresses', return_value={'127.0.0.1'}):
            self.assertFalse(C.cms_is_my_address('203.0.113.7', '10.9.9.9'))


class CmsProtocolSelectionTests(unittest.TestCase):
    def test_tool_rule_is_stripped_case_insensitive_y(self):
        for flag, proto in [('Y', 'SFTP'), (' y ', 'SFTP'), ('N', 'FTP'), ('', 'FTP'),
                            (None, 'FTP'), ('YES', 'FTP'), ('X', 'FTP')]:
            self.assertEqual(C.cms_flag_protocol(flag), proto, flag)

    def test_pg_rules_follow_source(self):
        # CCMSEnv::ReadConfig — [0] == 'N' 만 FTP / CZone::sendNotiUpm — [0] == 'Y' 만 SFTP (대소문자 구분)
        for flag, proto in [('Y', 'SFTP'), ('N', 'FTP'), ('NO', 'FTP'), ('', 'SFTP'), ('n', 'SFTP')]:
            self.assertEqual(C.cms_pg_flag_protocol(flag, 'not_n'), proto, flag)
        for flag, proto in [('Y', 'SFTP'), ('YES', 'SFTP'), ('N', 'FTP'), ('', 'FTP'), ('y', 'FTP')]:
            self.assertEqual(C.cms_pg_flag_protocol(flag, 'y'), proto, flag)
        with self.assertRaises(ValueError):
            C.cms_pg_flag_protocol('Y', 'other')

    def test_unknown_receiver_label_is_refused(self):
        with self.assertRaisesRegex(AssertionError, 'SC 또는 LM'):
            C.cms_sc_wait_uploads(None, {}, '/tmp', label='XX')

    def test_test_file_has_no_newline_so_ascii_mode_keeps_size(self):
        with tempfile.TemporaryDirectory() as root:
            path = C.cms_sftp_put(FakeServer(root), '/PG/FTP/CMS', 'a.dat', 300)
            data = Path(root, 'PG', 'FTP', 'CMS', 'a.dat').read_bytes()
        self.assertEqual(path, '/PG/FTP/CMS/a.dat')
        self.assertEqual(len(data), 300)
        self.assertNotIn(b'\n', data)
        self.assertNotIn(b'\r', data)


class CmsTransferPlanTests(unittest.TestCase):
    """cms_transfer_plan — 방향별 프로토콜·접속 정보, 섹션 스코프, 누락·형식 오류 처리."""

    # ── [CMS] download ──
    def test_download_sftp_uses_cms_sftp_port(self):
        p = C.cms_transfer_plan('download', CMSWEB_SFTP='Y', CMS_SFTP_PORT='2322')
        self.assertEqual((p['protocol'], p['port'], p['port_key']), ('SFTP', 2322, '[CMS] CMS_SFTP_PORT'))
        self.assertEqual((p['problems'], p['notes']), ([], []))

    def test_download_ftp_is_port_21_fixed(self):
        p = C.cms_transfer_plan('download', CMSWEB_SFTP='N', CMS_SFTP_PORT='2322')
        self.assertEqual((p['protocol'], p['port'], p['port_key']), ('FTP', 21, '21 고정'))
        self.assertEqual(p['problems'], [])

    def test_download_flag_strip_and_case(self):
        p = C.cms_transfer_plan('download', CMSWEB_SFTP=' y ', CMS_SFTP_PORT=2322)
        self.assertEqual(p['protocol'], 'SFTP')
        self.assertTrue(p['notes'])                 # 공백·소문자는 알린다
        self.assertEqual(p['problems'], [])         # PG(첫 글자 'N' 아님 → SFTP)와도 같다

    def test_download_rule_mismatch_with_pg_is_problem(self):
        # 빈 값: 도구는 FTP, PG(CMS)는 'N' 이 아니므로 SFTP
        p = C.cms_transfer_plan('download', CMSWEB_SFTP='', CMS_SFTP_PORT='2322')
        self.assertEqual((p['protocol'], p['pg_protocol']), ('FTP', 'SFTP'))
        self.assertIn('Y 또는 N', p['problems'][0])

    def test_download_bad_port_falls_back_like_pg(self):
        # PG strtol <= 0 → 기본 22 (CCMSEnv.cpp) — 같은 값으로 메우고 note 만 남긴다
        for raw in ('', 'abc', '0', None):
            p = C.cms_transfer_plan('download', CMSWEB_SFTP='Y', CMS_SFTP_PORT=raw)
            self.assertEqual(p['port'], 22, raw)
            self.assertEqual(p['problems'], [], raw)
            self.assertTrue(p['notes'], raw)
        p = C.cms_transfer_plan('download', CMSWEB_SFTP='Y', CMS_SFTP_PORT='2322x')
        self.assertEqual(p['port'], 2322)           # strtol 처럼 앞 숫자만
        p = C.cms_transfer_plan('download', CMSWEB_SFTP='Y', CMS_SFTP_PORT='70000')
        self.assertIn('범위', p['problems'][0])

    # ── [CMS] upload ──
    def test_upload_sftp_and_ftp_ports_from_cfg(self):
        kw = dict(NWDAF_SFTP_PORT='32001', NWDAF_FTP_PORT='2121')
        p = C.cms_transfer_plan('upload', NWDAF_SFTP='Y', **kw)
        self.assertEqual((p['protocol'], p['port'], p['port_key']), ('SFTP', 32001, '[CMS] NWDAF_SFTP_PORT'))
        p = C.cms_transfer_plan('upload', NWDAF_SFTP='N', **kw)
        self.assertEqual((p['protocol'], p['port'], p['port_key']), ('FTP', 2121, '[CMS] NWDAF_FTP_PORT'))

    def test_upload_ftp_port_default_21(self):
        p = C.cms_transfer_plan('upload', NWDAF_SFTP='N', NWDAF_FTP_PORT='')
        self.assertEqual(p['port'], 21)
        self.assertEqual(p['problems'], [])

    # ── [ZONE] lm ──
    LM = dict(SFTP_ADDR='10.0.0.5', SFTP_PORT='2222', SFTP_PATH='/upm/in',
              ODALM_ACT_ADDR='10.0.0.6', ODALM_PORT='2121', ODALM_PATH_01='lm/in')

    def test_lm_sftp_uses_sftp_keys(self):
        p = C.cms_transfer_plan('lm', SFTP_YN='Y', **self.LM)
        self.assertEqual((p['protocol'], p['addr'], p['port'], p['path']), ('SFTP', '10.0.0.5', 2222, '/upm/in'))
        self.assertEqual(p['keys'], '[ZONE] SFTP_ADDR / [ZONE] SFTP_PORT / [ZONE] SFTP_PATH')
        self.assertEqual(p['problems'], [])

    def test_lm_ftp_uses_odalm_keys(self):
        p = C.cms_transfer_plan('lm', SFTP_YN='N', **self.LM)
        self.assertEqual((p['protocol'], p['addr'], p['port'], p['path']), ('FTP', '10.0.0.6', 2121, 'lm/in'))
        self.assertEqual(p['port_key'], '[ZONE] ODALM_PORT')
        self.assertEqual(p['problems'], [])

    def test_lm_empty_flag_is_ftp_like_pg(self):
        p = C.cms_transfer_plan('lm', SFTP_YN='', **self.LM)
        self.assertEqual((p['protocol'], p['pg_protocol']), ('FTP', 'FTP'))
        self.assertEqual(p['problems'], [])

    def test_lm_lowercase_y_mismatches_pg(self):
        p = C.cms_transfer_plan('lm', SFTP_YN='y', **self.LM)
        self.assertEqual((p['protocol'], p['pg_protocol']), ('SFTP', 'FTP'))
        self.assertTrue(p['problems'])

    def test_lm_missing_and_malformed_values(self):
        lm = dict(self.LM, SFTP_ADDR='', SFTP_PORT='', SFTP_PATH='upm')
        p = C.cms_transfer_plan('lm', SFTP_YN='Y', **lm)
        text = ' | '.join(p['problems'])
        self.assertIn('[ZONE] SFTP_ADDR 가 비어', text)
        self.assertIn('[ZONE] SFTP_PORT', text)     # ZONE 은 atoi → 0, 기본값 없음
        self.assertIn('/ 로 시작', text)
        self.assertEqual(p['port'], 22)             # 도구 쪽은 22 로 메운다
        p = C.cms_transfer_plan('lm', SFTP_YN='N', **dict(self.LM, ODALM_ACT_ADDR='10.0.0.300'))
        self.assertIn('IPv4', p['problems'][0])

    # ── 섹션 스코프 ──
    def test_section_scope_is_strict(self):
        with self.assertRaisesRegex(ValueError, r'SFTP_PORT'):
            C.cms_transfer_plan('download', CMSWEB_SFTP='Y', SFTP_PORT='22')        # [ZONE] 키
        with self.assertRaisesRegex(ValueError, r'CMS_SFTP_PORT'):
            C.cms_transfer_plan('lm', SFTP_YN='Y', CMS_SFTP_PORT='22')              # [CMS] 키
        with self.assertRaisesRegex(ValueError, r'NWDAF_SFTP_PORT'):
            C.cms_transfer_plan('download', CMSWEB_SFTP='Y', NWDAF_SFTP_PORT='22')  # 다른 방향
        with self.assertRaisesRegex(ValueError, 'download / upload / lm'):
            C.cms_transfer_plan('zone', SFTP_YN='Y')


class CmsServiceCodeCheckTests(unittest.TestCase):
    """서비스코드 확인 — 미존재(SKIP)와 조회 오류·미조회(SKIP 아님)를 구분한다."""

    def test_found(self):
        info = C.cms_zone_summary('A', [{'SC_FTP_YN': 'N', 'ZONE_CODE': 'ZN1'}])
        got = C.cms_service_code_check({'A': info}, 'A')
        self.assertEqual(got['state'], 'found')
        self.assertIs(got['info'], info)

    def test_missing_means_skip(self):
        got = C.cms_service_code_check({'A': C.cms_zone_summary('A', [])}, 'A')
        self.assertEqual(got['state'], 'missing')
        self.assertIn('SKIP', got['reason'])

    def test_lookup_error_is_not_missing(self):
        info = C.cms_zone_lookup_failed('A', 'Communication link failure')
        self.assertFalse(info['found'])
        got = C.cms_service_code_check({'A': info}, 'A')
        self.assertEqual(got['state'], 'error')
        self.assertIn('Communication link failure', got['reason'])
        self.assertNotIn('SKIP', got['reason'])

    def test_not_looked_up_is_unknown(self):
        got = C.cms_service_code_check({}, 'A', '시작 전 조회 생략(CMS_ZONE_SHOW=False)')
        self.assertEqual(got['state'], 'unknown')
        self.assertIn('CMS_ZONE_SHOW', got['reason'])
        self.assertEqual(C.cms_service_code_check(None, 'A')['state'], 'unknown')


class CmsScVerifyTests(unittest.TestCase):
    """CMS_SC_VERIFY(file/log)와 PG.CMS201 로그로 하는 SC 업로드 판정."""

    CASE = {'sc_data': 'TRAP_X_20261223180946.dat', 'sc_fin': 'TRAP_X_20261223180946.FIN'}
    HEAD = 'CCMSWeb.cpp       :0752| '

    def log(self, *lines, errors=()):
        return '\n'.join([self.HEAD + ln for ln in lines] + [C._SC_LOG_ERR_MARK] + list(errors)) + '\n'

    def test_mode_values(self):
        self.assertEqual(C.cms_sc_verify_mode('file'), {'mode': 'file', 'problem': ''})
        self.assertEqual(C.cms_sc_verify_mode(' LOG ')['mode'], 'log')
        bad = C.cms_sc_verify_mode('sftp')
        self.assertEqual(bad['mode'], 'file')
        self.assertIn('CMS_SC_VERIFY', bad['problem'])
        self.assertTrue(C.cms_sc_verify_mode('')['problem'])

    def test_command_greps_both_names_and_marks_errors(self):
        cmd = C.cms_sc_upload_log_command(self.CASE, '/LOG/RT/SESSION.CMS201.01.*')
        self.assertIn("-e 'TRAP_X_20261223180946.dat'", cmd)
        self.assertIn("-e 'TRAP_X_20261223180946.FIN'", cmd)
        self.assertIn(C._SC_LOG_ERR_MARK, cmd)
        self.assertIn('tail -n 3', cmd)
        with self.assertRaises(AssertionError):
            C.cms_sc_upload_log_command({'sc_data': "a'b", 'sc_fin': 'x.FIN'}, '/LOG/x')
        with self.assertRaises(AssertionError):
            C.cms_sc_upload_log_command(self.CASE, '')

    def test_ftp_and_sftp_success(self):
        text = self.log('Put Filename     [TRAP_X_20261223180946.dat]',
                        'Put Filename     [TRAP_X_20261223180946.FIN]')
        got = C.cms_sc_upload_log_verdict(text, self.CASE)
        self.assertEqual(got['verdict'], 'UPLOADED')
        self.assertTrue(got['data'] and got['fin'])

    def test_ftp_data_failure(self):
        # FTP 는 데이터 Put 이 실패해도 FIN 의 Put Filename 줄을 찍는다
        text = self.log('Put ENB File error [TRAP_X_20261223180946.dat]: (550)',
                        'Put Filename     [TRAP_X_20261223180946.FIN]')
        got = C.cms_sc_upload_log_verdict(text, self.CASE)
        self.assertEqual(got['verdict'], 'FAILED')
        self.assertFalse(got['data'])
        self.assertFalse(got['fin'])

    def test_ftp_fin_failure_despite_fin_put_line(self):
        text = self.log('Put Filename     [TRAP_X_20261223180946.dat]',
                        'Put Fin File error [TRAP_X_20261223180946.FIN]: (550)',
                        'Put Filename     [TRAP_X_20261223180946.FIN]')
        got = C.cms_sc_upload_log_verdict(text, self.CASE)
        self.assertEqual(got['verdict'], 'FAILED')
        self.assertTrue(got['data'])
        self.assertFalse(got['fin'])

    def test_sftp_failure_without_name_is_not_found_with_hint(self):
        text = self.log(errors=['SFTP Upload Error [7:Could not connect]'])
        got = C.cms_sc_upload_log_verdict(text, self.CASE)
        self.assertEqual(got['verdict'], 'NOT_FOUND')
        self.assertIn('Could not connect', got['reason'])

    def test_data_only_is_not_found(self):
        got = C.cms_sc_upload_log_verdict(self.log('Put Filename [TRAP_X_20261223180946.dat]'), self.CASE)
        self.assertEqual(got['verdict'], 'NOT_FOUND')
        self.assertIn('.FIN', got['reason'])

    def test_no_lines(self):
        got = C.cms_sc_upload_log_verdict('', self.CASE)
        self.assertEqual(got['verdict'], 'NOT_FOUND')
        self.assertEqual(got['lines'], [])

    def test_quiet(self):
        C.cms_sc_upload_log_should_be_quiet(self.log(), self.CASE)
        with self.assertRaises(AssertionError):
            C.cms_sc_upload_log_should_be_quiet(self.log('Put Filename [TRAP_X_20261223180946.dat]'), self.CASE)


try:
    import pyftpdlib  # noqa: F401
    HAVE_PYFTPDLIB = True
except ImportError:
    HAVE_PYFTPDLIB = False


@unittest.skipUnless(HAVE_PYFTPDLIB, 'pyftpdlib 필요(142 venv)')
class CmsFtpTests(unittest.TestCase):
    """CMSWEB_SFTP=N — PG RunFtpCMS 흉내: TYPE A → CWD → 목록 → RETR → 같은 디렉터리에 FIN STOR."""
    DIR = '/PG/FTP/CMS'

    def setUp(self):
        self.port = _free_port()
        env = mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP': 'dl-secret', 'PG_PWD_CMS_SFTP_UPLOAD': 'sc-secret'})
        env.start()
        self.addCleanup(env.stop)
        self.server = C.cms_ftp_start(self.port, '127.0.0.1', 'pg', self.DIR)

    def tearDown(self):
        C.cms_sftp_stop(self.server)

    def _login(self, port, password):
        import ftplib
        ftp = ftplib.FTP()
        ftp.connect('127.0.0.1', port, timeout=5)
        ftp.login('pg', password)
        ftp.voidcmd('TYPE A')
        return ftp

    @staticmethod
    def _raw(ftp, cmd, data=None):
        # TYPE A 그대로 바이트를 주고받는다(ftplib retr/storlines 는 줄 끝을 바꾼다) — PG NLCFTP 흉내
        conn = ftp.transfercmd(cmd)
        out = b''
        try:
            if data is None:
                while True:
                    chunk = conn.recv(8192)
                    if not chunk:
                        break
                    out += chunk
            else:
                conn.sendall(data)
        finally:
            conn.close()
        ftp.voidresp()
        return out

    def test_pg_style_get_and_fin_put_are_recorded(self):
        case_path = C.cms_sftp_put(self.server, self.DIR, 'SVC_20261124120000_200.dat', 200)
        ftp = self._login(self.port, 'dl-secret')
        try:
            ftp.cwd(self.DIR)
            self.assertIn('SVC_20261124120000_200.dat', ftp.nlst('SVC_20261124120000_200.dat')[0])
            got = bytearray()
            ftp.retrbinary('RETR SVC_20261124120000_200.dat', got.extend)   # TYPE 는 RETR 전에 다시 I 가 된다
            ftp.voidcmd('TYPE A')
            ascii_data = self._raw(ftp, 'RETR SVC_20261124120000_200.dat')
            self._raw(ftp, 'STOR SVC_20261124120000_PGNPGN99_20261124120001.FIN', b'')
        finally:
            ftp.quit()
        self.assertEqual(case_path, self.DIR + '/SVC_20261124120000_200.dat')
        self.assertEqual(len(got), 200)
        self.assertEqual(len(ascii_data), 200)          # ASCII 모드여도 크기가 그대로
        C.cms_sftp_wait_download(self.server, 'SVC_20261124120000_200.dat', timeout=3, poll=0.1)
        fin = C.cms_sftp_wait_upload(self.server, 'SVC_20261124120000_PGNPGN99_', timeout=3, poll=0.1)
        self.assertEqual(fin['size'], 0)
        self.assertEqual(os.path.dirname(fin['path']),
                         os.path.join(self.server.directory, 'PG', 'FTP', 'CMS'))
        C.cms_sftp_clear(self.server)
        self.assertEqual((C.cms_sftp_downloads(self.server), C.cms_sftp_uploads(self.server)), ([], []))

    def test_wrong_password_is_refused(self):
        import ftplib
        with self.assertRaises(ftplib.error_perm):
            self._login(self.port, 'wrong')

    def test_stop_removes_owned_temp_root(self):
        root = self.server.directory
        self.assertTrue(os.path.basename(root).startswith('cms_files_'))
        C.cms_sftp_stop(self.server)
        self.assertFalse(os.path.exists(root))

    def test_port_in_use_and_missing_secret_fail_clearly(self):
        with self.assertRaisesRegex(AssertionError, '열 수 없습니다'):
            C.cms_ftp_start(self.port, '127.0.0.1', 'pg', self.DIR)
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP': ''}):
            with self.assertRaisesRegex(AssertionError, 'PG_PWD_CMS_SFTP'):
                C.cms_ftp_start(_free_port(), '127.0.0.1', 'pg', self.DIR)

    @unittest.skipIf(hasattr(os, 'geteuid') and os.geteuid() == 0, 'root 는 21 을 열 수 있다')
    def test_privileged_port_gives_permission_guidance(self):
        before = set(os.listdir(tempfile.gettempdir()))
        with self.assertRaisesRegex(AssertionError, '권한이 없습니다.*고정값\\(21\\)'):
            C.cms_ftp_start(21, '127.0.0.1', 'pg', self.DIR)
        with self.assertRaises(ValueError):
            C.cms_ftp_start(_free_port(), '127.0.0.1', 'pg', self.DIR, passive_ports='a-b')
        leaked = [d for d in set(os.listdir(tempfile.gettempdir())) - before if d.startswith('cms_files_')]
        self.assertEqual(leaked, [])

    def test_sc_ftp_mount_puts_files_in_upload_dir(self):
        with tempfile.TemporaryDirectory() as tmp:
            upload = os.path.join(tmp, 'cmsweb', 'upload')
            port = _free_port()
            sc = C.cms_sc_ftp_start(port, '127.0.0.1', 'pg', self.DIR, upload)
            try:
                case = {'sc_data': 'SVC_20261124120000.dat', 'sc_fin': 'SVC_20261124120000.FIN', 'size': 50}
                ftp = self._login(port, 'sc-secret')
                try:
                    ftp.cwd(self.DIR)                                  # RunFtpSC: CWD SC_PATH → 상대 PUT
                    self.assertEqual(ftp.pwd(), self.DIR)
                    self._raw(ftp, 'STOR ' + case['sc_data'], b'z' * 50)
                    self._raw(ftp, 'STOR ' + case['sc_fin'], b'')
                finally:
                    ftp.quit()
                got = C.cms_sc_wait_uploads(sc, case, upload, timeout=3, poll=0.1)
                self.assertEqual(got['data']['size'], 50)
                self.assertEqual(sorted(os.listdir(upload)), sorted([case['sc_data'], case['sc_fin']]))
            finally:
                C.cms_sftp_stop(sc)


class _RemoteScMixin(object):
    """[SC] SC_PRIIP 가 다른 서버일 때 — 그 서버에 SC 계정으로 붙어 SC_PATH 를 확인한다."""
    SC_PATH = '/PG/FTP/CMS'
    PROTO = 'SFTP'

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.port = _free_port()
        env = mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP_UPLOAD': 'sc-secret'})
        env.start()
        self.addCleanup(env.stop)
        self.server = self.start_server()
        self.dir = Path(self.tmp.name, 'PG', 'FTP', 'CMS')
        self.dir.mkdir(parents=True, exist_ok=True)
        self.case = {'sc_data': 'SVC_20261125100000.dat', 'sc_fin': 'SVC_20261125100000.FIN', 'size': 30}

    def tearDown(self):
        self.server.stop()
        self.tmp.cleanup()

    def args(self):
        return (self.PROTO, '127.0.0.1', self.port, 'pg', self.SC_PATH)

    def test_check_wait_and_cleanup_on_remote_sc(self):
        self.assertIn('읽기 가능', C.cms_sc_remote_check(*self.args()))
        with self.assertRaisesRegex(AssertionError, '업로드가 다 오지'):
            C.cms_sc_remote_wait_uploads(*self.args(), self.case, timeout=0.5, poll=0.1)
        (self.dir / self.case['sc_data']).write_bytes(b'x' * 30)
        (self.dir / self.case['sc_fin']).write_bytes(b'')
        (self.dir / 'OTHER.dat').write_bytes(b'')
        got = C.cms_sc_remote_wait_uploads(*self.args(), self.case, timeout=3, poll=0.1)
        self.assertEqual((got['data']['size'], got['fin']['size']), (30, 0))
        with self.assertRaisesRegex(AssertionError, '크기'):
            C.cms_sc_remote_wait_uploads(*self.args(), dict(self.case, size=31), timeout=1, poll=0.1)
        result = C.cms_sc_remote_cleanup(*self.args(), [self.case['sc_data'], self.case['sc_fin'], '../x'])
        self.assertEqual(sorted(result['removed']), sorted([self.case['sc_data'], self.case['sc_fin']]))
        self.assertEqual(sorted(os.listdir(self.dir)), ['OTHER.dat'])

    def test_wrong_password_and_missing_dir_fail_clearly(self):
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP_UPLOAD': 'wrong'}):
            with self.assertRaisesRegex(AssertionError, '로그인 실패'):
                C.cms_sc_remote_check(*self.args())
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_SFTP_UPLOAD': ''}):
            with self.assertRaisesRegex(AssertionError, 'PG_PWD_CMS_SFTP_UPLOAD'):
                C.cms_sc_remote_check(*self.args())
        with self.assertRaisesRegex(AssertionError, '읽을 수 없습니다'):
            C.cms_sc_remote_check(self.PROTO, '127.0.0.1', self.port, 'pg', '/no/such/dir')
        self.assertTrue(C.cms_sc_remote_cleanup(self.PROTO, '127.0.0.1', _free_port(), 'pg', '/x', ['a'])['failed'])

    def test_remote_lm_uses_lm_password_and_dat_names(self):
        case = {'lm_data': 'SVC_20261125100000.DAT', 'lm_fin': 'SVC_20261125100000.FIN', 'size': 5}
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_LM': ''}):
            with self.assertRaisesRegex(AssertionError, 'PG_PWD_CMS_LM'):
                C.cms_sc_remote_check(*self.args(), label='LM')
        with mock.patch.dict(os.environ, {'PG_PWD_CMS_LM': 'sc-secret'}):
            self.assertIn('읽기 가능', C.cms_sc_remote_check(*self.args(), label='LM'))
            (self.dir / case['lm_data']).write_bytes(b'x' * 5)
            (self.dir / case['lm_fin']).write_bytes(b'')
            got = C.cms_sc_remote_wait_uploads(*self.args(), case, timeout=3, poll=0.1, label='LM')
        self.assertEqual((got['data']['filename'], got['data']['size']), (case['lm_data'], 5))


@unittest.skipUnless(HAVE_PARAMIKO, 'paramiko 필요(142 venv)')
class CmsScRemoteSftpTests(_RemoteScMixin, unittest.TestCase):
    PROTO = 'SFTP'

    def start_server(self):
        return C._load_sftp().SftpServer(self.port, '127.0.0.1', 'pg', 'sc-secret',
                                         directory=self.tmp.name).start()


@unittest.skipUnless(HAVE_PYFTPDLIB, 'pyftpdlib 필요(142 venv)')
class CmsScRemoteFtpTests(_RemoteScMixin, unittest.TestCase):
    PROTO = 'FTP'

    def start_server(self):
        return C._load_ftp().FtpServer(self.port, '127.0.0.1', 'pg', 'sc-secret',
                                       directory=self.tmp.name, own_ioloop=True).start()


class FtpServerDefaultTests(unittest.TestCase):
    def test_upm_ftp_server_has_no_mounts_by_default(self):
        server = C._load_ftp().FtpServer(2121, directory=tempfile.gettempdir())
        self.assertEqual(server.mounts, [])
        self.assertEqual(server.downloads(), [])


if __name__ == '__main__':
    unittest.main()
