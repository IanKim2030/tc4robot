# SAD Specification

PG.SAD detaches sessions on an OAM command. Process `SAD201`
(`SADMain 01 000002 020804 1 SESSION SAD201`), source `DEV/Online/SAD`
(`CSADMain.cpp`, `CSADWork.cpp`, `CSADGDB.cpp`), RBUS sender `CNotiODBCSender`.

## Trigger and log

```
pfmCMD $PKGID 000002 020804 0 <code> D,<arg>
```

- Run as `${PG_SSH_USER}` on `${PG_HOST}`. A non-interactive SSH session does not read
  `.profile`, so `${SAD_CMD_PREFIX}` sources it first; the remote shell expands `$PKGID` (dev `01`).
- `DoCmd` strips the first character as actType and the comma, then dispatches by code.
  It always returns 0, so `pfmCMD` prints `command success!` in every case.
- Log: `/LOG/RT/SESSION.SAD201.01.*`. `DoCmd` writes `cmdType[<code>], actType[D], args [<arg>]` (INFO).

| Code | Function | Input | Target |
|---|---|---|---|
| 1002 | `DoWorkMin` | one MIN | T_SESSION_INFO, APN ≠ ims/sos → RBUS noti |
| 1003 | `DoWorkLocalMinList` | file in `[SAD] FILE_PATH` | T_SESSION_INFO, APN = ims → RBUS noti |
| 1004 | `DoWorkMinList` | file | T_SESSION_INFO, APN ≠ ims/sos → RBUS noti |
| 1005 | `DoWorkMinSessionSa` | one MIN | T_SMF_SESSION_INFO → T_PCF_SESSION_NOTI |
| 1006 | `DoWorkMinSessionListSa` | file | T_SMF_SESSION_INFO → T_PCF_SESSION_NOTI |

1002 to 1006 have TCs.

## 1002 — DoWorkMin

1. actType other than `D` → return without a log line of its own. MIN of 11 characters or more → `Invalid Argument[...]` (DEBUG).
2. `SelectSingleTargetSession`: `min2mdn(MIN)` and
   `SELECT SESSION_ID, APN, DESTINATION_HOST, SERVICE_ID FROM T_SESSION_INFO WHERE APN != 'ims' AND APN != 'sos' AND MDN = ?`
   (Goldilocks when `PCRF_SUPPORT` ≠ `Y`).
3. No row → `PDB MIN[<MIN>] target empty` (ERROR), no completion line.
4. Otherwise `Do-Work-D PDB MIN[<MIN>] target <N> sessions` (INFO), then per session:
   - `TokenizeDestinationHost(DESTINATION_HOST)`: 1 token → it, 2 tokens → the second
     (`mp01.PCF-ROBOT` → `PCF-ROBOT`), else `NOTI SENDER PCRF(PCF) NOTI FAIL [<host>]` (WARNING) and skip.
   - Body V2000: type `A`, SESSION_ID, MDN, APN, HostName = DESTINATION_HOST as stored.
   - `Send(<name>, SERVICE_ID, …)`, in this order:
     - name not in T_PCRF_CONN_LIST → `PCRF Name does Not Exist - <name>` (WARNING), returns 0;
     - SERVICE_ID not in the queue mapping → `ServiceID does Not Exist - <id>/<n>`;
     - PRI_VER contains neither `V2000` nor `V1000` → `Noti Data Version mismatch [A : <ver>] …` (ERROR);
     - otherwise connect (primary, then secondary) and write; success → `##RBus Noti Success(A) …` (DEBUG).
   - Success when `Send` > 0 → `rbus noti to:<name> mdn:<MDN> dhost:<host> apn:<APN>` (DEBUG).
5. `Single JOB Normal finished - PDB <MIN> [<total> / <succ>]` (INFO). No T_SAD_HIST row for 1002.

