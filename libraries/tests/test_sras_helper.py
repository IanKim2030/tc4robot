"""SrasHelper offline checks — wire bytes, number rules, history parsing, fake-PG transport. No PG/DB."""
from pathlib import Path
import socket
import sys
import threading
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import SrasHelper as S


class FakeSrasPg:
    """Minimal PG.SRAS stand-in: same framing as CSock.cpp, replies like CSessionDetachMain::Run."""

    def __init__(self, station='SS', rd_delay=0.0):
        self.station = station
        self.rd_delay = rd_delay
        self.received = []
        self.srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(('127.0.0.1', 0))
        self.srv.listen(1)
        self.port = self.srv.getsockname()[1]
        self.conn = None
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def _recv_exact(self, n):
        buf = b''
        while len(buf) < n:
            chunk = self.conn.recv(n - len(buf))
            if not chunk:
                raise ConnectionError
            buf += chunk
        return buf

    def _reply(self, msg_type, result=None):
        body = b'' if result is None else result.encode() + b'\x00'
        self.conn.sendall(S.sras_build_header(self.station, msg_type, len(body)) + body)

    def _run(self):
        self.conn, _ = self.srv.accept()
        try:
            while True:
                head = S.sras_parse_header(self._recv_exact(17))
                body = self._recv_exact(head['body_size']) if head['body_size'] else b''
                self.received.append((head, body))
                if head['msg_type'] == 'HR':
                    self._reply('HA')
                elif head['msg_type'] == 'RD':
                    self._reply('RD', '0000' if head['group_id'] == self.station else '1002')
                    time.sleep(self.rd_delay)        # PG processes after answering
                elif head['msg_type'] == 'XX':
                    self.conn.close()
                    return
                else:
                    self._reply(head['msg_type'], '1003')
        except (ConnectionError, OSError):
            pass

    def close(self):
        for s in (self.conn, self.srv):
            try:
                s.close()
            except Exception:
                pass


class WireTests(unittest.TestCase):
    def test_header_bytes(self):
        self.assertEqual(S.sras_build_header('SS', 'RD', 27), b'SS\x00RD\x000000000027\x00')
        self.assertEqual(len(S.sras_build_header('DS', 'HR', 0)), 17)

    def test_rd_body(self):
        self.assertEqual(S.sras_build_rd_body(['1090060001', '1090060002']), b'00002,1090060001,1090060002')
        self.assertEqual(S.sras_build_rd_body(['1090060001'], count=5), b'00005,1090060001')

    def test_rd_body_guards(self):
        with self.assertRaises(ValueError):
            S.sras_build_rd_body([])
        with self.assertRaises(ValueError):
            S.sras_build_rd_body(['1090060001'] * 1200)          # > 12012 bytes
        self.assertEqual(len(S.sras_build_rd_body(['1090060001'] * 1000)), 6 + 1000 * 11 - 1)

    def test_parse_frame(self):
        frame = S.sras_parse_frame(S.sras_build_header('SS', 'RD', 5), b'0000\x00')
        self.assertEqual((frame['group_id'], frame['msg_type'], frame['body_size'], frame['result']),
                         ('SS', 'RD', 5, '0000'))
        S.sras_response_should_be(frame, 'RD', result='0000', body_size=5, group_id='SS')
        with self.assertRaises(AssertionError):
            S.sras_response_should_be(frame, 'RD', result='1002')


class NumberTests(unittest.TestCase):
    def test_min_to_mdn(self):
        self.assertEqual(S.sras_min_to_mdn('1090060001'), '01090060001')
        # '0' 시작 MIN 은 그대로 조회한다 — 141 PG.SRAS 실측(2026-12-08 로그 'SELECT NOT FOUND MDN [0109006007]')
        self.assertEqual(S.sras_min_to_mdn('0109006007'), '0109006007')
        self.assertEqual(S.sras_min_to_mdn('1309123456'), '01220123456')
        self.assertEqual(S.sras_min_to_mdn('8912345678'), '98912345678')

    def test_mdn_to_min_and_ranges(self):
        self.assertEqual(S.sras_mdn_to_min('01090060040'), '1090060040')
        self.assertEqual(S.sras_test_mdns('0109006', 40, 2), ['01090060040', '01090060041'])
        with self.assertRaises(ValueError):
            S.sras_test_mdns('0109006', 9999, 2)

    def test_telecenter(self):
        self.assertEqual([S.sras_telecenter_id(v) for v in ('01', '10', '11', '51', '61')],
                         ['01', '01', '11', '51', '61'])


