"""Offline tests for SadHelper (no PG, no PDB)."""
import os
import socket
import sys
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import SadHelper as sad  # noqa: E402


class NumbersTest(unittest.TestCase):
    def test_min_to_mdn(self):
        self.assertEqual(sad.sad_min_to_mdn('1090070010'), '01090070010')

    def test_test_min_inside_range(self):
        self.assertEqual(sad.sad_test_min('1090070000', '1090070500', 40), '1090070040')
        self.assertEqual(sad.sad_test_min('1090070000', '1090070500', 500), '1090070500')

    def test_test_min_outside_range(self):
        with self.assertRaises(ValueError):
            sad.sad_test_min('1090070000', '1090070500', 501)
        with self.assertRaises(ValueError):
            sad.sad_test_min('1090070000', '1090070500', -1)


class SqlTest(unittest.TestCase):
    def test_insert_columns_match_values(self):
        self.assertEqual(len(sad._SESSION_COLUMNS), len(sad._SESSION_VALUES))
        self.assertEqual(sad.session_insert_sql().count('?'), 9)

    def test_bound_columns(self):
        bound = [c for c, v in zip(sad._SESSION_COLUMNS, sad._SESSION_VALUES) if v == '?']
        self.assertEqual(bound, ['SESSION_ID', 'MDN', 'MSISDN', 'IMSI', 'APN',
                                 'SERVICE_ID', 'DESTINATION_HOST', 'BIND', 'LOOKUP'])

    def test_delete_range_refuses_wide_range(self):
        with self.assertRaises(ValueError):
            sad.sad_delete_range(None, '1090070000', '1190070000')


class CommandTest(unittest.TestCase):
    PREFIX = '. $HOME/.profile >/dev/null 2>&1; pfmCMD $PKGID 000002 020804 0'

    def test_command_line(self):
        self.assertEqual(sad.sad_command_line(self.PREFIX, 1002, '1090070010'),
                         self.PREFIX + ' 1002 D,1090070010')
        self.assertEqual(sad.sad_command_line(self.PREFIX, '1002', '1090070010', 'X'),
                         self.PREFIX + ' 1002 X,1090070010')

    def test_command_line_rejects_shell_text(self):
        for arg in ('', '1 2', 'a;rm', '$(id)', 'a|b', "a'b"):
            with self.assertRaises(ValueError):
                sad.sad_command_line(self.PREFIX, 1002, arg)
        with self.assertRaises(ValueError):
            sad.sad_command_line(self.PREFIX, '10a2', '1090070010')


class LogTest(unittest.TestCase):
    TEXT = ('a| Do-Work-D PDB MIN[1090070010] target 1 sessions\n'
            'b| Single JOB Normal finished - PDB 1090070010 [1 / 1]\n')

    def test_contains(self):
        sad.sad_log_should_contain(self.TEXT, 'target 1 sessions', '[1 / 1]')
        with self.assertRaises(AssertionError):
            sad.sad_log_should_contain(self.TEXT, '[1 / 0]')

    def test_not_contains(self):
        sad.sad_log_should_not_contain(self.TEXT, 'target empty')
        with self.assertRaises(AssertionError):
            sad.sad_log_should_not_contain(self.TEXT, 'Single JOB')

    def test_lines_with(self):
        self.assertEqual(len(sad.sad_lines_with(self.TEXT, 'PDB')), 2)


class RbusSinkTest(unittest.TestCase):
    def test_collects_bytes_after_mark(self):
        probe = socket.socket()
        probe.bind(('127.0.0.1', 0))
        port = probe.getsockname()[1]
        probe.close()
        sink = sad.sad_rbus_start('127.0.0.1', port)
        try:
            with socket.create_connection(('127.0.0.1', port), timeout=2) as c:
                c.sendall(b'old')
                deadline = time.time() + 2
                while sad.sad_rbus_mark(sink) < 3 and time.time() < deadline:
                    time.sleep(0.05)
                mark = sad.sad_rbus_mark(sink)
                c.sendall(b'A\x00V2000\x0001090070010\x001090070010_SAD1')
                deadline = time.time() + 2
                while time.time() < deadline:
                    try:
                        sad.sad_rbus_should_contain(sink, mark, '01090070010', '1090070010_SAD1')
                        break
                    except AssertionError:
                        time.sleep(0.05)
                got = sad.sad_rbus_should_contain(sink, mark, '01090070010', '1090070010_SAD1')
                self.assertNotIn(b'old', got)
            with self.assertRaises(AssertionError):
                sad.sad_rbus_should_contain(sink, sad.sad_rbus_mark(sink), '01090070010')
            self.assertEqual(len(sad.sad_rbus_peers(sink)), 1)
        finally:
            sad.sad_rbus_stop(sink)


