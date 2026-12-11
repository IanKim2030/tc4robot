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

Only 1002 has TCs so far.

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

## Test data

- MIN `${SAD_MIN_FIRST}` + TC number × 10 (dev MIN `1090070010`…; MDN = `0` + MIN).
- `Seed SAD Session` copies the NAG T_SESSION_INFO seed row and binds SESSION_ID (`<MIN>_SAD<n>`),
  MDN, MSISDN, IMSI, APN, SERVICE_ID (`000001`), DESTINATION_HOST, BIND, LOOKUP; DESCRIPTION is `ROBOT-SAD`.
- Test Teardown deletes the TC's MDNs; Suite Setup/Teardown delete MDN `01090070000`–`01090070500`.

## Prerequisites

Checked by the suite: `PCRF_SUPPORT` ≠ `Y`, test MIN range, `PG_SSH_USER`, `SAD_LOG`.

Not checked by the suite — prepare before a live run:

1. T_PCRF_CONN_LIST rows `PCF-ROBOT` (V2000, tool host:8886) and `PCF-ROBOT-VX` (V9999) from
   `config/db_seed/dev.sql`, then **restart SAD201** (it reads the connection list and queue mapping only at startup):
   as `${PG_SSH_USER}` on the PG host, `stopMP -p SAD201` then `startMP -p SAD201`
   (over non-interactive SSH, source `$HOME/.profile` first). Restart only SAD201 — not `stopMP app`.
2. SERVICE_ID `000001` exists in the RBUS queue mapping, else every send fails with `ServiceID does Not Exist`.
3. Port 8886 on the tool host is free and reachable from the PG host.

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
