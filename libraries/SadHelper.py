"""
SadHelper.py — SAD (Session Detach by OAM command) helper
=========================================================

PG.SAD (`SADMain`, process `SAD201`) takes its work from PFM OAM commands. The suite
triggers it over SSH on the PG host:

    pfmCMD $PKGID 000002 020804 0 <code> D,<arg>

`pfmCMD` always prints "command success!" (CSADMain::DoCmd returns 0 whatever happens),
so every result is judged from the SAD201 log, the PDB and the RBUS receiver.
Details: tests/sad/SPEC.md.

1002 (CSADWork::DoWorkMin → DetachMin)
  MIN → min2mdn → T_SESSION_INFO `APN != 'ims' AND APN != 'sos' AND MDN = ?`
  → per session: DESTINATION_HOST token (1 token → it, 2 → the second) is the
  T_PCRF_CONN_LIST name → CNotiODBCSender::Send(name, SERVICE_ID, ...) → RBUS 'A' noti.

1003 (CSADWork::DoWorkLocalMinList → LocalDetachMin)
  file `[SAD] FILE_PATH/<name>` → per line, the text before the first whitespace is the MIN
  → T_SESSION_INFO `APN = 'ims' AND MDN = ?` → the same Send per session.
  The suite writes that file on the PG host (sad_write_list_file) and removes it afterwards.

RBUS receiver
  PCF-ROBOT in T_PCRF_CONN_LIST points at the tool host, port 8886. The RBUS client
  library is a binary that is not in the source tree, so the receiver here only accepts
  TCP connections and keeps every byte it gets. It never answers.
"""
import os
import re
import shlex
import socket
import sys
import threading

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import PdbHelper as _pdb                     # noqa: E402  sibling (db_count/db_execute)
import SrasHelper as _sras                   # noqa: E402  sibling (min2mdn, log mark/since)

TBL_SESSION = 'T_SESSION_INFO'
SESSION_DESCRIPTION = 'ROBOT-SAD'

# NAG seed row (config/db_seed/dev.sql, T_SESSION_INFO for ${NAG_MDN}) with the values
# 1002 reads (SESSION_ID, MDN, APN, DESTINATION_HOST, SERVICE_ID) bound.
_SESSION_COLUMNS = (
    'SESSION_ID', 'MDN', 'MSISDN', 'IMSI', 'SESSION_STATUS',
    'RULE_BASE_NAME1', 'CONTROLABLE_USER', 'OPEN_DATE', 'OPEN_TIME', 'UPDATE_DATE',
    'UPDATE_TIME', 'LOCATION_ID', 'LOCATION_STATUS', 'CCR_TYPE', 'CCR_RECORD_NO',
    'IP_ADDR', 'CLIENT_HOST', 'CLIENT_REALM', 'BEARER_ID', 'PROC_SYSTEM',
    'QCI_LEVEL', 'APN_TYPE', 'APN', 'RM_PROCESSING', 'SERVICE_ID',
    'RAT_TYPE', 'DESTINATION_HOST', 'PRIORITY_LEVEL', 'PRE_EMPTION_CAPABILITY', 'PRE_EMPTION_VULNERABILITY',
    'ZONE_INFO_AVP', 'SC_FLAG', 'R2', 'IP_VERSION', 'SGSN_MCC_MNC',
    'BIND', 'LOOKUP', 'RULE_NAME',
)
_SESSION_VALUES = (
    '?', '?', '?', '?', "'2'",
    "'NoQoS_NoGBR_IMS'", "'N'", "'20221123'", "'184834'", "'20221124'",
    "'185659'", "'22445:15'", "'0'", "'2'", "'5'",
    "'2001:0d88:131f:0000::/64'", "'ltepgw47.skt.net'", "'skt.net'", "' '", "'P'",
    "'5'", "'2'", '?', "'N'", '?',
    "'L'", '?', "'11'", "'1'", "'1'",
    "'1111111111'", "'0'", "'L'", "'6'", "'45005'",
    '?', '?', "'" + SESSION_DESCRIPTION + "'",
)
_IP_ADDR = '2001:0d88:131f:0000::/64'


def session_insert_sql() -> str:
    """INSERT for one T_SESSION_INFO row. Binds: SESSION_ID, MDN, MSISDN, IMSI, APN,
    SERVICE_ID, DESTINATION_HOST, BIND, LOOKUP."""
    return ('INSERT INTO %s (%s) VALUES (%s)'
            % (TBL_SESSION, ', '.join(_SESSION_COLUMNS), ', '.join(_SESSION_VALUES)))


# ── Numbers ───────────────────────────────────────────────────────