class HistTests(unittest.TestCase):
    LINE = ('[10:00:00:000001][Info   ] CSessionDetachMain.cpp:0484| HIST INSERT SUCCESS['
            '01,20261202,100000,SS,RD,/PG/SRAS_HIST/SRAS_MIN_20261202100000,,0000,4,2,1,0,0,0,]\n'
            '[10:00:00:000002][Info   ] CSessionDetachMain.cpp:0461| SRAS MIN_LIST NAME '
            '[/PG/SRAS_HIST/SRAS_MIN_20261202100000]\n')

    def test_parse(self):
        hist = S.sras_parse_hist_lines(self.LINE)
        self.assertEqual(len(hist), 1)
        S.sras_hist_should_match(hist[0], result='0000', req_min_list_cnt=4, found_min_cnt=2,
                                 duplicate_cnt=1, station='SS', msg_type='RD')
        self.assertEqual(S.sras_parse_min_list_names(self.LINE), ['/PG/SRAS_HIST/SRAS_MIN_20261202100000'])
        with self.assertRaises(AssertionError):
            S.sras_hist_should_match(hist[0], found_min_cnt=3)


class NotiAssertionTests(unittest.TestCase):
    ROW = {'OPEN_DATE': '20261202100000123', 'PACKAGE_ID': '01', 'PCF_NAME': 'ROBOT-mp01-app01',
           'WORK_ID': 7, 'DNN': '5g.sktelecom.com', 'S_NSSAI_SST': 200, 'S_NSSAI_SD': '000001',
           'MDN_LIST_CNT': 2, 'MDN_LIST': '01090060200,01090060201'}

    def test_row_match(self):
        row = S._normalize_noti(dict(self.ROW))
        S.sras_noti_row_should_match(row, ['01090060201', '01090060200'], pcf_name='ROBOT-mp01-app01',
                                     dnn='5g.sktelecom.com', sst=200, sd='000001', package_id='01')
        self.assertEqual(S.sras_noti_should_share_work_id([row], 6), 7)
        with self.assertRaises(AssertionError):
            S.sras_noti_should_share_work_id([row], 7)
        with self.assertRaises(AssertionError):
            S.sras_noti_row_should_match(row, ['01090060200'])


class NsaTests(unittest.TestCase):
    """NSA (MODE != SA) rules from CWork::Processing and FindSessionId (OPTION queries)."""

    def test_option_selects(self):
        self.assertTrue(S.sras_nsa_option_selects('1', 'ims'))
        self.assertFalse(S.sras_nsa_option_selects('1', 'lte.sktelecom.com'))
        self.assertTrue(S.sras_nsa_option_selects('2', 'lte.sktelecom.com'))
        self.assertFalse(S.sras_nsa_option_selects('2', 'ims'))
        self.assertTrue(S.sras_nsa_option_selects('3', 'ims'))
        self.assertFalse(S.sras_nsa_option_selects('3', 'internet'))
        self.assertTrue(S.sras_nsa_option_selects('a', 'internet'))
        self.assertFalse(S.sras_nsa_option_selects('A', 'sos'))
        with self.assertRaises(ValueError):
            S.sras_nsa_option_selects('Fail', 'ims')

    def test_apns_match_option(self):
        for option in S.NSA_OPTIONS:
            apns = S.sras_nsa_apns(option)
            self.assertTrue(S.sras_nsa_option_selects(option, apns['selected']), option)
            self.assertFalse(S.sras_nsa_option_selects(option, apns['excluded']), option)
            for apn in apns['dual']:
                self.assertTrue(S.sras_nsa_option_selects(option, apn), option)
        self.assertEqual(S.sras_nsa_apns('1')['dual'], [])
        self.assertEqual(len(S.sras_nsa_apns('3')['dual']), 2)

    def test_expected_hist(self):
        none = S.sras_nsa_expected_hist([])
        self.assertEqual(none, {'found_min_cnt': 0, 'ims_noti_cnt': 0, 'lte_noti_cnt': 0, 'dual_noti_cnt': 0})
        two = S.sras_nsa_expected_hist([('01090060001', 'ims', True), ('01090060000', 'lte.sktelecom.com', True)])
        self.assertEqual(two, {'found_min_cnt': 2, 'ims_noti_cnt': 1, 'lte_noti_cnt': 1, 'dual_noti_cnt': 0})
        failed = S.sras_nsa_expected_hist([('01090060000', 'ims', False)])
        self.assertEqual(failed['found_min_cnt'], 1)
        self.assertEqual(failed['ims_noti_cnt'], 0)
        # Same MDN, two APNs: the second row is DUAL and both IMS and LTE lose it.
        dual = S.sras_nsa_expected_hist([('01090060000', 'lte.sktelecom.com', True), ('01090060000', 'ims', True)])
        self.assertEqual(dual, {'found_min_cnt': 1, 'ims_noti_cnt': 0, 'lte_noti_cnt': 0, 'dual_noti_cnt': 1})

    def test_lte_session_sql_uses_sras_description(self):
        sql = S._lte_session_insert_sql()
        self.assertIn("'ROBOT-SRAS'", sql)
        self.assertNotIn("'ROBOT-SAD'", sql)
        self.assertTrue(sql.startswith('INSERT INTO T_SESSION_INFO'))

    def test_lte_prefix_guard(self):
        with self.assertRaises(ValueError):
            S.sras_delete_lte_by_prefix(None, '0109')
        with self.assertRaises(ValueError):
            S.sras_delete_lte_by_prefix(None, '9109006')

    def test_sends_should_succeed_names_broker(self):
        S.sras_nsa_sends_should_succeed('FOUND SESSION CNT [1]\n##RBus Noti Success(A) ...\n')
        text = ('##RBus Noti Fail(A) VER[V2000] SIZE[268] TARGET_NAME[PCF-ROBOT / A] ERR[socket initial error!]\n'
                'CSubsPmNoti::SendNew Failed (host:PCF-ROBOT, serivceid:000001)\n')
        with self.assertRaises(AssertionError) as ctx:
            S.sras_nsa_sends_should_succeed(text)
        self.assertIn('nRBusMain', str(ctx.exception))
        self.assertIn('socket initial error', str(ctx.exception))

    def test_log_assertions(self):
        text = 'a FOUND SESSION CNT [1]\nb HIST INSERT SUCCESS[x]\n'
        S.sras_log_should_contain(text, 'FOUND SESSION CNT [1]')
        S.sras_log_should_not_contain(text, 'SendNew Failed')
        self.assertEqual(S.sras_log_lines_with(text, 'HIST'), ['b HIST INSERT SUCCESS[x]'])
        with self.assertRaises(AssertionError):
            S.sras_log_should_contain(text, 'NOT FOUND SESSION')
        with self.assertRaises(AssertionError):
            S.sras_log_should_not_contain(text, 'FOUND SESSION CNT')


