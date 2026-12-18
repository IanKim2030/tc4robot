# PG_INCIDENTS — PG process start failures and server problems

A log of cases where a PG process could not start or a PG server misbehaved, and the
cause was in the environment, not in the suites. Check here before debugging a suite
when its Suite Setup fails to connect or an expected notification never arrives.

Add new entries at the top. For each entry record the symptom, evidence, cause, fix,
what was changed on the server (with backups), and what is still open.

Hosts are described in [ENVIRONMENTS.md](../ENVIRONMENTS.md#hosts).

---

## 2026-12-18 — RBUS broker nRBusMain not running on 142, SAD RBUS notis fail (dev 142)

**Status:** cleared by starting nRBusMain on 142 as pg (2026-12-18 13:38:08).

### Symptom

- SAD run 2026-12-18 13:17 (`results/20261218_131744_y02Y2d` on 142): 33/46, 13 failed —
  TC-SAD-001, 005–007, 009, 010, 013, 015–017, 019, 020, 023. These are all the cases where a session
  must send an RBUS noti to `PCF-ROBOT`. The cases with no send (no session, unknown host,
  version mismatch, missing file) passed, and so did 1005/1006 (they INSERT into the DB and do not use RBUS).
- The SAD201 log for each failure:
  ```
  CNotiODBCSender :0676| ##RBus Noti Fail(A) VER[V2000] SIZE[268] TARGET_NAME[PCF-ROBOT / A] TARGET_IP[192.168.15.142], ERR[socket initial error!]
  CSADWork.cpp    :0190| Single JOB Normal finished - PDB 1090070010 [1 / 0]
  ```
  Later sends show `ERR[Not Yet]`, and 1003/1004 end with `DoWorkMinList Fail! PDB [Total : n / Success : 0]`.

### Evidence

- On 142, nothing listened on 8886 (`ss -ltn`), and no `nRBusMain` process was running.
- With the suite's own receiver on (`--variable SAD_RBUS_RECEIVER:True --test "TC-SAD-001*"`),
  SAD201 connected and sent, waited about 2 s for a reply, then logged
  `ERR[socket receive error!]` and `[1 / 0]`. The RBUS client expects a reply from the broker.
  The suite receiver only collects bytes and cannot stand in for the broker.

### Cause

The RBUS broker that owns 142:8886 (`PCF-ROBOT` in T_PCRF_CONN_LIST) was down.
It is an environment problem, not a suite or PG process problem.
SAD201 itself was Active (running since 12-12 07:25).

### Fix

On 142 (hostname `PG_02`), as pg, from `/PG/RBUS/CFG`:

```
cd /PG/RBUS/CFG
/PG/RBUS/BIN/nRBusMain 02 000002 020501 1 PG_COMM RB01 02 &
```

Check: `ss -ltn | grep :8886` shows `LISTEN 0.0.0.0:8886`, and
`ps -eo user,pid,lstart,args | grep [n]RBus` shows the process under pg.
It is started by hand in the background, so it does not survive a reboot or logout and must be started again.

After the start, SAD 44/46 passed (13:40). The 2 failures (TC-SAD-022, 039) were SSH
`pfmCMD` calls ending with exit code -1 (the channel closed without an exit status). Both
passed when run again, and they are unrelated to RBUS.

### Still open

- The broker is not started automatically on 142. If SAD shows `socket initial error!` toward
  `192.168.15.142` again, check 8886 on 142 first.

---

## 2026-12-17 — G_ZONE201 lost its PDB connection on 12-15 and stopped processing T_CMSWEB_ZONE (dev 141)

**Status:** cleared by restarting G_ZONE201 (2026-12-17 23:12). The reconnect fix in ZONE is still open.

### Symptom

- CMS run 2026-12-17 23:01 (`results/20261217_230122_8QrlB4` on 142):
  `TC-CMS-006 NTI(LTE EQP RU) - T_CMSWEB_ZONE STATUS 처리 결과 확인` failed after waiting 2 minutes:
  ```
  Keyword 'CMSWEB Zone Row Should Leave ZONE Pending' failed after retrying for 2 minutes.
  The last error was: PG.ZONE 이 아직 처리하지 않았습니다(STATUS=C) — ...
  행 {'ZONE_CODE': 'ZN100004', 'FILE_TYPE': 'RU', 'SERVICE_CODE': 'TRAP_LTE_EQP_INFO',
      'FILENAME': 'TRAP_LTE_EQP_INFO_20261217230130.dat', 'STATUS': 'C', 'REASON': 'OK',
      'FILESIZE': Decimal('3434'), 'IN_CNT': None, 'DEL_CNT': None, 'MAIN_CNT': None, ...}
  ```
- PG.CMS had inserted the row (`STATUS=C`, `REASON=OK`). PG.ZONE never picked it up.
- `pfmCLI` showed G_ZONE201 as `Active` the whole time, so the Suite Setup process check cannot catch this.

### Evidence

Log `/LOG/RT/SESSION.G_ZONE201.01.20261215`. The PDB link dropped at 14:46:52 and the reconnect failed:

```
[14:46:21:578109][Info   ] CZone.cpp         :0141| [01] No New Zone Info
[14:46:52:947304][Error  ] CZoneGDB.cpp      :0411| Execute Error [[Code:1000-Msg:SQLExecute() returns Error [CODE: 08S01, MSG: [SUNJESOFT][ODBC][GOLDILOCKS]Communication link failure
]]]
[14:46:55:287409][Error  ] CZoneGDB.cpp      :0350| ReconnectPdb Fail [-101]
[14:46:55:287457][Info   ] CZone.cpp         :0141| [01] No New Zone Info
[14:47:26:658656][Error  ] CZoneGDB.cpp      :0371| BindParameter Error [[Code:0-Msg:SQLBindParameter() returns Invalid Handle [CODE: , MSG: , Idx: 0]]]
[14:47:26:658723][Error  ] CZoneGDB.cpp      :0164| RecoveryStmt FreeStmt Error
[14:47:26:658732][Info   ] CZone.cpp         :0141| [01] No New Zone Info
```

After that, every 30-second poll failed the same way and was logged as "no new row", up to the restart.
From `/LOG/RT/SESSION.G_ZONE201.01.20261217`, during the failed TC:

```
[23:01:15:290479][Error  ] CZoneGDB.cpp      :0371| BindParameter Error [[Code:0-Msg:SQLBindParameter() returns Invalid Handle [CODE: , MSG: , Idx: 0]]]
[23:01:15:290514][Error  ] CZoneGDB.cpp      :0164| RecoveryStmt FreeStmt Error
[23:01:15:290597][Info   ] CZone.cpp         :0141| [01] No New Zone Info
[23:01:46:663073][Error  ] CZoneGDB.cpp      :0371| BindParameter Error [[Code:0-Msg:SQLBindParameter() returns Invalid Handle [CODE: , MSG: , Idx: 0]]]
[23:01:46:663114][Error  ] CZoneGDB.cpp      :0164| RecoveryStmt FreeStmt Error
[23:01:46:663121][Info   ] CZone.cpp         :0141| [01] No New Zone Info
```

`BindParameter Error` count per daily log:

| Log | Count | Note |
|---|---|---|
| `SESSION.G_ZONE201.01.20261212` – `…14` | 0 | normal |
| `SESSION.G_ZONE201.01.20261215` | 1,070 | from 14:47:26 |
| `SESSION.G_ZONE201.01.20261216` | 2,786 | every poll |
| `SESSION.G_ZONE201.01.20261217` | 2,508 | every poll, up to 23:11 |

- G_ZONE201 had been running since 2026-12-11 13:40:32 (PID 777505).
- A_ZONE201 and CMS201 logs for 12-17 have no DB link or `Invalid Handle` errors.

### Cause

On 2026-12-15 14:46:52 the PDB (GOLDILOCKS, `GOLD_GLOBAL`) link dropped (`08S01 Communication link failure`).
`ReconnectPdb` failed (`-101`), and ZONE does not retry it. ZONE kept the broken statement handle. Every poll
then failed at `SQLBindParameter` (`Invalid Handle`), and `RecoveryStmt` could not free it either. CZone logs the
failed poll as `No New Zone Info`, so the process looked idle and `Active` while it processed nothing for over two
days. Every T_CMSWEB_ZONE row stayed `C`.

This is the same family as the SDM case below: a PG process that does not recover correctly from a PDB link drop.

### Fix

- `stopMP -p G_ZONE201` (23:11:55) → `Exit` → `startMP -p G_ZONE201`. Now `Active`, PID 1312143, started
  2026-12-17 23:12:00. Binary unchanged.
- Right after the restart, ZONE processed a row from the run in progress:
  ```
  [23:13:09:858591][Info   ] CZone.cpp         :0311| Cell Count I [0] D [0] M [3]
  [23:13:09:858652][Info   ] CZoneGDB.cpp      :0481| Update Data [ZoneCode:     ZN999991]
  [23:13:09:858662][Info   ] CZoneGDB.cpp      :0482| Update Data [cServiceCode: TRAP_ROBOT_ZONE_LM_N]
  [23:13:09:858675][Info   ] CZoneGDB.cpp      :0486| Update Data [status:       E]
  [23:13:09:899231][Debug  ] CZoneGDB.cpp      :0566| Update New Zone Info MsgId [CMS261217231239006]
  [23:13:09:924612][Info   ] CZone.cpp         :0141| [01] No New Zone Info
  ```
  No `BindParameter Error` after the restart.
- The same log shows `Fail Connected P [ip:2.2.2.2 port:1 host:pcrf98]` (also pcrf97, pcrf99) for the PCF
  noti targets. This was not investigated. The row still ended `E`.

### Still open

- ZONE code fix (`CZoneGDB` reconnect): retry `ReconnectPdb` on the next poll, and rebuild the statement after
  `Invalid Handle`, instead of reporting "no new row".
- If a CMS ZONE TC times out with `STATUS=C` again, check this log first:
  `grep -ac 'BindParameter Error' /LOG/RT/SESSION.G_ZONE201.01.<date>`. A non-zero count means restart G_ZONE201.
- Optional suite check: warn in the CMS Suite Setup when the G_ZONE201 log has recent `BindParameter Error` lines.

---

## 2026-12-17 — K1 coupon-expiry reservation never reaches RDS, so TC-CDS-020 fails (dev 141)

**Status:** cleared by restarting P_SDM601 / R_SDM601 (2026-12-17 22:36). The code fix in SDM is still open.

### Symptom

- CDS run 2026-12-17 21:29 (`results/remote/20261217_212952_cds`): 27 PASS, 1 FAIL.
- `TC-CDS-020 K1 (Data(Time) 쿠폰 만료)` failed after waiting 2 minutes. The coupon row stayed:
  `T_5G_SUBS_SERVICE (MDN=01090020001, SVC_ID=R17, CNUM=00000000031) 기대=0, 실제=1`.
- In stg the same TC passed (run 2026-12-17 14:31).

### Evidence

- The K1 order was processed. `T_CDS_ORDER_HIST` has TID `2026121721304301` with `STATUS=1`.
  The coupon row was created, and the SBI notification was received.
- The test DB had **no reservation from this run**. All 48 rows matching `(MDN, JOB_CODE=K3, COUPON_PIN=…031)`
  were old (46 `E`, 2 `D`, 2026-11-04 to 2026-11-20). No row newer than `CDS_TID 2026112016280301` exists.
- R_SDM601 still logged the insert as a success (`/LOG/RT/SESSION.R_SDM601.01.20261217`, 21:20:49):
  `Syncer | SyncResevedJobTBL Query Insert Success [INSERT INTO T_5G_RESERVED_JOB …] TryCount[0]`.
- RDS601 polled at 21:21 and 21:22 and found nothing (`No New Rds Info [1]`). Its expiry query is
  `START_TIME <= now AND STATUS='N'`, which that reservation should have matched.
- R_SDM601's DB connection had dropped and reconnected earlier that day:
  ```
  [16:54:10] GDB | DB Query Prepare COMMUNICATION FAIL
  [16:54:10] GDB | DB Close(Goldilocks)
  [16:54:10] GDB | Init Success(Goldilocks)
  [16:54:10] GDB | DB Connect Success(Goldilocks)
  ```
- All SDM DSNs (`SOURCE_DB`, `TARGET_DB_P`, `CONFIG_DB`) are `GOLD_GLOBAL` (192.168.15.185:22581, user pdb),
  the same DB the test and RDS read. The earlier guess that SDM writes to another DB was wrong.
- Experiment ("method A"): `/PG/BIN/GLSdmMain_5G` swapped for the backup `GLSdmMain_5G.BK.20261119` and
  R_SDM601 restarted → TC-CDS-020 PASS, reservation count 48 → 49. Then the deployed binary was restored.
- With the **deployed** binary restored and P_SDM601 / R_SDM601 restarted at 22:36, CDS passed 28/28
  (runs 22:38 and `results/remote/20261217_224242_cds`), TC-CDS-020 included. So the binary alone was not the
  cause; a fresh DB connection was enough.

### Cause

The deployed SDM (`/PG/BIN/GLSdmMain_5G`, md5 `dfd17ea4…`, deployed 2026-11-19 11:23, built from
`SDM_5G.vGL.fixed`) loses its reservation inserts after a DB reconnect:

1. On start, R_SDM connects with autocommit on: `sdb_->Connect(…, true)`.
2. After a communication failure it reconnects through `GDB::Connect(void)`, which calls
   `Connect(dsn_, user_, passwd_)`. The header default is `_bAutoCommit=false`, so the new connection
   has **autocommit off** (`DB/GDB.cpp`, same in both source trees).
3. In `SDM_5G.vGL.fixed` (commit 191f15ef, 2026-11-10, "[R_SDM] Target DB 미연결 처리"), R_SDM inserts the
   reservation only into `_sdb` (`SubsProcessing.cpp:572`, the `_tdb` insert at :583 is commented out), and
   nothing commits it: `//_tdb->Commit();` in `SyncTidTBL` is commented out.
4. So after the 16:54 reconnect every reservation insert stayed uncommitted. The log says `Insert Success`,
   but the test and RDS never see the row, RDS never writes the K3 order, and R_SDM never deletes the coupon.

The older build (`SDM_5G.vGL`) also inserted into `_tdb` and called `_tdb->Commit()` at the end of
`SyncTidTBL`, which is why the backup binary worked.

The reconnect itself was not reproduced. The cause fits every observation, but is inferred from the log and source.

### Fix

- Done (server): P_SDM601 and R_SDM601 restarted with the deployed binary at 22:36:09 / 22:36:21 (new DB
  connections, autocommit on). Binary unchanged: md5 `dfd17ea4…`. Copy kept: `/PG/BIN/GLSdmMain_5G.deployed_20261217`.
- The problem **comes back after the next DB reconnect** until SDM is fixed. If TC-CDS-020 fails again,
  check the R_SDM601 log for `COMMUNICATION FAIL` and restart P_SDM601 / R_SDM601
  ([restart procedure](../ENVIRONMENTS.md#141--pg-process-host)): `stopMP -p <proc>`, wait for `Exit`, then `startMP -p <proc>`, and check that the PID changed.
- Suggested SDM code fix (for the developer of commit 191f15ef; not yet sent), either or both:
  - `GDB::Connect(void)` keeps the autocommit flag from the first connect when it reconnects (root fix).
  - Call `_sdb->Commit()` after `SyncReservedJobTBL(_sdb, …)` succeeds in R_SDM.

### Suite findings from this investigation

- TC-CDS-018 and TC-CDS-020 "reservation created" checks are false PASSes. They count by
  MDN + JOB_CODE + COUPON_PIN, so the 48 old rows satisfy them. Restrict the check to this run's `CDS_TID`.
- Change made: the CDS Suite Setup now closes the two target numbers' pending reservations
  (`STATUS N → E`) before the TCs run. Rows are kept. Turn off with `--no-rsv-close`. This does not fix
  TC-CDS-020; it only stops leftovers from an earlier run being processed during this run.
- RDS/SDM `T_5G_RESERVED_JOB` STATUS values (source): `N` waiting · `E` end processed ·
  `R` start processed (92) · `D` duplicate skipped · `T` cancelled by K2/K6 · `C` cancelled · `Y` repeat coupon.

### Still open

- SDM code fix above.
- TC-CDS-018/020 reservation check by `CDS_TID`.
- RDS/SDM logs are buffered; recent lines may not be in the files yet when checked.
- Note: `/PG/TMP/debug_RDS601.log` (2023) prints the PDB password in plain text. Do not copy it anywhere.

---

## 2026-12-17 — BSUBS201 stuck in Exit, UPM port 10506 refused (dev 141)

**Status:** fixed by a manual restart. Cause of the earlier failures unknown.

### Symptom

- CDS Suite Setup failed at `[Suite] UPM 연결 시작 → 192.168.15.141:10506` with `Connection refused`. No TC ran.
- `/PG/CFG/PG_V2.cfg` maps `PORT_17=10506` to `PATH_17=/PG/TMP/LISTENER_BSUBS`, so the listener is BSUBS201.
- `vp` showed `BSUBS201  Exit`. The suite's `.RUN` touch (19:54) did not bring it up.
  `/PG/TMP/debug_BSUBS201.log` had 544 start records.

### Evidence

- Each start connected to all PDBs (`RET[OOOOO]`), then to `GOLD_GLOBAL` (`RET[OX]`). The log ended there, with no error.
- No OOM entry in `dmesg` and no core file.

### Fix

- `stopMP -p BSUBS201` → `startMP -p BSUBS201` at 21:18:55 (user `pg`).
- `Active`, PID 1097434, port 10506 listening, stable for 30 s and still `Active` at the 21:29 run.
- The log again ended with `RET[OX]`, so that line is not the failure.

### Related suite change

The CDS Suite Setup now checks that `CDS201`, `P_SDM601`, `R_SDM601`, `SNOTI501`, `BSUBS201` and `RDS601`
are `Active` (`pfmCLI`) after the `.RUN` touch. It waits up to 30 s and prints a STATUS/PID/RE-CNT/start-time table.
If one is not Active, the setup fails before any TC, for example `BSUBS201=Exit`
([SSH.md](SSH.md)). Turn the check off with `--no-proc-check`.

### Still open

- Why the `.RUN` touch start attempts exited while `startMP` worked.

---

## 2026-12-17 — SNOTI501 killed by the kernel OOM killer at startup (dev 141)

**Status:** fixed. SNOTI501 is `Active` since 2026-12-17 19:40.

### Symptom

- `vp` (`pfmCLI -i 01 -p`) showed `SNOTI501  Exit  RE-CNT 5`. It had been down since 2026-12-14 01:03.
- Every start attempt ended with no error in `/LOG/RT/SESSION.SNOTI501.01.<date>`.
  The last line was always `[Transport.cpp: 922] Set Hash Size : 2`. No core file.
- Effect on suites: SBI notifications (PG.SNOTI → PCF) are never sent, so CDS/RTS notification assertions fail.

### Evidence

- `dmesg -T` on 141:

  ```
  17:07:31 Out of memory: Killed process 620842 (SnotiMain_5G) total-vm:8861588kB, anon-rss:1117536kB
  19:21:34 Out of memory: Killed process 873789 (SnotiMain_5G) total-vm:8603412kB, anon-rss:876424kB
  ```

- 141 memory: 3.5 GB total, **no swap**, about 730 MB available.
- Source (rocky8): `CommLib/Stack/Http2/Transport.cpp`, `Transport::Initialize(StackConf*)`.
  Right after `SetCpuSize()` logs `Set Hash Size` (:922), it allocates a payload pool of
  `H2STACK_MAX_TOTAL_STREAM × 2 × H2STACK_MAX_PAYLOAD_SIZE` (30000 × 2 × 8192 ≈ 469 MB)
  and creates 60,000 `Request`/`Response` objects. The next log, `FdIndex2Session create SUCC` (:295),
  appears only when this finishes (about 4 s). Runs that died never reached :295.
- The values come from `/PG/CFG/SDM_V2.cfg` section `[SNOTI_5G]`
  (`Online/SNOTI_5G.vGL/Env/Http2Env.cpp:39,41`), so the change affects SNOTI_5G processes only.

### Cause

SNOTI501 needs about 0.9–1.1 GB during HTTP/2 stack initialization, more than the free
memory on 141. The kernel killed it, so the application wrote no error.
Why it was restarted on 2026-12-14 01:02 is unknown. That day's kernel log is no longer available.

### Fix

| Item | Value |
|---|---|
| File | `/PG/CFG/SDM_V2.cfg`, section `[SNOTI_5G]`, line 134 |
| Change | `H2STACK_MAX_TOTAL_STREAM=30000` → `5000` (pool ≈ 78 MB) |
| Backup | `/PG/CFG/SDM_V2.cfg.bak_20261217_snoti` |
| Restart | `stopMP -p SNOTI501` → `startMP -p SNOTI501` (user `pg`) |
| Verified | `FdIndex2Session create SUCC` logged 0.5 s after `Set Hash Size`; PCF peers connected (ROBOT02 192.168.15.144); `Active` 40 s later; no new OOM entry |

To revert: copy the backup over `SDM_V2.cfg` and restart SNOTI501.

### Follow-up — swap added (2026-12-17)

141 had no swap, so any process that briefly needed more than the free memory was killed.
A 3 GB swap file was added as root (`sudo -i` from `pg`):

| Item | Value |
|---|---|
| Swap file | `/swapfile`, 3 GB, mode 600, on `/` (ext4; `/PG` is 94% full, so not there) |
| Persistence | `/swapfile none swap defaults 0 0` appended to `/etc/fstab` |
| Backup | `/etc/fstab.bak_20261217_swap` |
| Verified | `swapon --show` lists `/swapfile 3G`; `free -m` shows `Swap: 3071` |

To remove: `swapoff /swapfile`, delete the fstab line (or restore the backup), then `rm /swapfile`.

### Still open

- 141 still has little free RAM (about 460 MB available after the swap was added). Swap prevents OOM kills but heavy use will slow processes down.
- Other processes were also `Exit` with `RE-CNT 5` at the same time and were not investigated:
  `SNOTI201`, `R_SNOTI501`, `SUBSNOTI201` (and others in the full `vp` list).
  `BSUBS201` and port 10506 were fixed later the same day (entry above).
- One start at 17:04:51 failed earlier in DB initialization:
  `Contents is abnormal in Last Connection Change Info File[/PG/TMP/GL_INITIAL_CONN_SYSTYPE.DAT]`.
  Later starts connected to the DB normally.