| TC | Session | Assertion |
|---|---|---|
| 001 | `mp01.PCF-ROBOT`, APN lte | `target 1 sessions`, `[1 / 1]`, receiver gets bytes with MDN and SESSION_ID |
| 002 | none | `target empty`, no completion line, no bytes with the MDN |
| 003 | `mp01.PCF-NOTEXIST` | `PCRF Name does Not Exist - PCF-NOTEXIST`, `[1 / 0]` |
| 004 | `mp01.PCF-ROBOT-VX` (PRI_VER `V9999`) | `Noti Data Version mismatch [A : V9999]`, `[1 / 0]` |

## 1003 — DoWorkLocalMinList

1. actType other than `D` → return. The argument is the file name; the file is `[SAD] FILE_PATH/<name>`
   (dev 141: `/PG/SAD`, read by the suite as `SAD_FILE_PATH`).
2. `fopen` fails → `Can't open File [<path>]` (ERROR), no completion line, no HIST.
3. No RBUS connection (`GetConnRbusCnt() <= 0`) → `Rbus Connection Count is 0` (ERROR), no HIST. Not reproducible on dev; no TC.
4. Per line (`fgets`, buffer 5120 + 1): `Session Detach LOOP COUNT [n]` (DEBUG); the text before the first
   whitespace is the MIN. No length check and no blank-line check — a blank line is looked up as MIN `''`.
   A line longer than 5120 characters is read as several lines. The `Token size overflow` check can never fire.
5. `LocalDetachMin`: `min2mdn(MIN)` and
   `SELECT … FROM T_SESSION_INFO WHERE APN = 'ims' AND MDN = ?` (`SelectSingleImsTargetSession`).
   - No row → `[Goldilocks] PDB(<MIN>) DB MIN target empty` (ERROR; the format arguments are swapped, so the MIN is inside `PDB()`).
   - Otherwise `LTE IMS Detach MIN[<MIN>] target <N> sessions` (INFO), the same per-session Send as 1002,
     then `Single JOB Normal finished - PDB <MIN> [<N> / <succ>]` (INFO).
   - A MIN counts as Success when at least one send succeeded.
6. Every `LIMIT_CNT` lines (141: 1000; source default 700) → `Session Detach Wait [CNT : …, TIME : …]` (DEBUG) and `WAIT_TIME` ms sleep
   (141: 0). There is no upper limit on the number of MINs.
7. End: Total = lines read, Success = MINs with a successful send.
   - Total 0 or Success 0 → `DoWorkMinList Fail! PDB [Total : T / Success : S]` (ERROR).
   - Otherwise → `DoWorkMinList Normal Finished! PDB [Total : T / Success : S]` (INFO). The function name in the text is the 1004 one.
   - Both call `InsertHist`: T_SAD_HIST row and `HIST UPDATE SQL[<PKG>,<PROC>,<CCYYMMDD>,<hhmmss>,D,<file>,T,S]` (DEBUG).
     The suite judges HIST from this DEBUG line, not from the table.

| TC | File / sessions | Assertion |
|---|---|---|
| 005 | 1 MIN, ims ×1 | `target 1 sessions`, `[1 / 1]`, `Normal Finished! [Total : 1 / Success : 1]`, HIST `,D,<file>,1,1]` |
| 006 | 3 MINs, ims ×1 each | each `[1 / 1]`, `[Total : 3 / Success : 3]` |
| 007 | 1 MIN, ims + lte + sos | `target 1 sessions` (ims only), `[Total : 1 / Success : 1]` |
| 008 | 1 MIN, lte + sos | `PDB(<MIN>) DB MIN target empty`, `Fail! [Total : 1 / Success : 0]`, HIST 1,0 |
| 009 | 3 MINs, the middle one without a session | middle `target empty`, `[Total : 3 / Success : 2]` |
| 010 | 2 MINs: `mp01.PCF-ROBOT`, `mp01.PCF-NOTEXIST` | `PCRF Name does Not Exist - PCF-NOTEXIST`, second `[1 / 0]`, `[Total : 2 / Success : 1]` |
| 011 | file removed first | `Can't open File [<FILE_PATH>/<file>]`, no `DoWorkMinList`, no HIST |
| 012 | empty file | `Fail! [Total : 0 / Success : 0]`, HIST 0,0 |
| 013 | [known-issue] 1 MIN + blank line | `PDB() DB MIN target empty`, `[Total : 2 / Success : 1]` |
| 014 | 1 MIN, ims `mp01.PCF-ROBOT-VX` | `Noti Data Version mismatch [A : V9999]`, `[1 / 0]`, `Fail! [Total : 1 / Success : 0]` |

