"""
SrasHelper.py — SRAS (Session Detach) client helper
====================================================

The tool plays the **SRAS/NMC client**. PG.SRAS (`rtSrasMain`, process `SRAS201`)
is a single-client TCP server (`PG_V2.cfg [SRAS] SRAS_PORT`). Details: tests/sras/SPEC.md.

Wire format (PG-NMC-SRAS interface spec V1.2 + `SessionDetach.V1.7/CSock.cpp`)
  Header 17 bytes, every field NUL-terminated:
    GROUP_ID  3  ('SS' / 'DS' + NUL)
    MSG_TYPE  3  ('HR' 'HA' 'RD' ... + NUL)
    BODY_SIZE 11 (10-digit zero-padded decimal + NUL) — body length, body has no NUL
  RD body  : COUNT(5 digits) ',' MIN ',' MIN ...   e.g. b'00002,1090060001,1090060002'
  RD reply : header + RESULT 5 bytes ('0000' + NUL), BODY_SIZE 0000000005
  HR/HA    : header only, BODY_SIZE 0000000000

PG receive quirks this helper works around (CSock::RecvData)
  * The header and the body are each read with ONE `recv(MSG_DONTWAIT)`, the body
    1 ms after the header. A body that has not fully arrived makes PG close the
    connection. So a request is always sent with one `sendall` of header+body.
  * A body shorter than 5 bytes underflows PG's parser (`strlen(body) - 5`) and can
    kill the process. `sras_build_rd_body` refuses to build one.
  * PG's request buffer is 12*1001 bytes while it accepts BODY_SIZE up to 12*1010.
    Bodies above 12012 bytes overflow PG; they are refused here.

Processing barrier
  PG answers RD **before** processing it (CSessionDetachMain::Run) and handles one
  message at a time. After an RD reply has been read, the next HA that arrives proves
  the RD was fully processed (session lookup, T_PCF_SESSION_NOTI INSERT, history).
  `sras_wait_processed` sends HR and waits for that HA — no sleep.

Keepalive
  PG closes the connection after `[SRAS] HEALTH_CHECK_TIME` seconds without receiving
  anything (30 s on dev). A background thread sends HR every `interval` seconds.
  Sends share a lock; only the Robot thread reads. HA frames that are not awaited
  are skipped by the readers.

DB helpers reuse PdbHelper (sibling module): the connection, rollback-before-read and
commit-after-write rules are the same as the CDS/CMS suites (docs/shared/PDB.md).
"""
import os
import re
import select
import socket
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import PdbHelper as _pdb                     # noqa: E402  sibling (db_rows/db_execute, session payload)

HEADER_SIZE = 17
MSG_HR = 'HR'
MSG_HA = 'HA'
MSG_RD = 'RD'
RESULT_SIZE = 5
MAX_MIN_COUNT = 99999                        # COUNT field is 5 digits
PG_BODY_BUFFER = 12 * 1001                   # ST_REQUEST_MSG.szBody — larger bodies overflow PG
_MIN_BODY_SIZE = 6                           # 'NNNNN,' — PG parser underflows below 5 bytes

TBL_SESSION = 'T_SMF_SESSION_INFO'
TBL_NOTI = 'T_PCF_SESSION_NOTI'
TBL_GLOBAL = 'T_GLOBAL_VAL'
WORK_ID_VAR = 'SESS_DETACH_WORK_ID'
_NOTI_COLUMNS = ('OPEN_DATE', 'PACKAGE_ID', 'PCF_NAME', 'WORK_ID', 'DNN',
                 'S_NSSAI_SST', 'S_NSSAI_SD', 'MDN_LIST_CNT', 'MDN_LIST')


class SrasConnectionClosed(Exception):
    """PG closed the SRAS connection or the socket failed."""


# ── Wire format ───────────────────────────────────────────────────

def _field(value: str, size: int) -> bytes:
    raw = str(value).encode('ascii')
    if len(raw) > size - 1:
        raise ValueError('field %r is longer than %d bytes' % (value, size - 1))
    return raw + b'\x00' * (size - len(raw))


def sras_build_header(group_id: str, msg_type: str, body_size: int) -> bytes:
    """Build the 17-byte SRAS header (GROUP_ID 3 / MSG_TYPE 3 / BODY_SIZE 11, NUL-terminated)."""
    size = int(body_size)
    if size < 0 or size > 9999999999:
        raise ValueError('BODY_SIZE out of range: %d' % size)
    return _field(group_id, 3) + _field(msg_type, 3) + ('%010d' % size).encode('ascii') + b'\x00'