class ListFileTests(unittest.TestCase):
    def test_path(self):
        self.assertEqual(sad.sad_list_file_path('/PG/SAD/', 'ROBOT_SAD_005.DAT'), '/PG/SAD/ROBOT_SAD_005.DAT')
        for d, n in (('PG/SAD', 'A.DAT'), ('/PG/../etc', 'A.DAT'), ('/PG/SAD', '../A'),
                     ('/PG/SAD', 'A B'), ('/PG/SAD', 'A;rm'), ('/PG/$X', 'A.DAT'), ('/PG/SAD', '..')):
            with self.assertRaises(ValueError):
                sad.sad_list_file_path(d, n)

    def test_command(self):
        self.assertEqual(sad.sad_list_file_command('/PG/SAD', 'F.DAT', ['1090070551', '1090070552']),
                         "printf '%s\\n' 1090070551 1090070552 > /PG/SAD/F.DAT")
        self.assertEqual(sad.sad_list_file_command('/PG/SAD', 'F.DAT', ['1090070551', '']),
                         "printf '%s\\n' 1090070551 '' > /PG/SAD/F.DAT")
        self.assertEqual(sad.sad_list_file_command('/PG/SAD', 'F.DAT', []), ': > /PG/SAD/F.DAT')
        self.assertIn("'a;b'", sad.sad_list_file_command('/PG/SAD', 'F.DAT', ['a;b']))
        with self.assertRaises(ValueError):
            sad.sad_list_file_command('/PG/SAD', 'F.DAT', ['a\nb'])



class Smf1005Tests(unittest.TestCase):
    def test_dnn_list(self):
        self.assertEqual(sad.sad_dnn_list('ims,200, e2enotest.skt.com ,5g.sktelecom.com'),
                         ['ims', '200', 'e2enotest.skt.com', '5g.sktelecom.com'])
        self.assertEqual(sad.sad_dnn_list(''), [])
        self.assertEqual(sad.sad_dnn_list(None), [])

    def test_finished_line(self):
        self.assertEqual(sad.sad_1005_finished_line(1, 0, 2),
                         '[Total : 1 / Success : 1 / Fail : 0 / MDN INSERT(Altibase) : 0 / MDN INSERT(Goldilocks): 2]')
        self.assertIn('MDN INSERT(Altibase) : 1 /', sad.sad_1005_finished_line('1', '0', '1', '1'))

    def test_smf_range_guard(self):
        for first, last in (('1090073001', '1090073999'), ('1090073000', '1090073998'),
                            ('1090073000', '1090074999')):
            with self.assertRaises(ValueError):
                sad.sad_delete_smf_range(None, first, last)



class SmfList1006Tests(unittest.TestCase):
    def test_finished_line(self):
        self.assertEqual(sad.sad_1006_finished_line(3, 2, 1, 2),
                         '[Total : 3 / Success : 2 / Fail : 1 / MDN INSERT(Altibase) : 0 / MDN INSERT(Goldilocks) : 2]')
        self.assertIn('MDN INSERT(Altibase) : 2 /', sad.sad_1006_finished_line('3', '2', '1', '2', '2'))

    def test_test_mins(self):
        mins = sad.sad_test_mins('1090074000', '1090074999', 500, 101)
        self.assertEqual((len(mins), mins[0], mins[-1]), (101, '1090074500', '1090074600'))
        with self.assertRaises(ValueError):
            sad.sad_test_mins('1090074000', '1090074999', 950, 101)

    def test_mins_to_mdns_and_counts(self):
        self.assertEqual(sad.sad_mins_to_mdns(['1090074350', '1090074351']), ['01090074350', '01090074351'])
        self.assertEqual(sad.sad_noti_rows_by_count([{'MDN_LIST_CNT': 100}, {'MDN_LIST_CNT': '1'}]), [1, 100])


if __name__ == '__main__':
    unittest.main()
