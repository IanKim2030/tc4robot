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

1002, 1003 and 1004 have TCs so far.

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

## Test data

- 1002: MIN `${SAD_MIN_FIRST}` + TC number × 10 (dev MIN `1090070010`…; MDN = `0` + MIN).
- 1003: MIN `${SAD_1003_MIN_FIRST}` + TC number × 10 + index 0–9 (dev `1090071050`…).
- 1004: MIN `${SAD_1004_MIN_FIRST}` + TC number × 10 + index 0–9 (dev `1090072150`…).
- 1003/1004 list file `${SAD_FILE_PATH}/ROBOT_SAD_<TC 3 digits>.DAT`, written over SSH as `${PG_SSH_USER}`
  (`printf` per line) and removed in Test Teardown.
- `Seed SAD Session` copies the NAG T_SESSION_INFO seed row and binds SESSION_ID (`<MIN>_SAD<n>`),
  MDN, MSISDN, IMSI, APN, SERVICE_ID (`000001`), DESTINATION_HOST, BIND, LOOKUP; DESCRIPTION is `ROBOT-SAD`.
- Test Teardown deletes the TC's MDNs and list file; Suite Setup/Teardown delete MDN `01090070000`–`01090070500`,
  `01090071000`–`01090071999` and `01090072000`–`01090072999`.

## Prerequisites

Checked by the suite: `PCRF_SUPPORT` ≠ `Y`, both test MIN ranges, `PG_SSH_USER`, `SAD_LOG`.
1003/1004 TCs fail when `[SAD] FILE_PATH` is unknown.

Not checked by the suite — prepare before a live run:

1. T_PCRF_CONN_LIST rows `PCF-ROBOT` (V2000, tool host:8886) and `PCF-ROBOT-VX` (V9999) from
   `config/db_seed/dev.sql`, then **restart SAD201** (it reads the connection list and queue mapping only at startup):
   as `${PG_SSH_USER}` on the PG host, `stopMP -p SAD201` then `startMP -p SAD201`
   (over non-interactive SSH, source `$HOME/.profile` first). Restart only SAD201 — not `stopMP app`.
2. SERVICE_ID `000001` exists in the RBUS queue mapping, else every send fails with `ServiceID does Not Exist`.
3. `${PG_SSH_USER}` can write to `[SAD] FILE_PATH`.
4. Port 8886 on the tool host is free and reachable from the PG host.

## RBUS on dev

- `PCF-ROBOT` (142:8886) is an RBUS broker, `nRBusMain 01 000002 020501 1 PG_COMM RB01 01` (user pg), not a plain receiver.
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