def sras_build_rd_body(mins: list, count=None) -> bytes:
    """Build an RD body: COUNT(5 digits) + ',' + comma-joined MINs.

    `count` defaults to the number of MINs; pass a different value to send a COUNT that
    disagrees with the list. Bodies PG cannot handle safely (shorter than 6 bytes or
    longer than PG's 12012-byte buffer) raise ValueError instead of being sent.
    """
    mins = [str(m) for m in (mins or [])]
    if not mins:
        raise ValueError('RD needs at least one MIN (an empty list makes a body PG may crash on)')
    cnt = len(mins) if count is None or str(count) == '' else int(count)
    if cnt < 0 or cnt > MAX_MIN_COUNT:
        raise ValueError('COUNT out of range (0..99999): %d' % cnt)
    body = ('%05d,' % cnt + ','.join(mins)).encode('ascii')
    if len(body) < _MIN_BODY_SIZE:
        raise ValueError('RD body shorter than %d bytes: %r' % (_MIN_BODY_SIZE, body))
    if len(body) > PG_BODY_BUFFER:
        raise ValueError('RD body is %d bytes; PG buffer holds %d' % (len(body), PG_BODY_BUFFER))
    return body


def sras_build_message(group_id: str, msg_type: str, body: bytes = b'') -> bytes:
    """Header + body as one buffer (sent with a single sendall)."""
    body = body or b''
    if isinstance(body, str):
        body = body.encode('ascii')
    return sras_build_header(group_id, msg_type, len(body)) + body


def _cstr(raw: bytes) -> str:
    return raw.split(b'\x00', 1)[0].decode('ascii', errors='replace')


def sras_parse_header(data: bytes) -> dict:
    """Parse a 17-byte header into {'group_id', 'msg_type', 'body_size'}."""
    if len(data) != HEADER_SIZE:
        raise ValueError('SRAS header must be %d bytes, got %d' % (HEADER_SIZE, len(data)))
    size_text = _cstr(data[6:17])
    if not size_text.isdigit():
        raise ValueError('BODY_SIZE is not numeric: %r' % data[6:17])
    return {'group_id': _cstr(data[0:3]), 'msg_type': _cstr(data[3:6]), 'body_size': int(size_text)}


def sras_parse_frame(header: bytes, body: bytes = b'') -> dict:
    """Parse a reply frame. RD/RC/RL/error replies carry RESULT in the first 5 bytes."""
    frame = sras_parse_header(header)
    frame['body'] = body or b''
    frame['result'] = _cstr(body[:RESULT_SIZE]) if len(body) >= RESULT_SIZE else ''
    return frame


# ── Client ────────────────────────────────────────────────────────

class _SrasClient:
    def __init__(self, sock):
        self.sock = sock
        self.lock = threading.Lock()
        self.closed = False
        self.error = ''
        self.keepalive_stop = None
        self.keepalive_thread = None
        self.keepalive_sent = 0

    def send(self, data: bytes):
        if self.closed:
            raise SrasConnectionClosed('SRAS 연결이 이미 닫혀 있습니다 — %s' % (self.error or 'closed'))
        with self.lock:
            try:
                self.sock.sendall(data)
            except OSError as exc:
                self._mark_closed('송신 실패: %s' % exc)
                raise SrasConnectionClosed('SRAS 송신 실패 — %s' % exc) from exc

    def _mark_closed(self, why: str):
        self.closed = True
        if not self.error:
            self.error = why

    def recv_exact(self, n: int, deadline: float) -> bytes:
        buf = bytearray()
        while len(buf) < n:
            left = deadline - time.monotonic()
            if left <= 0:
                raise socket.timeout('timed out')
            self.sock.settimeout(left)
            try:
                chunk = self.sock.recv(n - len(buf))
            except socket.timeout:
                raise
            except OSError as exc:
                self._mark_closed('수신 실패: %s' % exc)
                raise SrasConnectionClosed('SRAS 수신 실패 — %s' % exc) from exc
            if not chunk:
                self._mark_closed('PG 가 연결을 닫았습니다')
                raise SrasConnectionClosed('PG 가 SRAS 연결을 닫았습니다 (수신 %d/%d bytes)' % (len(buf), n))
            buf.extend(chunk)
        return bytes(buf)

    def recv_frame(self, deadline: float) -> dict:
        header = self.recv_exact(HEADER_SIZE, deadline)
        head = sras_parse_header(header)
        body = self.recv_exact(head['body_size'], deadline) if head['body_size'] else b''
        return sras_parse_frame(header, body)


def sras_connect(host: str, port, timeout=10):
    """Open the SRAS client connection to PG and return the client handle."""
    sock = socket.create_connection((host, int(port)), timeout=float(timeout))
    sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    return _SrasClient(sock)


def sras_close(client) -> None:
    """Stop the keepalive thread and close the connection (idempotent)."""
    if client is None:
        return
    sras_keepalive_stop(client)
    client.closed = True
    try:
        client.sock.close()
    except OSError:
        pass


def sras_keepalive_start(client, group_id: str, interval=10) -> None:
    """Send HR every `interval` seconds in the background so PG's idle timeout never fires."""
    if client.keepalive_thread is not None:
        return
    period = float(interval)
    if period <= 0:
        raise ValueError('keepalive interval must be positive')
    stop = threading.Event()
    message = sras_build_message(group_id, MSG_HR)

    def _run():
        while not stop.wait(period):
            try:
                client.send(message)
                client.keepalive_sent += 1
            except SrasConnectionClosed:
                return

    thread = threading.Thread(target=_run, name='sras-keepalive', daemon=True)
    client.keepalive_stop = stop
    client.keepalive_thread = thread
    thread.start()