## 1004 — DoWorkMinList

Same file handling as 1003 (path, first token per line, no blank-line or length check, `LIMIT_CNT`/`WAIT_TIME`,
completion line and HIST), with these differences:

1. On entry it logs `DoWorkMinList` (ERROR) before anything else, so the suite waits for `PDB [Total : ` instead.
2. No RBUS connection → returns without any log line. Not reproducible on dev; no TC.
3. Each MIN goes to `DetachMin`, the 1002 path: APN ≠ ims/sos, log `Do-Work-D PDB MIN[<MIN>] target <N> sessions`,
   `PDB MIN[<MIN>] target empty`, `Single JOB Normal finished - PDB <MIN> [<N> / <succ>]`.
   A blank line logs `PDB MIN[] target empty`.
4. The MIN is copied into an 11 + 1 byte buffer with `strncpy(min, line, 12)` and no length check (1002 rejects 11+ characters).
   A line of 12 or more characters leaves the buffer without a terminator — undefined behaviour, so there is no TC for it.
5. `Session Detach LOOP COUNT` and `Session Detach Wait` are INFO here (DEBUG in 1003); the read buffer is 5120 bytes.

| TC | File / sessions | Assertion |
|---|---|---|
| 015 | 1 MIN, lte ×1 | `Do-Work-D PDB MIN[..] target 1 sessions`, `[1 / 1]`, `Normal Finished! [Total : 1 / Success : 1]`, HIST 1,1 |
| 016 | 3 MINs, lte ×1 each | each `[1 / 1]`, `[Total : 3 / Success : 3]` |
| 017 | 1 MIN, ims + lte + sos | `target 1 sessions` (lte only), `[Total : 1 / Success : 1]` |
| 018 | 1 MIN, ims + sos | `PDB MIN[<MIN>] target empty`, `Fail! [Total : 1 / Success : 0]`, HIST 1,0 |
| 019 | 3 MINs, the middle one without a session | middle `target empty`, `[Total : 3 / Success : 2]` |
| 020 | 2 MINs: `mp01.PCF-ROBOT`, `mp01.PCF-NOTEXIST` | `PCRF Name does Not Exist - PCF-NOTEXIST`, second `[1 / 0]`, `[Total : 2 / Success : 1]` |
| 021 | file removed first | `Can't open File [<FILE_PATH>/<file>]`, no `PDB [Total :`, no HIST |
| 022 | empty file | `Fail! [Total : 0 / Success : 0]`, HIST 0,0 |
| 023 | [known-issue] 1 MIN + blank line | `PDB MIN[] target empty`, `[Total : 2 / Success : 1]` |
| 024 | 1 MIN, lte `mp01.PCF-ROBOT-VX` | `Noti Data Version mismatch [A : V9999]`, `[1 / 0]`, `Fail! [Total : 1 / Success : 0]` |

## 1005 — DoWorkMinSessionSa

5G sessions. No RBUS noti and no HIST: the result is T_PCF_SESSION_NOTI rows.

1. actType other than `D` → `>>>> DoWorkMinSessionSa unknow Action Type [<c>]` (ERROR), return.
2. Argument of 11 characters or more → `>>>> Invalid Argument[<arg>]` (ERROR), return.
3. `GetSessionDetachWorkId`: `SELECT VAR_VALUE FROM T_GLOBAL_VAL WHERE PACKAGE_ID = <tele-center> AND VAR_NAME = 'SESS_DETACH_WORK_ID'`,
   +1, `UPDATE` — before the session lookup, so it rises even when no session is found.
   The tele-center id comes from the PKG_ID as in SRAS (`< 11` → `01`, `< 51` → `11`, `< 61` → `51`, else `61`).
