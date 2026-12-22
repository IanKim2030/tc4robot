# SRAS (Session Detach) — Specification

The tool plays the **SRAS/NMC client**. PG.SRAS (`rtSrasMain`, process `SRAS201`) is a TCP
server that accepts one client. SRAS sends a list of MINs (RD, session detach request);
PG finds their sessions and writes a detach request for the PCF. Health check is HR/HA.

Sources:

- Interface spec `PG-NMC-SRAS_연동규격서_V1.2_20150331` (message layout, result codes, connection).
- PG source `Online/SRAS/SessionDetach.V1.7`: `CSessionDetachMain.cpp` (main loop, config, history),
  `CWork.cpp` (parser, SA/NSA processing), `CSock.cpp` (receive/send), `CSessionDetachGLDB.cpp`
  (Goldilocks), `CSessionDetachDB.cpp` (Altibase), `Def.hpp`; `NumberConverter.cpp` (MIN→MDN).
- Behaviour not in the spec (SA processing, WORK_ID, history) follows the source. Read 2026-12-02.

## Scope

| In scope | Out of scope (reason) |
|---|---|
| HR → HA | RS / RC / RL — PG answers `1003` (not implemented) |
| RD: response, GROUP_ID check, WORK_ID, session lookup, NOTI rows, grouping, parser limits, history values | Receiving the NSA RBus noti — judged from the SRAS201 log ([NSA mode](#nsa-mode-mode--sa)) |
| NSA (LTE) mode: session lookup by OPTION, RBus send result, history counts (TC-024–032) | |
| | Idle-timeout disconnect, reconnect — only HR→HA is required |
| | T_SRAS_STT (per-minute stats in the stat DB), OAM commands |

## Connection

| Item | Value (dev, 141) | Notes |
|---|---|---|
| Server | PG `${SRAS_PG_HOST}` (= `${PG_HOST}`) | `[SRAS] SRAS_PORT` = 6200 |
| Clients | one | While a client is connected PG does not accept another |
| Idle timeout | `[SRAS] HEALTH_CHECK_TIME` = 30 s | Any received message resets it; PG closes silently after it |
| Keepalive | tool sends HR every `${SRAS_KEEPALIVE_INTERVAL}` (10 s) | Background thread; PG never sends HR itself |
| GROUP_ID | `SS` when PG's PKG_ID starts with 0/1, `DS` for 5/6 | Suite Setup takes it from the first HA header |

The `.RUN` mechanism does not manage SRAS201 on dev (`/PG/BIN/PDB_RUN` has no `SRAS201.RUN`),
so the suite does not touch one.

## Wire Format

Header, 17 bytes, every field NUL-terminated (`CSock.cpp`, `Def.hpp`):

| Field | Size | Content |
|---|---|---|
| GROUP_ID | 3 | `SS` / `DS` + NUL |
| MSG_TYPE | 3 | `HR` `HA` `RD` … + NUL |
| BODY_SIZE | 11 | 10-digit zero-padded decimal + NUL — body length |

| Message | Body | Reply |
|---|---|---|
| HR | none (`BODY_SIZE` 0) | `HA`, `BODY_SIZE` 0 |
| RD | `COUNT(5 digits),MIN,MIN,...` — e.g. `00002,1090060001,1090060002`; no NUL | `RD`, `BODY_SIZE` 5, RESULT `0000\0` (or `1002\0`) |

| RESULT | Meaning | Note |
|---|---|---|
| `0000` | success | Spec writes `0` |
| `1000` | no session | Not returned for RD (RD is answered before processing) |
| `1001` | receive timeout | No code path returns it |
| `1002` | GROUP_ID error | |
| `1003` | MSG_TYPE error / not supported | RS, RC, RL, unknown types |
| `1004` | internal error | Not returned for RD |

### PG receive quirks

- PG reads the header with one `recv(17, MSG_DONTWAIT)`, waits 1 ms, then reads the body with
  one `recv(BODY_SIZE, MSG_DONTWAIT)`. A short read closes the connection. The tool therefore
  sends header and body with a single `sendall`. Large bodies (999–1000 MINs ≈ 11 KB) can still
  arrive split; TC-017/018/023 may then fail with a disconnect rather than a wrong result.
- A body shorter than 5 bytes underflows `strlen(body) - 5` in the parser and can kill the
  process. The tool never sends one.
- `ST_REQUEST_MSG.szBody` is 12012 bytes but PG accepts `BODY_SIZE` up to 12120. The tool
  refuses bodies above 12012.
- PG answers RD **before** processing it, and handles one message at a time. After reading the
  RD reply, the next HA proves the RD has been processed. `Wait SRAS Processed` sends HR and
  waits for that HA (no sleep).

## PG Configuration (read at startup)

Resolved by `Resolve SRAS Settings` from `PG_V2.cfg` through `config/remote_settings.json`
(CLI > environment file > PG cfg > default). The suite never edits PG configuration.

| Key | Variable | dev | Effect |
|---|---|---|---|
| `[SRAS] SRAS_PORT` | `SRAS_PORT` | 6200 | Port |
| `[SRAS] HEALTH_CHECK_TIME` | `SRAS_HEALTH_CHECK_TIME` | 30 | Idle timeout (s) |
| `[SRAS] MODE` | `SRAS_MODE` | `LTE` (2026-12-22; was `SA`) | Exactly `SA` → SA path; anything else (`LTE`, `NSA`, absent) → NSA path |
| `[SRAS] OPTION` | `SRAS_OPTION` | `1` | NSA APN filter: 1 `ims`, 2 `lte%`, 3 both, A all but `sos`; any other value → nothing looked up (default `Fail`) |
| `[SRAS] DNN` | `SRAS_DNN_CFG` | `ims,5g.sktelecom.com,200` | SA: only these DNNs are detached |
| `[SRAS] SRAS_HIST_PATH` | `SRAS_HIST_PATH` | default `/PG/SRAS_HIST` | Prefix of the SRAS_MIN file name |
| `[COMMON] PCRF_SUPPORT` | `SRAS_PCRF_SUPPORT` | `N` | **Lookup DB**: N → Goldilocks, Y → Altibase. NSA noti: N → V2000, Y → V1000 |
| `[COMMON] ALTIBASE_USE` | `SRAS_ALTIBASE_USE` | `Y` | NOTI INSERT also into Altibase (Goldilocks always) |

`[SRAS] OPTION` is used only by the NSA path. `TGT_PCFNAME_LIST`, `S_NSSAI_SST/SD` are not used by the
current SA path (`ProcessSessDetach4Sa_Session`).

DB use on dev: session lookup and WORK_ID in **Goldilocks** (`PDB_CONNSTR`, DB1); NOTI rows in
**Goldilocks and Altibase** (`PDB_CONNSTR_2`, DB2, optional — no TC checks it; the dual-INSERT TC was removed because dev has no DB2, the suite only cleans DB2 NOTI rows).
The suite picks the TCs by `MODE`: tag `sa` runs only when `MODE=SA`, tag `nsa` only otherwise,
untagged TCs (001–003, 020) in both. Test Setup skips the others.
`Check SRAS Prerequisites` stops the suite when `PCRF_SUPPORT=Y` or the keepalive interval is not below
the idle timeout; in SA mode also when the cfg DNN list lacks the seeding DNNs; in NSA mode also when
`OPTION` is not 1/2/3/A or `SRAS_LOG`/`PG_SSH_USER` is empty.

Environment values in `config/env/<env>.py`: `SRAS_PKG_ID` (dev `01`, from the running
SRAS201 environment) and `SRAS_MDN_BASE` (dev `0109006`).

## RD Processing — SA Mode

```
Robot ──RD──▶ PG.SRAS
 1. GROUP_ID check — mismatch: 1002, no processing (history is still written)
 2. Reply 0000 immediately (before processing)
 3. Parser: COUNT, split MINs, drop duplicates, at most 999 MINs
 4. WORK_ID = T_GLOBAL_VAL SESS_DETACH_WORK_ID + 1 (UPDATE) — even when no session is found
 5. MIN → MDN (NumberConverter::min2mdn)
 6. per MDN: SELECT NODE_ID, DNN, S_NSSAI_SST, S_NSSAI_SD FROM T_SMF_SESSION_INFO
             WHERE MDN = ? AND DNN IN (<[SRAS] DNN>)
 7. group by (NODE_ID, DNN, SST, SD), at most 100 MDNs per group
 8. one T_PCF_SESSION_NOTI row per group, all with this RD's WORK_ID
 9. history: SRAS_MIN file request + T_SRAS_HIST (stat DB) + log line
```

PG's job ends at step 8. The PCF reads T_PCF_SESSION_NOTI and ends the sessions; PG source
only SELECTs T_SMF_SESSION_INFO and never reads T_PCF_SESSION_NOTI (writers: SRAS, SAD,
BSUBS). The suite therefore judges **the NOTI rows**, not session removal. If a PCF consuming
the table is attached to the environment, rows may disappear before the suite reads them.

### T_PCF_SESSION_NOTI row

| Column | Value |
|---|---|
| `OPEN_DATE` | 17 digits `yyyymmddhhmmssSSS` |
| `PACKAGE_ID` | PKG_ID as is (`01`) |
| `PCF_NAME` | session `NODE_ID` |
| `WORK_ID` | this RD's WORK_ID |
| `DNN`, `S_NSSAI_SST`, `S_NSSAI_SD` | session values |
| `MDN_LIST_CNT`, `MDN_LIST` | count and comma-separated MDNs (≤ 100) |

### WORK_ID

- Sequence number per RD; groups the NOTI rows of one request.
- Stored in `T_GLOBAL_VAL` with `VAR_NAME='SESS_DETACH_WORK_ID'` and `PACKAGE_ID` = tele-center id
  from PKG_ID (<11 → `01`, <51 → `11`, <61 → `51`, else `61`).
- SELECT then UPDATE without a lock; **SAD201 uses the same counter**. Assertions use
  "greater than the value read before the RD".
- Missing row → PG answers the RD twice (`0000`, then `1000`) and processes nothing.

### MIN → MDN

| MIN | MDN |
|---|---|
| starts with `0` | the MIN as is (10 digits) — **observed on 141**, see below |
| `1309` / `1313` / `1316` / `1317` | `01220` / `01224` / `01227` / `01228` + last 6 |
| `89` | `989` + last 8 |
| other | `0` + MIN |

The source (`NumberConverter.cpp`, read 2026-12-02) turns a MIN starting with `0` into first 3 digits + `0` + last 7
(`0109006007` → `01009006007`). PG.SRAS on 141 does not: on 2026-12-08 its log shows
`SELECT NOT FOUND MDN [0109006007]` for that MIN, so it looks the MIN up unchanged. TC-007 and `sras_min_to_mdn`
follow the observed behaviour. Whether the deployed binary differs from the source or SRAS calls another converter
is not checked.

### Parser and the 999 limit

`Def.hpp:37` `MAX_MIN_CNT 1000`; `CWork.cpp:102–129`:

```cpp
nIdentCnt = 0;
while (pIdent != NULL) {
    nIdentCnt++;                         // incremented first
    if (nIdentCnt >= MAX_MIN_CNT) {      // stops at the 1000th token
        ...
        return 0;                        // that MIN is not added
    }
    if (already in list) { nDupCnt++; continue; }   // duplicates counted before this check
    ...insert...
}
```

- The 1000th MIN is dropped: **999 MINs are processed** (spec: up to 1000).
- The counter runs before the duplicate check, so **duplicates use up the limit**.
- A MIN that is not 10 digits only logs an error and is still looked up.
- `COUNT` is only recorded in history (`REQ_MIN_LIST_CNT`); the actual tokens are processed.

## NSA Mode (`MODE` ≠ `SA`)

Source `CWork::Processing` (read 2026-12-22). Steps 1–3 as SA (GROUP_ID check, reply `0000`, parser), then:

```
4. FindSessionId(OPTION): per MIN (ascending), min2mdn and
   SELECT SESSION_ID, APN, DESTINATION_HOST, SERVICE_ID FROM T_SESSION_INFO
   WHERE MDN = ? AND <OPTION filter> ORDER BY MDN, APN       (Goldilocks when PCRF_SUPPORT ≠ Y)
     1: APN = 'ims'   2: APN like 'lte%'   3: ims or lte%   A: APN != 'sos'   other: nothing (returns 0)
   → "FOUND SESSION CNT [<rows>]" or "NOT FOUND SESSION ...." (INFO)
5. per row, SendRBUS: body 'D' V2000 (MDN) when PCRF_SUPPORT ≠ Y, else V1000 (MIN);
   TokenizeDestinationHost: 1 token → it, 2 → the second, 0 or more than one dot → skip, no log line;
   "Send Noti [to:<name>] [min:<MIN>] [dhost:<host>]" (DEBUG) → CNotiODBCSender::Send;
   failure → "CSubsPmNoti::SendNew Failed (host:<name>, serivceid:<id>)" (WARNING)
6. history counts, then the HIST line as in SA
```

No WORK_ID, no T_PCF_SESSION_NOTI row. Send failures from `CNotiODBCSender`, same as SAD:
`PCRF Name does Not Exist - <name>` (WARNING) and `##RBus Noti Fail(A|S) … ERR[socket initial error!]` (ERROR)
when nothing listens at the T_PCRF_CONN_LIST address.

History counts (rows in fetch order, MIN then APN):

- FOUND_MIN_CNT: rows whose MIN differs from the previous row.
- DUAL: a row with the same MIN as the previous row but another APN — counted whether or not it was sent.
- IMS / LTE: sent rows whose APN contains `ims` / the others; each then minus DUAL, not below 0.
  So one MDN with `ims` and `lte` sessions, both sent, gives IMS 0, LTE 0, DUAL 1 (TC-032).
  `sras_nsa_expected_hist` follows these rules.

| Item | SA | NSA |
|---|---|---|
| Session table | T_SMF_SESSION_INFO | T_SESSION_INFO |
| Filter | `DNN IN (cfg)` | APN by OPTION |
| WORK_ID | yes | no |
| Detach request | T_PCF_SESSION_NOTI rows (grouped) | RBus `'D'` per session |
| Receiver (outside PG) | PCF (`NODE_ID`) | PCRF (`DESTINATION_HOST`) |
| Suite judges | NOTI rows, WORK_ID | SRAS201 log: FOUND/NOT FOUND line, send failures, HIST counts |

### NSA judgement and prerequisites

The tool does not receive the noti. As in SAD, `PCF-ROBOT` (tool host:8886) is an RBus broker
(`nRBusMain`, see [SAD SPEC — RBUS on dev](../sad/SPEC.md#rbus-on-dev)). A successful send is shown by
the HIST IMS/LTE count and the absence of `SendNew Failed`; it proves the write to the broker, not delivery.
Before a live NSA run:

1. T_PCRF_CONN_LIST row `PCF-ROBOT` (V2000, tool host:8886) from `config/db_seed/<env>.sql`,
   then restart SRAS201 (`stopMP -p SRAS201` → `startMP -p SRAS201`): the list is read at startup.
2. `PCF-NOTEXIST` must not be in T_PCRF_CONN_LIST (TC-029).
3. SERVICE_ID `000001` in the RBus queue mapping.
4. The RBus broker is running on the tool host (8886). If not, TC-024/025/027/030/031/032 fail with
   `RBus 노티 송신 실패 — socket initial error / Not Yet` (observed on dev 2026-12-22: the first send logs
   `ERR[socket initial error!]`, later sends `ERR[Not Yet]` while the sender waits to reconnect).

Live result 2026-12-22, 142 → dev 141 (`MODE=LTE`, `OPTION=1`), after the broker was started again:
001–003, 020 and 024–031 PASS; 032 SKIP (OPTION 1); SA TCs SKIP.

## History (log based)

T_SRAS_HIST is written through the stat queue to the stat DB, not PDB. The SRAS_MIN file
(`<SRAS_HIST_PATH>/SRAS_MIN_<yyyymmddhhmmss>`) is written by the file-stat daemon from a
message queue; on dev `/PG/SRAS_HIST` does not exist, so the suite does not check the file.
TC-020/021 read the PG log `${SRAS_LOG}` (`/LOG/RT/SESSION.SRAS201.01.<date>`, DEBUG level)
over SSH after a line-count mark:

```
SRAS MIN_LIST NAME [/PG/SRAS_HIST/SRAS_MIN_20261202100000]
HIST INSERT SUCCESS[01,20261202,100000,SS,RD,/PG/SRAS_HIST/SRAS_MIN_...,,0000,4,2,1,0,0,0,]
```

Field order: PACKAGE_ID, date, time, station, msg type, body file path, session create time,
RESULT, REQ_MIN_LIST_CNT, FOUND_MIN_CNT, DUPLICATE_CNT, IMS/LTE/DUAL noti counts. In SA mode
FOUND counts MDNs with at least one session; IMS/LTE/DUAL stay 0. NSA mode: see [NSA mode](#nsa-mode-mode--sa).

## Test Data

- Each TC seeds its own sessions into DB1 `T_SMF_SESSION_INFO` (`Seed SRAS Session`): same
  columns and payload as the CDS seeding, with DNN, SST, SD, NODE_ID and PDU_SESSION_ID per call
  and `SM_POLICY_ID = <MDN>-<pdu>-ROBOTSRAS`. Defaults: DNN `5g.sktelecom.com`, SST 200,
  SD `000001`, NODE_ID `ROBOT-mp01-app01`.
- MDNs come from `${SRAS_MDN_BASE}` + 4 digits: small TCs use `TC number × 20`, TC-013/014 use
  1000–1200, TC-017/018/023 use 2000–4999. Unseeded numbers serve as MINs without a session.
  TC-007 also uses MIN `${SRAS_MIN_ZERO_LEAD}` (looked up unchanged as MDN `0109006007`, inside the test range).
- NSA TCs seed DB1 `T_SESSION_INFO` (`Seed SRAS LTE Session`): the SAD seed row with SESSION_ID
  `<MIN>_SRAS<seq>`, DESCRIPTION `ROBOT-SRAS`, DESTINATION_HOST `mp01.PCF-ROBOT`, SERVICE_ID `000001`.
  APNs come from `sras_nsa_apns(OPTION)`: selected / excluded / dual
  (1: `ims` / `lte.sktelecom.com` / –, 2: `lte.sktelecom.com` / `ims` / –, 3: `ims` / `internet` / both, A: `ims` / `sos` / both).
- Test Teardown deletes the TC's sessions (DB1 SMF and LTE) and NOTI rows (DB1, DB2). Suite Setup and
  Teardown delete every session/NOTI row of the range, both session tables (`${SRAS_CLEANUP}`).

## Test Cases

| ID | Item | Scenario | Expected |
|---|---|---|---|
| TC-SRAS-001 | HR | HR | `HA`, BODY_SIZE 0, PG GROUP_ID |
| TC-SRAS-002 | RD reply | RD, 1 MIN with session | `RD` / `0000` / BODY_SIZE 5 / PG GROUP_ID |
| TC-SRAS-003 | GROUP_ID | RD with the other station | `1002`; no NOTI row; WORK_ID unchanged |
| TC-SRAS-004 | WORK_ID | RD | NOTI WORK_ID > value before, ≤ value after |
| TC-SRAS-005 | No session | RD, MIN without session | `0000`; WORK_ID incremented; no NOTI row |
| TC-SRAS-006 | NOTI row | 1 session | 1 row: PCF_NAME/DNN/SST/SD/PACKAGE_ID, CNT 1, OPEN_DATE 17 digits |
| TC-SRAS-007 | MIN→MDN | default-rule MIN + `0`-leading MIN | both MDNs in one row (`0`-leading MIN unchanged) |
| TC-SRAS-008 | DNN filter | session DNN not in cfg | no NOTI row |
| TC-SRAS-009 | Multiple DNN | one MDN, `ims` + `5g` sessions | 2 rows, one per DNN, same WORK_ID |
| TC-SRAS-010 | Grouping | 2 MDNs, same group | 1 row, CNT 2 |
| TC-SRAS-011 | Split by NODE | 2 MDNs, different NODE_ID | 2 rows, PCF_NAME per node |
| TC-SRAS-012 | Split by SD | same node, SD `000001`/`000002` | 2 rows |
| TC-SRAS-013 | 100 boundary | 100 MDNs, same group | 1 row, CNT 100 |
| TC-SRAS-014 | 100 split | 101 MDNs, same group | 2 rows (100 + 1), all 101 MDNs once |
| TC-SRAS-015 | Duplicate in request | same MIN twice | MDN recorded once |
| TC-SRAS-016 | COUNT mismatch | COUNT 5, 3 MINs | all 3 processed |
| TC-SRAS-017 | 999 MINs | sessions on 1st and 999th | both in NOTI |
| TC-SRAS-018 | 1000 MINs `spec-gap` | sessions on 999th and 1000th | only 999th (spec: both) |
| TC-SRAS-019 | MIN length | 9-digit MIN + normal MIN | normal MIN processed |
| TC-SRAS-020 | History request | RD | one `SRAS MIN_LIST NAME` + one HIST line, same path |
| TC-SRAS-021 | History values | 2 with session, 1 without, 1 duplicate | RESULT 0000, REQ 4, FOUND 2, DUP 1, IMS/LTE/DUAL 0 |
| TC-SRAS-022 | Consecutive RD | 2 RDs | different WORK_IDs, rows not mixed, second larger |
| TC-SRAS-023 | Limit with duplicate `known-issue` | 998 distinct + 1 duplicate + 1 new (1000 tokens) | new MIN not processed |
| TC-SRAS-024 | NSA send | 1 session, selected APN | `FOUND SESSION CNT [1]`, no send failure, HIST FOUND 1, noti 1 |
| TC-SRAS-025 | NSA OPTION filter | same MDN, selected + excluded APN | `FOUND SESSION CNT [1]`, noti 1 |
| TC-SRAS-026 | NSA no session | MIN without session | `NOT FOUND SESSION`, HIST FOUND 0, noti 0 |
| TC-SRAS-027 | NSA one token | DESTINATION_HOST `PCF-ROBOT` | sent, noti 1 |
| TC-SRAS-028 | NSA two dots | DESTINATION_HOST `a.mp01.PCF-ROBOT` | FOUND 1, noti 0, no `SendNew Failed` (skipped before send) |
| TC-SRAS-029 | NSA unknown target | `mp01.PCF-NOTEXIST` | `PCRF Name does Not Exist`, `SendNew Failed`, noti 0 |
| TC-SRAS-030 | NSA no SA output | LTE + SMF session, same MDN | noti 1, no NOTI row, WORK_ID unchanged |
| TC-SRAS-031 | NSA history | 2 with session, 1 without, 1 duplicate | REQ 4, FOUND 2, DUP 1, noti 2 |
| TC-SRAS-032 | NSA DUAL | same MDN, `ims` + `lte` (OPTION 3/A, else SKIP) | `FOUND SESSION CNT [2]`, IMS 0, LTE 0, DUAL 1 |

Tags: `sras` on all; mode `sa` (004–019, 021–023) and `nsa` (024–032); `hr`, `rd`, `work-id`, `grouping`, `parser`, `limit`, `hist`, `log`, `db`,
`negative`, `smoke`, `spec-gap`, `known-issue`, `nsa`.

## Spec Gaps and Known Issues

| Kind | Item | TC |
|---|---|---|
| spec-gap | 1000 MINs → 999 processed | 018 |
| spec-gap | Success RESULT `0000` vs spec `0` | 002 |
| spec-gap | RS/RC defined in the spec, PG answers `1003` | out of scope |
| spec-gap | Health check sender: spec 2.1 (PG) vs 3.3 (client); PG never sends HR | out of scope |
| known-issue | RD always `0000`, even when nothing is found or processing fails | 005 |
| known-issue | No T_GLOBAL_VAL row → two replies (`0000`, `1000`) | not run (needs DB change) |
| known-issue | WORK_ID not atomic and shared with SAD | 004, 022 |
| known-issue | Grouping compares DNN/SD with substring `find` (e.g. SD `00000` joins `000001`) | not run |
| known-issue | Single non-blocking body `recv` | 017, 018, 023 |
| known-issue | Body < 5 bytes crashes the parser | never sent |
| known-issue | Duplicates count toward the 999 limit | 023 |

## Open Points

1. Whether a PCF consuming T_PCF_SESSION_NOTI is attached to the dev PDB (rows could vanish
   before the check). Check: `SELECT PCF_NAME, COUNT(*), MIN(OPEN_DATE), MAX(OPEN_DATE) FROM
   T_PCF_SESSION_NOTI GROUP BY PCF_NAME` — old rows piling up mean no consumer.
2. Whether the Goldilocks in `PDB_CONNSTR` (192.168.15.185:22581) is the one SRAS201 uses
   (CMS/ZONE suites already rely on it for G_ZONE201).