def sras_keepalive_stop(client) -> None:
    """Stop the keepalive thread if it runs."""
    if client is None or client.keepalive_thread is None:
        return
    client.keepalive_stop.set()
    client.keepalive_thread.join(timeout=5)
    client.keepalive_thread = None
    client.keepalive_stop = None


def sras_is_connected(client) -> bool:
    """True while PG keeps the connection open.

    Peeks without consuming: pending HA bytes mean the peer is alive, an empty read
    means PG closed the connection (FIN), an error means RST.
    """
    if client is None or client.closed:
        return False
    try:
        readable, _, _ = select.select([client.sock], [], [], 0)
        if not readable:
            return True
        data = client.sock.recv(1, socket.MSG_PEEK | socket.MSG_DONTWAIT)
    except BlockingIOError:
        return True
    except OSError as exc:
        client._mark_closed('상태 확인 실패: %s' % exc)
        return False
    if data == b'':
        client._mark_closed('PG 가 연결을 닫았습니다')
        return False
    return True


def sras_close_reason(client) -> str:
    """Why the client considers the connection closed ('' while open)."""
    return '' if client is None else client.error


def _send(client, data: bytes, what: str) -> None:
    try:
        client.send(data)
    except SrasConnectionClosed as exc:
        raise AssertionError('%s — %s' % (what, exc))


def _await(client, wanted: str, timeout, what: str) -> dict:
    deadline = time.monotonic() + float(timeout)
    skipped = 0
    while True:
        try:
            frame = client.recv_frame(deadline)
        except socket.timeout:
            raise AssertionError('%s — %s초 안에 %s 응답이 오지 않았습니다 (건너뛴 HA %d건)'
                                 % (what, timeout, wanted, skipped))
        except SrasConnectionClosed as exc:
            raise AssertionError('%s — %s' % (what, exc))
        if frame['msg_type'] == wanted:
            frame['skipped_ha'] = skipped
            return frame
        if frame['msg_type'] == MSG_HA:
            skipped += 1
            continue
        raise AssertionError('%s — 기대하지 않은 응답 %s (RESULT=%s, BODY_SIZE=%d)'
                             % (what, frame['msg_type'], frame['result'], frame['body_size']))


def sras_health_check(client, group_id: str, timeout=10) -> dict:
    """Send HR and return the HA frame."""
    _send(client, sras_build_message(group_id, MSG_HR), 'HR 송신')
    return _await(client, MSG_HA, timeout, 'HR 송신')


def sras_send_rd(client, group_id: str, mins: list, count=None, timeout=10) -> dict:
    """Send one RD (header+body in one sendall) and return the RD reply frame (HA frames are skipped)."""
    body = sras_build_rd_body(mins, count)
    _send(client, sras_build_message(group_id, MSG_RD, body), 'RD 송신')
    frame = _await(client, MSG_RD, timeout, 'RD 송신(MIN %d건)' % len(mins))
    frame['request_body_size'] = len(body)
    return frame


def sras_wait_processed(client, group_id: str, timeout=60) -> dict:
    """Barrier: wait until PG has finished every message sent so far (HR → HA)."""
    _send(client, sras_build_message(group_id, MSG_HR), 'RD 처리 완료 대기(HR)')
    return _await(client, MSG_HA, timeout, 'RD 처리 완료 대기(HR)')


def sras_response_should_be(frame: dict, msg_type: str, result=None, body_size=None, group_id=None) -> None:
    """Assert reply fields; arguments left as None are not checked."""
    problems = []
    if frame['msg_type'] != msg_type:
        problems.append('MSG_TYPE %s (기대 %s)' % (frame['msg_type'], msg_type))
    if result is not None and frame['result'] != str(result):
        problems.append('RESULT %r (기대 %s)' % (frame['result'], result))
    if body_size is not None and frame['body_size'] != int(body_size):
        problems.append('BODY_SIZE %d (기대 %s)' % (frame['body_size'], body_size))
    if group_id is not None and frame['group_id'] != str(group_id):
        problems.append('GROUP_ID %r (기대 %s)' % (frame['group_id'], group_id))
    if problems:
        raise AssertionError('SRAS 응답 불일치 — ' + ', '.join(problems))


def sras_other_group_id(group_id: str) -> str:
    """The other station code (SS ↔ DS) — PG answers it with 1002."""
    return 'DS' if str(group_id) == 'SS' else 'SS'


# ── Numbers ───────────────────────────────────────────────────────

def sras_min_to_mdn(min_: str) -> str:
    """MDN that PG.SRAS looks up for a 10-digit MIN (NumberConverter::min2mdn, APP/DDR/SRC/Common/NumberConverter.cpp).

    A MIN starting with '0' is looked up as is. The source read on 2026-12-02 turns it into
    first 3 digits + '0' + last 7, but PG.SRAS on 141 does not: its log on 2026-12-08 shows
    `SELECT NOT FOUND MDN [0109006007]` for MIN 0109006007. The suite follows the observed behaviour.
    """
    m = str(min_)
    if len(m) != 10 or not m.isdigit():
        raise ValueError('MIN must be 10 digits: %r' % m)
    if m[0] == '0':
        return m
    for prefix, mdn_prefix in (('1309', '01220'), ('1313', '01224'),
                               ('1316', '01227'), ('1317', '01228')):
        if m.startswith(prefix):
            return mdn_prefix + m[4:10]
    if m.startswith('89'):
        return '989' + m[2:10]
    return '0' + m