4. `min2mdn(MIN)` and
   `SELECT DISTINCT NODE_ID, DNN, S_NSSAI_SST, NVL(S_NSSAI_SD, 'NODATA') FROM T_SMF_SESSION_INFO WHERE MDN = ? AND (<DNN condition>) ORDER BY NODE_ID`.
   - The DNN condition is built once at startup from `[SAD] DNN` (default `ims`):
     `DNN = 'a' OR DNN = 'b' …`, logged as `Select SMF Session Info DNN Condition [...]`. Changing `[SAD] DNN` needs a SAD201 restart.
     dev 141: `ims,200,e2enotest.skt.com,5g.sktelecom.com`.
   - Each row → `Fetch Data [Node-ID: ..] [DNN: ..] [MDN: ..] [SST: ..] [SD: ..]` (DEBUG). `NODATA` becomes an empty SD.
5. Rows are kept in an `unordered_multimap` keyed by NODE_ID and grouped by **NODE_ID and DNN only**. Each group →
   one T_PCF_SESSION_NOTI row: OPEN_DATE (`yyyymmddhhmmssSSS`), PACKAGE_ID = PKG_ID, PCF_NAME = NODE_ID, WORK_ID, DNN, SST, SD,
   MDN_LIST_CNT, MDN_LIST. Goldilocks always; Altibase too when `[COMMON] ALTIBASE_USE=Y`.
   Two sessions with the same NODE_ID and DNN but different S-NSSAI end up in one row with the MDN twice (`<MDN>,<MDN>`, CNT 2).
6. No row → `Select SMF Seseeion Not Found Min SMF Session MIN[<MIN>] MDN[<MDN>] …` (DEBUG), Fail 1.
7. Always: `Min Session Normal Finished! PDB [Total : 1 / Success : S / Fail : F / MDN INSERT(Altibase) : A / MDN INSERT(Goldilocks): G]` (INFO),
   G = MDNs written to Goldilocks noti rows. The line has no MIN, so the suite reads only the log after its own command.
8. A DB error on the session select or on the WORK_ID returns before the completion line. Not reproducible on dev; no TC.

| TC | Sessions / input | Assertion |
|---|---|---|
| 025 | first `[SAD] DNN`, ×1 | `[1 / 1 / 0 / … Goldilocks: 1]`; 1 noti row (PCF_NAME = NODE_ID, DNN, SST, SD, CNT 1, MDN_LIST = MDN, PACKAGE_ID); WORK_ID = before + 1 = T_GLOBAL_VAL |
| 026 | same NODE_ID, first and last `[SAD] DNN` | 2 rows, one per DNN, `Goldilocks: 2` |
| 027 | same DNN, NODE_ID ×2 | 2 rows, one per NODE_ID, `Goldilocks: 2` |
| 028 | `internet` only (not in `[SAD] DNN`) | `Not Found`, `[1 / 0 / 1 / … Goldilocks: 0]`, no row |
| 029 | configured DNN + `internet` | 1 row (configured DNN), `Goldilocks: 1` |
| 030 | none | `Not Found`, no row, WORK_ID still +1 |
| 031 | S_NSSAI_SD NULL | 1 row, S_NSSAI_SD empty |
| 032 | [known-issue] same NODE_ID and DNN, SST/SD differ | 1 row, CNT 2, MDN_LIST `<MDN>,<MDN>`, `Goldilocks: 2` |
| 033 | 11-digit argument | `Invalid Argument[<arg>]`, no completion line, WORK_ID unchanged |
| 034 | actType `X` | `unknow Action Type [X]`, no completion line, WORK_ID unchanged |

