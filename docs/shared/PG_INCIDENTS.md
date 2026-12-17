# PG_INCIDENTS — PG process start failures and server problems

A log of cases where a PG process could not start or a PG server misbehaved, and the
cause was in the environment, not in the suites. Check here before debugging a suite
when its Suite Setup fails to connect or an expected notification never arrives.

Add new entries at the top. For each entry record the symptom, evidence, cause, fix,
what was changed on the server (with backups), and what is still open.

Hosts are described in [ENVIRONMENTS.md](../ENVIRONMENTS.md#hosts).

---

## 2026-12-17 — K1 coupon-expiry reservation never reaches RDS, so TC-CDS-020 fails (dev 141)

**Status:** open. Cause not confirmed.

### Symptom

- CDS run 2026-12-17 21:29 (`results/remote/20261217_212952_cds`): 27 PASS, 1 FAIL.
- `TC-CDS-020 K1 (Data(Time) 쿠폰 만료)` failed after waiting 2 minutes. The coupon row stayed:
  `T_5G_SUBS_SERVICE (MDN=01090020001, SVC_ID=R17, CNUM=00000000031) 기대=0, 실제=1`.
- In stg the same TC passed (run 2026-12-17 14:31).

### Evidence

- The K1 order was processed. `T_CDS_ORDER_HIST` has TID `2026121721304301` with `STATUS=1`.
  The coupon row was created, and the SBI notification was received.
- The test DB had **no reservation from this run**. Right after K1, the suite counted
  `T_5G_RESERVED_JOB (MDN, JOB_CODE=K3, COUPON_PIN=…031)` = 48. All 48 were old rows:
  46 `E` and 2 `D` from 2026-11-04 to 2026-11-20.
- No row newer than `CDS_TID 2026112016280301` exists in `T_5G_RESERVED_JOB` or `T_RESERVED_JOB`.
  The last K3 in `T_5G_RESERVED_ORDER_HIST` is from 2026-11-20. Expiry has not worked since about 2026-11-21.
- SDM reports the insert as a success in `/LOG/RT/SESSION.R_SDM601.01.20261217`, 21:20:49:
  `Syncer | SyncResevedJobTBL Query Insert Success [INSERT INTO T_5G_RESERVED_JOB …] TryCount[0]`.
- RDS601 (`/LOG/RT/SESSION.RDS601.01.20261217`) polled at 21:21 and 21:22 and found nothing:
  `No New Rds Info [1]`. Its expiry query (`RDS_5G.vGL/CommonOdbcDefine.hpp`) is
  `START_TIME <= now AND STATUS='N'`, which the 21:20 reservation should have matched.
- The running binaries do not match the rocky8 source. RDS logs `CRdsDB.cpp:0578`, but the source has
  that log at :635. The running SDM logs the INSERT with `?` placeholders, but `SDM_5G.vGL/Syncer/Syncer.cpp`
  builds it with `sprintf`.
- RDS/SDM logs are buffered. The run's 21:30–21:33 window was not yet in the files when checked.

### Likely cause (unconfirmed)

SDM's Syncer inserts the reservation, but not into the DB that the test (`192.168.15.185:22581`) and RDS
(`GOLD_GLOBAL`) read. Either it targets another PDB (SDM also connects to `PDB_*` at 192.168.10.45)
or the insert is not committed. Without a reservation, RDS never writes the K3 order, and R_SDM never
deletes the coupon.

### Suite findings from this investigation

- TC-CDS-018 and TC-CDS-020 "reservation created" checks are false PASSes. They count by
  MDN + JOB_CODE + COUPON_PIN, so the 48 old rows satisfy them. Restrict the check to this run's `CDS_TID`.
- Change made: the CDS Suite Setup now closes the two target numbers' pending reservations
  (`STATUS N → E`) before the TCs run. Rows are kept. Turn off with `--no-rsv-close`. This does not fix
  TC-CDS-020; it only stops leftovers from an earlier run being processed during this run.
- RDS/SDM `T_5G_RESERVED_JOB` STATUS values (source): `N` waiting · `E` end processed ·
  `R` start processed (92) · `D` duplicate skipped · `T` cancelled by K2/K6 · `C` cancelled · `Y` repeat coupon.

### Next steps

- Find which DB/connection Syncer's `_tdb` uses in the running SDM build, and whether it commits.
- Find out which build is deployed in `/PG/BIN` and how it differs from the rocky8 source.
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