def sras_mdn_to_min(mdn: str) -> str:
    """MIN for an MDN under the default rule ('0' + MIN). Raises for MDNs that need another rule."""
    d = str(mdn)
    if len(d) != 11 or not d.startswith('01') or not d.isdigit():
        raise ValueError('only 11-digit 01x MDNs map back by the default rule: %r' % d)
    m = d[1:]
    if sras_min_to_mdn(m) != d:
        raise ValueError('MDN %s does not map back by the default rule' % d)
    return m


def sras_test_mdns(base: str, start, count=1) -> list:
    """Test MDNs: base + 4-digit index, e.g. ('0109006', 40, 2) → ['01090060040', '01090060041']."""
    b = str(base)
    s, n = int(start), int(count)
    if len(b) != 7 or not b.isdigit():
        raise ValueError('MDN base must be 7 digits: %r' % b)
    if s < 0 or n < 1 or s + n > 10000:
        raise ValueError('index range %d..%d is outside 0000..9999' % (s, s + n - 1))
    return ['%s%04d' % (b, i) for i in range(s, s + n)]


def sras_mins_for(mdns: list) -> list:
    """MINs for MDNs under the default rule."""
    return [sras_mdn_to_min(d) for d in mdns]


def sras_telecenter_id(pkg_id) -> str:
    """T_GLOBAL_VAL PACKAGE_ID for WORK_ID (CSessionDetachMain.cpp: <11→01, <51→11, <61→51, else 61)."""
    v = int(str(pkg_id))
    if v < 0:
        raise ValueError('PKG_ID must not be negative: %r' % pkg_id)
    if v < 11:
        return '01'
    if v < 51:
        return '11'
    if v < 61:
        return '51'
    return '61'


# ── PDB ───────────────────────────────────────────────────────────

def _session_insert_sql(pdu_session_id: int, sst: int) -> str:
    # Same columns and payloads as PdbHelper.session_insert_sql; DNN, SD and NODE_ID are bound,
    # PDU_SESSION_ID and S_NSSAI_SST are validated integers written as literals (numeric columns).
    return (
        'INSERT INTO ' + TBL_SESSION + ' ('
        'SM_POLICY_ID, SUPI, PDU_SESSION_ID, GPSI, MDN, '
        'IP_ADDR, DNN, S_NSSAI_SST, S_NSSAI_SD, LOC_ID, '
        'MCC_MNC, RAT_TYPE, OCS_SUBS_STATUS, IN_HTTP_HEADER, IN_HTTP_PAYLOAD, '
        'OUT_HTTP_HEADER, OUT_HTTP_PAYLOAD, RES_URI, NOTI_URI, UDR_NOTI_URI, '
        'TM_NOTI_URI, STATUS, SUBSCRIBE, AF_SUBSCRIBE, NODE_ID, '
        'PROC_ID, SMF_ID, CONN_ID, STREAM_ID, CREATE_TIME, '
        'UPDATE_TIME, DESCRIPTION) '
        'VALUES ('
        "?, ?, %d, ?, ?, "
        "?, ?, %d, ?, '1200:926', "
        "'45005', 'NR', '1', NULL, '" % (pdu_session_id, sst) + _pdb._SESSION_IN_PAYLOAD + "', "
        "NULL, '" + _pdb._SESSION_OUT_PAYLOAD + "', ?, ?, ?, "
        "NULL, '3', NULL, NULL, ?, "
        "'SMF.MGR.01', '550e8400-e29b-41d4-a716-446655440012', 0, 803831, SYSDATE, "
        "SYSDATE, 'ROBOT-SRAS')"
    )


def sras_seed_session(conn, mdn: str, dnn: str, sst, sd: str, node_id: str,
                      pdu_session_id=2, tool_addr: str = '127.0.0.1:16101') -> str:
    """Insert one T_SMF_SESSION_INFO row for `mdn` (commit). Returns its SM_POLICY_ID.

    The SM_POLICY_ID is derived from MDN and PDU session id, so a leftover row of the
    same session is reused instead of duplicated (idempotent like the CDS seeding).
    """
    pdu = int(pdu_session_id)
    sst_v = int(sst)
    d = str(mdn)
    min_ = d[1:] if len(d) == 11 else d
    policy = '%s-%02d-ROBOTSRAS' % (d, pdu)
    exists = _pdb.db_count(conn, 'SELECT COUNT(*) FROM ' + TBL_SESSION + ' WHERE SM_POLICY_ID = ?', policy)
    if exists:
        return policy
    base = 'http://%s' % tool_addr
    _pdb.db_execute(
        conn, _session_insert_sql(pdu, sst_v),
        policy, 'imsi-45005' + min_, 'msisdn-82' + min_, d, '50.13.%d.%d' % (pdu, int(d[-2:])),
        str(dnn), None if sd is None else str(sd),
        '%s/npcf-smpolicycontrol/v1/sm-policies/%s' % (base, policy),
        '%s/npcf-smpolicycontrol/v1/smpc-status/imsi-45005%s/pdu-%d' % (base, min_, pdu),
        '%s/npcf-event-exposure/v1/nudr-smf-notify/%s' % (base, policy),
        str(node_id),
    )
    return policy