def sad_min_to_mdn(min_: str) -> str:
    """MDN that PG looks up for a 10-digit MIN (same NumberConverter::min2mdn as SRAS)."""
    return _sras.sras_min_to_mdn(min_)


def sad_mins_to_mdns(mins) -> list:
    """MDNs of the MINs, in order."""
    return [sad_min_to_mdn(m) for m in mins or []]


def sad_test_min(first_min: str, last_min: str, offset) -> str:
    """MIN `first_min + offset`, refused when it leaves the test range [first_min, last_min]."""
    lo, hi, off = int(str(first_min)), int(str(last_min)), int(offset)
    if len(str(first_min)) != 10 or len(str(last_min)) != 10 or lo > hi:
        raise ValueError('test MIN range must be two 10-digit MINs: %r..%r' % (first_min, last_min))
    value = lo + off
    if off < 0 or value > hi:
        raise ValueError('MIN offset %d is outside the test range %s..%s' % (off, first_min, last_min))
    return '%010d' % value


# ── PDB ───────────────────────────────────────────────────────────

def sad_seed_session(conn, min_: str, apn: str, destination_host: str, service_id: str,
                     seq=1) -> str:
    """Insert one T_SESSION_INFO row for `min_` (commit). Returns its SESSION_ID.

    SESSION_ID is `<MIN>_SAD<seq>`; a leftover row with that id is reused, not duplicated.
    """
    mdn = sad_min_to_mdn(min_)
    session_id = '%s_SAD%d' % (min_, int(seq))
    exists = _pdb.db_count(conn, 'SELECT COUNT(*) FROM ' + TBL_SESSION + ' WHERE SESSION_ID = ?', session_id)
    if exists:
        return session_id
    _pdb.db_execute(
        conn, session_insert_sql(),
        session_id, mdn, '82' + str(min_), '45005' + str(min_), str(apn),
        str(service_id), str(destination_host), mdn + _IP_ADDR, mdn + str(apn),
    )
    return session_id


def sad_delete_sessions(conn, mdns: list) -> int:
    """Delete T_SESSION_INFO rows of the given test MDNs (commit). Returns rows deleted."""
    total = 0
    for d in mdns or []:
        total += max(_pdb.db_execute(conn, 'DELETE FROM ' + TBL_SESSION + ' WHERE MDN = ?', str(d)), 0)
    return total


def sad_delete_range(conn, first_min: str, last_min: str) -> int:
    """Suite-level cleanup: every T_SESSION_INFO row of the test MIN range (commit)."""
    lo, hi = sad_min_to_mdn(first_min), sad_min_to_mdn(last_min)
    if len(lo) != 11 or len(hi) != 11 or not lo.startswith('01') or lo[:7] != hi[:7]:
        raise ValueError('refusing to delete MDN range %s..%s' % (lo, hi))
    return max(_pdb.db_execute(conn, 'DELETE FROM ' + TBL_SESSION + ' WHERE MDN BETWEEN ? AND ?', lo, hi), 0)


# ── OAM trigger ───────────────────────────────────────────────────

def sad_command_line(prefix: str, code, arg: str, act_type: str = 'D') -> str:
    """Shell line for one SAD command, e.g. `<prefix> 1002 D,1090070010`."""
    c = str(code)
    a = str(arg)
    if not c.isdigit():
        raise ValueError('SAD command code must be digits: %r' % c)
    if not a or any(ch in a for ch in ' \t\n;&|$`\'"<>()\\'):
        raise ValueError('SAD argument must be one plain word: %r' % a)
    if len(str(act_type)) != 1:
        raise ValueError('actType must be one character: %r' % act_type)
    return '%s %s %s,%s' % (str(prefix).strip(), c, act_type, a)


def sad_run_command(host: str, user: str, prefix: str, code, arg: str, act_type: str = 'D',
                    key_file: str = '') -> str:
    """Run the SAD OAM command on the PG host and return its output."""
    import SshHelper
    line = sad_command_line(prefix, code, arg, act_type)
    return SshHelper.run_remote_command(host, user, line, key_file=key_file, timeout=30)


# ── 1005 SMF sessions (T_SMF_SESSION_INFO → T_PCF_SESSION_NOTI) ───

def sad_dnn_list(value: str) -> list:
    """`[SAD] DNN` (comma separated) as a list, the way CSADMain builds its DNN condition."""
    return [d.strip() for d in str(value or '').split(',') if d.strip()]


def sad_seed_smf_session(conn, min_: str, dnn: str, sst, sd, node_id: str, seq=1) -> str:
    """Insert one T_SMF_SESSION_INFO row for the MDN of `min_` (commit); `sd` None → NULL.
    Same row as the SRAS suite seeds; PDU_SESSION_ID is seq + 1. Returns its SM_POLICY_ID."""
    return _sras.sras_seed_session(conn, sad_min_to_mdn(min_), dnn, sst, sd, node_id,
                                   pdu_session_id=int(seq) + 1)


