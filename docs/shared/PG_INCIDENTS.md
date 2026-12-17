# PG_INCIDENTS — PG process start failures and server problems

A log of cases where a PG process could not start or a PG server misbehaved, and the
cause was in the environment, not in the suites. Check here before debugging a suite
when its Suite Setup fails to connect or an expected notification never arrives.

Add new entries at the top. For each entry record the symptom, evidence, cause, fix,
what was changed on the server (with backups), and what is still open.

Hosts are described in [ENVIRONMENTS.md](../ENVIRONMENTS.md#hosts).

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
  `SNOTI201`, `R_SNOTI501`, `SUBSNOTI201`, `BSUBS201` (and others in the full `vp` list).
- Nothing listens on port 10506 (UPM), so the CDS suite stops in Suite Setup with `Connection refused` when UPM is enabled.
- One start at 17:04:51 failed earlier in DB initialization:
  `Contents is abnormal in Last Connection Change Info File[/PG/TMP/GL_INITIAL_CONN_SYSTYPE.DAT]`.
  Later starts connected to the DB normally.