def sras_delete_sessions(conn, mdns: list) -> int:
    """Delete T_SMF_SESSION_INFO rows of the given test MDNs (commit). Returns rows deleted."""
    total = 0
    for d in mdns or []:
        total += max(_pdb.db_execute(conn, 'DELETE FROM ' + TBL_SESSION + ' WHERE MDN = ?', str(d)), 0)
    return total


def sras_delete_noti(conn, mdns: list) -> int:
    """Delete T_PCF_SESSION_NOTI rows whose MDN_LIST contains one of the MDNs (commit)."""
    total = 0
    for d in mdns or []:
        total += max(_pdb.db_execute(conn, 'DELETE FROM ' + TBL_NOTI + ' WHERE MDN_LIST LIKE ?',
                                     '%' + str(d) + '%'), 0)
    return total


def sras_delete_by_prefix(conn, mdn_prefix: str, sessions: bool = True) -> dict:
    """Suite-level cleanup of the test MDN range: NOTI rows by MDN_LIST and, unless
    `sessions` is false (second DB, which the suite never seeds), sessions by MDN."""
    p = str(mdn_prefix)
    if len(p) < 7 or not p.isdigit():
        raise ValueError('refusing a cleanup prefix shorter than 7 digits: %r' % p)
    deleted = 0
    if _pdb._as_bool(sessions):
        deleted = _pdb.db_execute(conn, 'DELETE FROM ' + TBL_SESSION + ' WHERE MDN LIKE ?', p + '%')
    noti = _pdb.db_execute(conn, 'DELETE FROM ' + TBL_NOTI + ' WHERE MDN_LIST LIKE ?', '%' + p + '%')
    return {'sessions': max(deleted, 0), 'noti': max(noti, 0)}


def sras_noti_rows(conn, mdns: list) -> list:
    """T_PCF_SESSION_NOTI rows whose MDN_LIST contains any of the MDNs (deduplicated, sorted)."""
    seen = {}
    cols = ', '.join(_NOTI_COLUMNS)
    for d in mdns or []:
        for row in _pdb.db_rows(conn, 'SELECT ' + cols + ' FROM ' + TBL_NOTI + ' WHERE MDN_LIST LIKE ?',
                                '%' + str(d) + '%'):
            key = tuple(str(row.get(c)) for c in _NOTI_COLUMNS)
            seen[key] = _normalize_noti(row)
    return sorted(seen.values(), key=lambda r: (r['WORK_ID'], r['PCF_NAME'], r['DNN'], r['S_NSSAI_SD'],
                                                r['OPEN_DATE']))


def _normalize_noti(row: dict) -> dict:
    out = {c: row.get(c) for c in _NOTI_COLUMNS}
    for c in ('OPEN_DATE', 'PACKAGE_ID', 'PCF_NAME', 'DNN', 'S_NSSAI_SD', 'MDN_LIST'):
        out[c] = '' if out[c] is None else str(out[c]).strip()
    for c in ('WORK_ID', 'S_NSSAI_SST', 'MDN_LIST_CNT'):
        out[c] = None if out[c] is None else int(out[c])
    out['MDNS'] = [m for m in out['MDN_LIST'].split(',') if m]
    return out


def sras_work_id(conn, package_id: str) -> int:
    """Current SESS_DETACH_WORK_ID in T_GLOBAL_VAL for the tele-center PACKAGE_ID."""
    rows = _pdb.db_rows(conn, 'SELECT VAR_VALUE FROM ' + TBL_GLOBAL + ' WHERE PACKAGE_ID = ? AND VAR_NAME = ?',
                        str(package_id), WORK_ID_VAR)
    if not rows:
        raise AssertionError('%s 에 PACKAGE_ID=%s, VAR_NAME=%s 행이 없습니다 — 없으면 PG 는 RD 에 0000·1000 '
                             '두 번 응답하고 처리하지 않습니다(tests/sras/SPEC.md)' % (TBL_GLOBAL, package_id, WORK_ID_VAR))
    value = str(rows[0]['VAR_VALUE']).strip()
    if not value.lstrip('-').isdigit():
        raise AssertionError('%s VAR_VALUE 가 숫자가 아닙니다: %r' % (WORK_ID_VAR, value))
    return int(value)


# ── NOTI assertions ───────────────────────────────────────────────

def sras_noti_mdns(rows: list) -> list:
    """Every MDN listed in the rows, in row order (duplicates kept)."""
    return [m for r in rows for m in r['MDNS']]


def sras_noti_should_be_empty(rows: list, what: str = '') -> None:
    """Fail when any NOTI row exists."""
    if rows:
        raise AssertionError('T_PCF_SESSION_NOTI 행이 없어야 합니다%s — %d행: %s'
                             % ((' (%s)' % what) if what else '', len(rows), _describe(rows)))