def sad_delete_smf(conn, mdns: list) -> dict:
    """Delete the MDNs' T_SMF_SESSION_INFO rows and the T_PCF_SESSION_NOTI rows listing them."""
    return {'sessions': _sras.sras_delete_sessions(conn, mdns), 'noti': _sras.sras_delete_noti(conn, mdns)}


def sad_delete_smf_range(conn, first_min: str, last_min: str, sessions: bool = True) -> dict:
    """Suite-level cleanup of a 1005 range that is one block of 1000 MINs (…000 to …999):
    T_SMF_SESSION_INFO by MDN prefix (unless `sessions` is false — second DB) and T_PCF_SESSION_NOTI by MDN_LIST."""
    lo, hi = sad_min_to_mdn(first_min), sad_min_to_mdn(last_min)
    if lo[:8] != hi[:8] or not lo.endswith('000') or not hi.endswith('999'):
        raise ValueError('1005 range must be one block of 1000 MINs (…000–…999): %s..%s' % (first_min, last_min))
    return _sras.sras_delete_by_prefix(conn, lo[:8], sessions=sessions)


def sad_noti_row_for(rows: list, pcf_name: str, dnn: str) -> dict:
    """The NOTI row (from SrasHelper.sras_noti_rows) with this PCF_NAME and DNN."""
    for r in rows or []:
        if r['PCF_NAME'] == str(pcf_name) and r['DNN'] == str(dnn):
            return r
    raise AssertionError('PCF_NAME=%s DNN=%s 노티 행이 없습니다: %s'
                         % (pcf_name, dnn, _sras._describe(rows or [])))


def sad_1005_finished_line(succ, fail, goldilocks, altibase=0) -> str:
    """The 1005 completion line body after `Min Session Normal Finished! PDB `."""
    return ('[Total : 1 / Success : %d / Fail : %d / MDN INSERT(Altibase) : %d / MDN INSERT(Goldilocks): %d]'
            % (int(succ), int(fail), int(altibase), int(goldilocks)))


def sad_1006_finished_line(total, succ, fail, goldilocks, altibase=0) -> str:
    """The 1006 completion line body after `Min List Session Normal Finished! PDB `.
    Unlike 1005 there is a space before the colon after `MDN INSERT(Goldilocks)`."""
    return ('[Total : %d / Success : %d / Fail : %d / MDN INSERT(Altibase) : %d / MDN INSERT(Goldilocks) : %d]'
            % (int(total), int(succ), int(fail), int(altibase), int(goldilocks)))


def sad_test_mins(first_min: str, last_min: str, offset, count) -> list:
    """`count` consecutive test MINs from `first_min` + `offset`, all inside the range."""
    return [sad_test_min(first_min, last_min, int(offset) + i) for i in range(int(count))]


def sad_noti_rows_by_count(rows: list) -> list:
    """MDN_LIST_CNT of each NOTI row, sorted — for a check that does not depend on row order."""
    return sorted(int(r['MDN_LIST_CNT']) for r in rows or [])


# ── 1003 MIN list file (on the PG host) ───────────────────────────

_FILE_NAME = re.compile(r'^[A-Za-z0-9_.-]+$')
_FILE_DIR = re.compile(r'^/[A-Za-z0-9_./-]*$')


def sad_list_file_path(directory: str, name: str) -> str:
    """`<directory>/<name>` for a 1003 list file; refuses anything but plain names."""
    d, n = str(directory).rstrip('/'), str(name)
    if not _FILE_DIR.match(str(directory)) or not d or '..' in d.split('/'):
        raise ValueError('SAD FILE_PATH must be an absolute plain path: %r' % directory)
    if not _FILE_NAME.match(n) or n in ('.', '..'):
        raise ValueError('SAD list file name must be one plain word: %r' % n)
    return '%s/%s' % (d, n)


def sad_list_file_command(directory: str, name: str, lines) -> str:
    """Shell line that writes `lines` (one per line, '' = blank line) to the list file.
    An empty list writes an empty file."""
    path = shlex.quote(sad_list_file_path(directory, name))
    items = [str(x) for x in (lines or [])]
    if any('\n' in x or '\r' in x for x in items):
        raise ValueError('a list file line must not contain a newline: %r' % items)
    if not items:
        return ': > %s' % path
    return "printf '%%s\\n' %s > %s" % (' '.join(shlex.quote(x) for x in items), path)