## 1006 — DoWorkMinSessionListSa

1005 over a list file in `[SAD] FILE_PATH`. Result: T_PCF_SESSION_NOTI rows and a HIST line; no RBUS noti.

1. actType other than `D` → `>>>> DoWorkMinSessionListSa unknow Action Type [<c>]` (ERROR), return. WORK_ID unchanged.
2. `GetSessionDetachWorkId` (+1) **before** the file is opened, so it rises even when the file is missing.
3. File missing → `>>>> Can't open File [<FILE_PATH>/<file>]` (ERROR), return: no completion line, no HIST.
4. Each line counts in Total; the MIN is the text up to the first whitespace. A blank line is one entry that is not found.
   The lines are sorted and deduplicated: `**** MIN LIST Total List Count[T] Duplication Count[D]` (INFO). Duplicates count as Fail.
5. Each unique MIN: the 1005 select (`[SAD] DNN` condition). No row → `Select SMF Seseeion Not Found Min SMF Session MIN[..] MDN[..]` (DEBUG), Fail +1.
   An 11-digit line is looked up as `0` + its first 10 digits (`MIN[10900744400] MDN[01090074440]`).
6. The sessions of all MINs are grouped by NODE_ID and DNN: one row per group with every MDN in MDN_LIST, one WORK_ID for the file.
   MDN_LIST (`LEN_MDNLIST` 1200) takes `<MDN>,` while the length stays under 1200 − 11, i.e. 100 MDNs; the 101st starts a new row.
   No session at all → `**** SMF Seseeion Not Found Min List SMF Session` (INFO).
7. Always: `Min List Session Normal Finished! PDB [Total : T / Success : S / Fail : F / MDN INSERT(Altibase) : A / MDN INSERT(Goldilocks) : G]`
   (INFO; unlike 1005 there is a space before the colon after `Goldilocks`), S = T − F, then DEBUG `HIST UPDATE SQL[…,D,<file>,T,S]`.
8. The reference source does not reset the end-of-MIN index (`nindex`) per line, which would make a line shorter than the one before
   keep its newline. SAD201 on 141 does not behave that way: a 10-digit MIN after an 11-digit line is found and written (TC-SAD-044).
   The deployed binary's log line numbers also differ from the reference source.
9. Not tested: several MINs of one NODE_ID with mixed DNNs (the grouping walks a multimap in storage order, so rows may split further
   than one per NODE_ID and DNN), and DB errors (not reproducible on dev).

| TC | File / sessions | Assertion |
|---|---|---|
| 035 | 1 MIN, configured DNN | `Duplication Count[0]`, `[1 / 1 / 0 / … Goldilocks : 1]`, HIST `1,1`, 1 row, WORK_ID = before + 1 = T_GLOBAL_VAL |
| 036 | 3 MINs, same NODE_ID and DNN | 1 row, MDN_LIST of 3, CNT 3, `Goldilocks : 3` |
| 037 | 2 MINs, NODE_ID differs | 2 rows, same WORK_ID |
| 038 | A, A, B | `Duplication Count[1]`, `[3 / 2 / 1 / … 2]`, 1 row MDN_LIST A,B |
| 039 | A, B (no session), C | B `Not Found`, `[3 / 2 / 1 / … 2]`, 1 row MDN_LIST A,C |
| 040 | 1 MIN, `internet` session only | `Not Found`, `Not Found Min List`, `[1 / 0 / 1 / … 0]`, HIST `1,0`, no row |
| 041 | no file | `Can't open File`, no completion line or HIST, WORK_ID +1 |
| 042 | empty file | `Total List Count[0]`, `Not Found Min List`, `[0 / 0 / 0 / … 0]`, HIST `0,0` |
| 043 | [known-issue] MIN + blank line | `[2 / 1 / 1 / … 1]`, HIST `2,1`, 1 row |
| 044 | 11-digit line, then a 10-digit MIN with a session | 11-digit `Not Found`, `[2 / 1 / 1 / … 1]`, 1 row for the 10-digit MIN |
| 045 | actType `X` | `unknow Action Type [X]`, no completion line or HIST, WORK_ID unchanged |
| 046 | 101 MINs (`${SAD_1006_MIN_FIRST}` + 500 …), same NODE_ID and DNN | 2 rows, CNT 100 and 1, together all 101 MDNs, `Goldilocks : 101` |