def sras_noti_row_count_should_be(rows: list, expected) -> None:
    """Fail unless exactly `expected` NOTI rows exist."""
    if len(rows) != int(expected):
        raise AssertionError('T_PCF_SESSION_NOTI 행 수 %d (기대 %s): %s' % (len(rows), expected, _describe(rows)))


def sras_noti_row_should_match(row: dict, mdns: list, pcf_name=None, dnn=None, sst=None, sd=None,
                               package_id=None) -> None:
    """Check one NOTI row: MDN set and count, OPEN_DATE format, and the given fields."""
    problems = []
    want = sorted(str(m) for m in mdns)
    got = sorted(row['MDNS'])
    if got != want:
        problems.append('MDN_LIST %s (기대 %s)' % (row['MDN_LIST'], ','.join(want)))
    if row['MDN_LIST_CNT'] != len(row['MDNS']):
        problems.append('MDN_LIST_CNT %s ≠ MDN_LIST 개수 %d' % (row['MDN_LIST_CNT'], len(row['MDNS'])))
    if not re.fullmatch(r'\d{17}', row['OPEN_DATE']):
        problems.append('OPEN_DATE %r 가 17자리 숫자(yyyymmddhhmmssSSS)가 아님' % row['OPEN_DATE'])
    checks = (('PCF_NAME', pcf_name), ('DNN', dnn), ('S_NSSAI_SD', sd), ('PACKAGE_ID', package_id))
    for col, value in checks:
        if value is not None and row[col] != str(value):
            problems.append('%s %r (기대 %s)' % (col, row[col], value))
    if sst is not None and row['S_NSSAI_SST'] != int(sst):
        problems.append('S_NSSAI_SST %s (기대 %s)' % (row['S_NSSAI_SST'], sst))
    if problems:
        raise AssertionError('T_PCF_SESSION_NOTI 행 불일치 — ' + ', '.join(problems) + ' / 행: ' + _describe([row]))


def sras_noti_should_share_work_id(rows: list, after) -> int:
    """All rows carry one WORK_ID and it is greater than `after` (the value read before the RD)."""
    if not rows:
        raise AssertionError('T_PCF_SESSION_NOTI 행이 없습니다 — WORK_ID 를 확인할 수 없습니다')
    ids = sorted({r['WORK_ID'] for r in rows})
    if len(ids) != 1:
        raise AssertionError('한 RD 의 NOTI 행 WORK_ID 가 서로 다릅니다: %s' % ids)
    if ids[0] <= int(after):
        raise AssertionError('NOTI WORK_ID %d 가 RD 전 값 %s 보다 크지 않습니다' % (ids[0], after))
    return ids[0]


def sras_noti_rows_should_be_equal(rows_1: list, rows_2: list) -> None:
    """The same NOTI rows exist in both DBs (all columns)."""
    a = [{c: r[c] for c in _NOTI_COLUMNS} for r in rows_1]
    b = [{c: r[c] for c in _NOTI_COLUMNS} for r in rows_2]
    if a != b:
        raise AssertionError('DB1/DB2 T_PCF_SESSION_NOTI 행이 다릅니다 — DB1: %s / DB2: %s'
                             % (_describe(rows_1), _describe(rows_2)))


def _describe(rows: list) -> str:
    return '; '.join('WORK_ID=%s PCF_NAME=%s DNN=%s SST=%s SD=%s CNT=%s MDN_LIST=%s'
                     % (r['WORK_ID'], r['PCF_NAME'], r['DNN'], r['S_NSSAI_SST'], r['S_NSSAI_SD'],
                        r['MDN_LIST_CNT'], r['MDN_LIST']) for r in rows) or '(없음)'


# ── NSA mode (MODE != 'SA'): T_SESSION_INFO + RBus 'D' noti ─────────
# CWork::Processing: FindSessionId(OPTION) → per session SendRBUS → history counts.
# Queries in CommonGOdbcDefine.hpp (FindSessionId - Option 1/2/3/A), ORDER BY MDN, APN.

TBL_LTE_SESSION = 'T_SESSION_INFO'
LTE_SESSION_DESCRIPTION = 'ROBOT-SRAS'
NSA_OPTIONS = ('1', '2', '3', 'A')
_NSA_APN_IMS = 'ims'
_NSA_APN_LTE = 'lte.sktelecom.com'
# Per OPTION: an APN the query selects, one it does not, and two selected APNs for one MDN (DUAL) if any.
_NSA_APNS = {
    '1': {'selected': _NSA_APN_IMS, 'excluded': _NSA_APN_LTE, 'dual': []},
    '2': {'selected': _NSA_APN_LTE, 'excluded': _NSA_APN_IMS, 'dual': []},
    '3': {'selected': _NSA_APN_IMS, 'excluded': 'internet', 'dual': [_NSA_APN_IMS, _NSA_APN_LTE]},
    'A': {'selected': _NSA_APN_IMS, 'excluded': 'sos', 'dual': [_NSA_APN_IMS, _NSA_APN_LTE]},
}