def sad_write_list_file(host: str, user: str, directory: str, name: str, lines,
                        key_file: str = '') -> str:
    """Write the 1003 list file on the PG host. Returns its path."""
    import SshHelper
    SshHelper.run_remote_command(host, user, sad_list_file_command(directory, name, lines),
                                 key_file=key_file, timeout=30)
    return sad_list_file_path(directory, name)


def sad_remove_list_file(host: str, user: str, directory: str, name: str, key_file: str = '') -> None:
    """Remove the 1003 list file on the PG host (no error when it is missing)."""
    import SshHelper
    path = shlex.quote(sad_list_file_path(directory, name))
    SshHelper.run_remote_command(host, user, 'rm -f %s' % path, key_file=key_file, timeout=30)


# ── Log ───────────────────────────────────────────────────────────

def sad_log_mark(host: str, user: str, log_glob: str, key_file: str = '') -> dict:
    """Remember the end of the newest SAD201 log before a command."""
    return _sras.sras_log_mark(host, user, log_glob, key_file)


def sad_log_since(host: str, user: str, mark: dict, key_file: str = '') -> str:
    """SAD201 log text written after `mark`."""
    return _sras.sras_log_since(host, user, mark, key_file)


def sad_lines_with(text: str, needle: str) -> list:
    """Log lines that contain `needle`."""
    return [ln for ln in str(text).splitlines() if needle in ln]


def sad_log_should_contain(text: str, *needles) -> None:
    """Every needle must appear in the log text."""
    missing = [n for n in needles if str(n) not in str(text)]
    if missing:
        raise AssertionError('SAD201 로그에 없음: %s\n--- 로그 ---\n%s' % (missing, _tail(text)))


def sad_log_should_not_contain(text: str, *needles) -> None:
    """No needle may appear in the log text."""
    found = [n for n in needles if str(n) in str(text)]
    if found:
        raise AssertionError('SAD201 로그에 있으면 안 됨: %s\n--- 로그 ---\n%s' % (found, _tail(text)))


def _tail(text: str, n: int = 40) -> str:
    lines = str(text).splitlines()
    return '\n'.join(lines[-n:]) if lines else '(빈 로그)'


# ── RBUS receiver (PCF-ROBOT) ─────────────────────────────────────

class _RbusSink:
    """Accept any number of TCP connections and keep every byte received. Never writes."""

    def __init__(self, host: str, port: int):
        self.addr = (host, port)
        self.server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.server.bind(self.addr)
        self.server.listen(8)
        self.server.settimeout(0.5)
        self.lock = threading.Lock()
        self.chunks = []                     # (peer, bytes)
        self.peers = []
        self.stop = threading.Event()
        self.threads = []
        t = threading.Thread(target=self._accept_loop, name='sad-rbus-accept', daemon=True)
        t.start()
        self.threads.append(t)

    def _accept_loop(self):
        while not self.stop.is_set():
            try:
                conn, peer = self.server.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            with self.lock:
                self.peers.append('%s:%d' % peer)
            t = threading.Thread(target=self._read_loop, args=(conn, peer), daemon=True)
            t.start()
            self.threads.append(t)

    def _read_loop(self, conn, peer):
        conn.settimeout(0.5)
        try:
            while not self.stop.is_set():
                try:
                    data = conn.recv(65536)
                except socket.timeout:
                    continue
                except OSError:
                    return
                if not data:
                    return
                with self.lock:
                    self.chunks.append(('%s:%d' % peer, data))
        finally:
            conn.close()

    def data(self) -> bytes:
        with self.lock:
            return b''.join(c for _, c in self.chunks)

    def close(self):
        self.stop.set()
        try:
            self.server.close()
        except OSError:
            pass
        for t in self.threads:
            t.join(timeout=2)


def sad_rbus_start(host: str, port) -> object:
    """Start the PCF-ROBOT RBUS receiver on host:port (host '' or 0.0.0.0 = all addresses)."""
    return _RbusSink(str(host), int(port))


def sad_rbus_stop(sink) -> None:
    if sink is not None:
        sink.close()


def sad_rbus_mark(sink) -> int:
    """Number of bytes received so far (use before a command)."""
    return len(sink.data())


def sad_rbus_received_since(sink, mark) -> bytes:
    return sink.data()[int(mark):]


def sad_rbus_peers(sink) -> list:
    with sink.lock:
        return list(sink.peers)


def sad_rbus_should_contain(sink, mark, *needles) -> bytes:
    """Bytes received after `mark` must contain every needle (ASCII). Returns them."""
    got = sad_rbus_received_since(sink, mark)
    missing = [n for n in needles if str(n).encode() not in got]
    if missing:
        raise AssertionError('RBUS 수신(PCF-ROBOT) %dB 에 없음: %s (접속 %s) %r'
                             % (len(got), missing, sad_rbus_peers(sink), got[:200]))
    return got