## Test data

- 1002: MIN `${SAD_MIN_FIRST}` + TC number × 10 (dev MIN `1090070010`…; MDN = `0` + MIN).
- 1003: MIN `${SAD_1003_MIN_FIRST}` + TC number × 10 + index 0–9 (dev `1090071050`…).
- 1004: MIN `${SAD_1004_MIN_FIRST}` + TC number × 10 + index 0–9 (dev `1090072150`…).
- 1005: MIN `${SAD_1005_MIN_FIRST}` + TC number × 10 + index 0–9 (dev `1090073250`…). `Seed SAD SMF Session` inserts the
  same T_SMF_SESSION_INFO row as the SRAS suite (`SrasHelper.sras_seed_session`, SM_POLICY_ID `<MDN>-<PDU>-ROBOTSRAS`), DNN from `[SAD] DNN`.
- 1006: MIN `${SAD_1006_MIN_FIRST}` + TC number × 10 + index 0–9 (dev `1090074350`…); TC-SAD-046 uses
  `${SAD_1006_MIN_FIRST}` + `${SAD_1006_BULK_OFFSET}` (500) and the next 100 (dev `1090074500`–`1090074600`).
- 1003/1004/1006 list file `${SAD_FILE_PATH}/ROBOT_SAD_<TC 3 digits>.DAT`, written over SSH as `${PG_SSH_USER}`
  (`printf` per line) and removed in Test Teardown.
- `Seed SAD Session` copies the NAG T_SESSION_INFO seed row and binds SESSION_ID (`<MIN>_SAD<n>`),
  MDN, MSISDN, IMSI, APN, SERVICE_ID (`000001`), DESTINATION_HOST, BIND, LOOKUP; DESCRIPTION is `ROBOT-SAD`.