class TransportTests(unittest.TestCase):
    def setUp(self):
        self.pg = FakeSrasPg(rd_delay=0.3)
        self.client = S.sras_connect('127.0.0.1', self.pg.port, 5)

    def tearDown(self):
        S.sras_close(self.client)
        self.pg.close()

    def test_hr_ha(self):
        frame = S.sras_health_check(self.client, 'SS', 5)
        S.sras_response_should_be(frame, 'HA', body_size=0, group_id='SS')

    def test_rd_single_send_and_barrier(self):
        frame = S.sras_send_rd(self.client, 'SS', ['1090060001', '1090060002'])
        S.sras_response_should_be(frame, 'RD', result='0000', body_size=5)
        started = time.monotonic()
        S.sras_wait_processed(self.client, 'SS', 5)
        self.assertGreaterEqual(time.monotonic() - started, 0.25)   # waited for the RD "processing"
        head, body = self.pg.received[0]
        self.assertEqual(body, b'00002,1090060001,1090060002')
        self.assertEqual(head['body_size'], len(body))

    def test_other_group(self):
        frame = S.sras_send_rd(self.client, S.sras_other_group_id('SS'), ['1090060001'])
        S.sras_response_should_be(frame, 'RD', result='1002')

    def test_keepalive_ha_is_skipped(self):
        S.sras_keepalive_start(self.client, 'SS', 0.05)
        deadline = time.monotonic() + 5
        while self.client.keepalive_sent < 3 and time.monotonic() < deadline:
            time.sleep(0.02)
        frame = S.sras_send_rd(self.client, 'SS', ['1090060001'])
        S.sras_response_should_be(frame, 'RD', result='0000')
        self.assertGreaterEqual(frame['skipped_ha'], 1)
        S.sras_keepalive_stop(self.client)
        self.assertTrue(S.sras_is_connected(self.client))

    def test_peer_close_detected(self):
        self.client.send(S.sras_build_message('SS', 'XX'))
        deadline = time.monotonic() + 5
        while S.sras_is_connected(self.client) and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertFalse(S.sras_is_connected(self.client))
        with self.assertRaises(AssertionError):
            S.sras_health_check(self.client, 'SS', 1)


if __name__ == '__main__':
    unittest.main()