def _nsa_option(option) -> str:
    o = str(option or '').strip()[:1].upper()
    if o not in NSA_OPTIONS:
        raise ValueError('[SRAS] OPTION must be one of %s for the NSA path, got %r '
                         '(any other value selects nothing: FindSessionId returns 0)' % ('/'.join(NSA_OPTIONS), option))
    return o


def sras_nsa_option_selects(option, apn: str) -> bool:
    """Whether the OPTION query selects a session with this APN (1 ims, 2 lte%, 3 both, A all but sos)."""
    o, a = _nsa_option(option), str(apn)
    if o == '1':
        return a == 'ims'
    if o == '2':
        return a.startswith('lte')
    if o == '3':
        return a == 'ims' or a.startswith('lte')
    return a != 'sos'


def sras_nsa_apns(option) -> dict:
    """Test APNs for the OPTION: selected, excluded, dual (empty list when OPTION 1/2 cannot select two APNs)."""
    o = _nsa_option(option)
    v = _NSA_APNS[o]
    return {'option': o, 'selected': v['selected'], 'excluded': v['excluded'], 'dual': list(v['dual'])}


def sras_nsa_expected_hist(sessions) -> dict:
    """History counts PG writes for the sessions it found, following CWork::Processing.

    `sessions` holds (mdn, apn, sent) per selected session. They are put in PG's order
    (MIN, then APN). FOUND counts MDNs. A row with the same MIN as the row before but another
    APN counts as DUAL whether or not it was sent. A sent row counts as IMS when its APN contains
    'ims', otherwise LTE. Then IMS and LTE each lose the DUAL count, never below 0.
    """
    rows = sorted(((str(m), str(a), bool(s)) for m, a, s in sessions or []), key=lambda r: (r[0], r[1]))
    found = dual = ims = lte = 0
    prev_mdn = prev_apn = None
    for mdn, apn, sent in rows:
        if mdn != prev_mdn:
            found += 1
        elif apn != prev_apn:
            dual += 1
        if sent:
            if 'ims' in apn:
                ims += 1
            else:
                lte += 1
        prev_mdn, prev_apn = mdn, apn
    return {'found_min_cnt': found, 'ims_noti_cnt': max(ims - dual, 0),
            'lte_noti_cnt': max(lte - dual, 0), 'dual_noti_cnt': dual}


def _lte_session_insert_sql() -> str:
    import SadHelper as _sad                     # lazy: SadHelper imports this module
    sql = _sad.session_insert_sql()
    marker = "'" + _sad.SESSION_DESCRIPTION + "'"
    if sql.count(marker) != 1:
        raise RuntimeError('T_SESSION_INFO seed SQL changed: DESCRIPTION literal not found')
    return sql.replace(marker, "'" + LTE_SESSION_DESCRIPTION + "'")


def sras_seed_lte_session(conn, mdn: str, apn: str, destination_host: str, service_id: str, seq=1) -> str:
    """Insert one T_SESSION_INFO row for `mdn` (commit). Returns its SESSION_ID `<MIN>_SRAS<seq>`.

    Same row as the SAD seed (NAG T_SESSION_INFO seed values). A leftover row with that id is reused.
    """
    d = str(mdn)
    min_ = sras_mdn_to_min(d)
    session_id = '%s_SRAS%d' % (min_, int(seq))
    exists = _pdb.db_count(conn, 'SELECT COUNT(*) FROM ' + TBL_LTE_SESSION + ' WHERE SESSION_ID = ?', session_id)
    if exists:
        return session_id
    _pdb.db_execute(
        conn, _lte_session_insert_sql(),
        session_id, d, '82' + min_, '45005' + min_, str(apn),
        str(service_id), str(destination_host), d + '2001:0d88:131f:0000::/64', d + str(apn),
    )
    return session_id


def sras_delete_lte_sessions(conn, mdns: list) -> int:
    """Delete T_SESSION_INFO rows of the given test MDNs (commit). Returns rows deleted."""
    total = 0
    for d in mdns or []:
        total += max(_pdb.db_execute(conn, 'DELETE FROM ' + TBL_LTE_SESSION + ' WHERE MDN = ?', str(d)), 0)
    return total


def sras_delete_lte_by_prefix(conn, mdn_prefix: str) -> int:
    """Suite cleanup: every T_SESSION_INFO row whose MDN starts with the 7-digit test base (commit)."""
    p = str(mdn_prefix)
    if len(p) != 7 or not p.startswith('01') or not p.isdigit():
        raise ValueError('refusing to delete T_SESSION_INFO by prefix %r' % p)
    return max(_pdb.db_execute(conn, 'DELETE FROM ' + TBL_LTE_SESSION + ' WHERE MDN LIKE ?', p + '%'), 0)


def sras_log_should_contain(text: str, *needles) -> None:
    """Every needle occurs in the log text written after the mark."""
    missing = [n for n in needles if n not in (text or '')]
    if missing:
        raise AssertionError('SRAS 로그에 없음: %s\n--- 로그 끝 ---\n%s' % (missing, _log_tail(text)))


def sras_log_should_not_contain(text: str, *needles) -> None:
    """No needle occurs in the log text written after the mark."""
    found = [n for n in needles if n in (text or '')]
    if found:
        raise AssertionError('SRAS 로그에 있으면 안 됨: %s\n--- 로그 끝 ---\n%s' % (found, _log_tail(text)))