- Test Teardown deletes the TC's MDNs and list file; Suite Setup/Teardown delete MDN `01090070000`–`01090070500`,
  `01090071000`–`01090071999` and `01090072000`–`01090072999`; for 1005 and 1006, T_SMF_SESSION_INFO `01090073%` and `01090074%` and the
  T_PCF_SESSION_NOTI rows whose MDN_LIST contains them. Each 1005 or 1006 run raises T_GLOBAL_VAL `SESS_DETACH_WORK_ID` by 1 (PG's own update, not reverted).

## Prerequisites

Checked by the suite: `PCRF_SUPPORT` ≠ `Y`, every test MIN range, a non-empty `[SAD] DNN` without `${SAD_DNN_OUT}`, `PG_SSH_USER`, `SAD_LOG`.
1003/1004/1006 TCs fail when `[SAD] FILE_PATH` is unknown.

Not checked by the suite — prepare before a live run:

1. T_PCRF_CONN_LIST rows `PCF-ROBOT` (V2000, tool host:8886) and `PCF-ROBOT-VX` (V9999) from
   `config/db_seed/dev.sql`, then **restart SAD201** (it reads the connection list and queue mapping only at startup):
   as `${PG_SSH_USER}` on the PG host, `stopMP -p SAD201` then `startMP -p SAD201`
   (over non-interactive SSH, source `$HOME/.profile` first). Restart only SAD201 — not `stopMP app`.
2. SERVICE_ID `000001` exists in the RBUS queue mapping, else every send fails with `ServiceID does Not Exist`.
3. `${PG_SSH_USER}` can write to `[SAD] FILE_PATH`.
4. Port 8886 on the tool host is free and reachable from the PG host.

## RBUS on dev

- `PCF-ROBOT` (142:8886) is an RBUS broker (user pg), not a plain receiver. It is started by hand on 142:
  `cd /PG/RBUS/CFG; /PG/RBUS/BIN/nRBusMain 02 000002 020501 1 PG_COMM RB01 02 &` (2026-12-18).
  If it is down, every send fails with `ERR[socket initial error!]` and `[1 / 0]`
  ([PG_INCIDENTS 2026-12-18](../../docs/shared/PG_INCIDENTS.md)). The suite receiver cannot replace it:
  the RBUS client waits for a broker reply and fails with `ERR[socket receive error!]`.
  SAD201 keeps a connection to it and writes into queue `RBusCommQ1_PG`
  (`##RBus Noti Success(A) TARGET_NAME[PCF-ROBOT / A] TARGET_IP[192.168.15.142] QUEUE[RBusCommQ1_PG] VER[V2000] SIZE[268]`).
- The suite's own receiver (`SAD_RBUS_RECEIVER`) is therefore off by default; results are judged from the SAD201 log.
  `[1 / 1]` proves the write to the broker, not delivery to a consumer.
- `TokenizeDestinationHost` is outside the SAD source tree; `mp01.PCF-ROBOT` → `PCF-ROBOT` was confirmed in the 141 log.

## Live results

2026-12-12, 142 → 141: 001–004 PASS after seeding `PCF-ROBOT-VX` and restarting SAD201
(`Noti Data Version mismatch [A : V9999] [New: V2000 / Old: V2000 ]`, `[1 / 0]`).

2026-12-12, 142 → 141: 001–014 PASS (14/14). 1003 log as asserted, e.g.
`[Goldilocks] PDB() DB MIN target empty` / `DoWorkMinList Normal Finished! PDB [Total : 2 / Success : 1]` /
`HIST UPDATE SQL[01,020804,20261212,085215,D,ROBOT_SAD_013.DAT,2,1]` for TC-SAD-013. SAD201 kept running after the blank line;
no `ROBOT_SAD_*` file was left in `/PG/SAD`. This run used the earlier 1003 range `1090070501`–`1090071000`
(MINs `1090070551`–`1090070641`); the range is now `1090071000`–`1090071999`.

2026-12-12, 142 → 141: 001–024 PASS (24/24) with the current ranges (1003 `1090071000`–, 1004 `1090072000`–).
1004 log as asserted, e.g. `PDB MIN[] target empty` / `DoWorkMinList Normal Finished! PDB [Total : 2 / Success : 1]` /
`HIST UPDATE SQL[01,020804,20261212,090851,D,ROBOT_SAD_023.DAT,2,1]` for TC-SAD-023. SAD201 kept running; no list file was left.

2026-12-12, 142 → 141: 001–034 PASS (34/34). 141 has `[SAD] DNN=ims,200,e2enotest.skt.com,5g.sktelecom.com` and
`ALTIBASE_USE=Y`, so every 1005 noti also went to Altibase (`MDN INSERT(Altibase) : 1` / `2`). 142 has no `PDB_CONNSTR_2`:
the Altibase T_PCF_SESSION_NOTI rows of MDN `01090073xxx` from these runs were not deleted (the suite warns at Suite Setup).

2026-12-12, 142 → 141: 001–046 run; 45 PASS, TC-SAD-044 FAIL as first written (it expected the `nindex` known issue:
`[2 / 0 / 2]`). The log showed `Not Found Min SMF Session MIN[10900744400] MDN[01090074440]`, `Fetch Data … [MDN: 01090074441]` and
`Min List Session Normal Finished! PDB [Total : 2 / Success : 1 / Fail : 1 / MDN INSERT(Altibase) : 1 / MDN INSERT(Goldilocks) : 1]`,
so 044 was rewritten to assert that behaviour and passed on rerun. TC-SAD-046 confirmed the 100 + 1 split. As with 1005, the Altibase
noti rows of MDN `01090074xxx` were not deleted.