def sras_nsa_sends_should_succeed(text: str) -> None:
    """No RBus send failed after the mark. On failure, quote the CNotiODBCSender lines and name the usual cause."""
    failed = sras_log_lines_with(text, 'SendNew Failed')
    if not failed:
        return
    detail = sras_log_lines_with(text, 'RBus Noti Fail') + sras_log_lines_with(text, 'does Not Exist') + failed
    hint = ''
    if any('socket initial error' in line or 'ERR[Not Yet]' in line for line in detail):
        # 'Not Yet': the sender is still waiting to reconnect after an earlier failed connect.
        hint = (' — socket initial error / Not Yet: T_PCRF_CONN_LIST 주소의 RBus 브로커(nRBusMain)가 떠 있지 않습니다'
                ' (docs/shared/PG_INCIDENTS.md 2026-12-18)')
    elif any('does Not Exist' in line for line in detail):
        hint = ' — 송신 대상이 T_PCRF_CONN_LIST 에 없습니다(행을 넣었으면 SRAS201 재기동 필요)'
    raise AssertionError('RBus 노티 송신 실패%s\n%s' % (hint, '\n'.join(detail)))


def sras_log_lines_with(text: str, needle: str) -> list:
    """Log lines that contain the needle."""
    return [line for line in (text or '').splitlines() if needle in line]


def _log_tail(text: str, n: int = 40) -> str:
    lines = (text or '').splitlines()
    return '\n'.join(lines[-n:]) if lines else '(로그 없음)'


# ── PG log (history values go to the stat DB, not PDB) ────────────

_HIST_RE = re.compile(r'HIST INSERT SUCCESS\[([^\]]*)\]')
_HIST_FIELDS = ('package_id', 'write_date', 'write_time', 'station', 'msg_type', 'body_file_path',
                'session_create_time', 'result', 'req_min_list_cnt', 'found_min_cnt', 'duplicate_cnt',
                'ims_noti_cnt', 'lte_noti_cnt', 'dual_noti_cnt')
_MIN_LIST_RE = re.compile(r'SRAS MIN_LIST NAME \[([^\]]*)\]')


def sras_parse_hist_lines(text: str) -> list:
    """Parse every `HIST INSERT SUCCESS[...]` line (CSessionDetachMain::InsertHist, Vertica CSV order)."""
    out = []
    for m in _HIST_RE.finditer(text or ''):
        values = m.group(1).split(',')
        if len(values) < len(_HIST_FIELDS):
            continue
        item = dict(zip(_HIST_FIELDS, (v.strip() for v in values)))
        for k in ('req_min_list_cnt', 'found_min_cnt', 'duplicate_cnt', 'ims_noti_cnt', 'lte_noti_cnt',
                  'dual_noti_cnt'):
            item[k] = int(item[k])
        out.append(item)
    return out


def sras_parse_min_list_names(text: str) -> list:
    """Paths from `SRAS MIN_LIST NAME [...]` lines (the SRAS_MIN file requested from the stat daemon)."""
    return _MIN_LIST_RE.findall(text or '')


def sras_hist_should_match(hist: dict, **expected) -> None:
    """Compare history fields (e.g. result='0000', req_min_list_cnt=4)."""
    problems = []
    for key, value in expected.items():
        if key not in _HIST_FIELDS:
            raise ValueError('unknown history field: %s' % key)
        got = hist.get(key)
        same = (got == int(value)) if isinstance(got, int) else (str(got) == str(value))
        if not same:
            problems.append('%s=%r (기대 %s)' % (key, got, value))
    if problems:
        raise AssertionError('SRAS 이력(HIST) 불일치 — ' + ', '.join(problems) + ' / 이력: %s' % hist)


def _ssh():
    import SshHelper
    return SshHelper


def sras_log_mark(host: str, user: str, log_glob: str, key_file: str = '') -> dict:
    """Remember the newest SRAS log file and its line count before a request."""
    out = _ssh().run_remote_command(
        host, user, 'f=$(ls -t %s 2>/dev/null | head -1); [ -n "$f" ] || exit 3; echo "$f"; wc -l < "$f"' % log_glob,
        key_file=key_file, timeout=30)
    lines = out.splitlines()
    if len(lines) < 2 or not lines[1].strip().isdigit():
        raise AssertionError('SRAS 로그 위치를 확인하지 못했습니다(%s): %r' % (log_glob, out))
    return {'file': lines[0].strip(), 'lines': int(lines[1].strip()), 'glob': log_glob}


def sras_log_since(host: str, user: str, mark: dict, key_file: str = '') -> str:
    """Log text written after `mark` (also reads a newer file when the log rolled over at midnight)."""
    f, n, glob = mark['file'], int(mark['lines']), mark['glob']
    cmd = ('tail -n +%d "%s"; g=$(ls -t %s 2>/dev/null | head -1); '
           '[ -n "$g" ] && [ "$g" != "%s" ] && cat "$g"; true' % (n + 1, f, glob, f))
    return _ssh().run_remote_command(host, user, cmd, key_file=key_file, timeout=30)
