# CMS Agent Instructions

## Required Reading

Read the [shared test guide](../AGENTS.md) and [TC conventions](../TC_CONVENTION.md).
The tool is the **server** here (CMSWEB); PG.CMS (`CMS201`) connects to it.

## Implementation Files

- Suite: [cms_tests.robot](cms_tests.robot)
- Keywords: [cms_keywords.robot](../../resources/cms_keywords.robot)
- Variables: [cms_variables.robot](../../resources/cms_variables.robot)
- Python: [CmsHelper.py](../../libraries/CmsHelper.py) · [SftpServerHelper.py](../../libraries/SftpServerHelper.py) · [TcpHelper.py](../../libraries/TcpHelper.py) · [PdbHelper.py](../../libraries/PdbHelper.py)

## Essential Rules

- Send compact JSON only; PG's parser needs `"`/`["` right after each colon ([Wire format](SPEC.md#wire-format)).
- If Suite Setup cannot prepare the environment (missing setting, server start failure, PG.CMS not connecting), no TC body runs and every TC fails with `CMS TC 미수행 — <reason>` ([SPEC](SPEC.md#when-the-environment-is-not-ready-no-tc-runs-fail)). Put new setup steps inside `Start CMSWEB Session`.
- Never delete `T_CMSWEB_ZONE` rows (read only); Suite Teardown only logs this run's `MSG_ID`s.
- PG.ZONE TCs wait up to `${CMS_ZONE_WAIT}` s (ZONE polls every 30 s). An LM setup problem must not stop Suite Setup: keep it in `${CMS_LM_PROBLEM}`; the ZONE TC adds it when PG.ZONE ends with `F`. No TC checks LM file names (TC-CMS-007 LM upload was removed 2026-12-01) ([ZONE processing](SPEC.md#zone-processing-pgzone--onlinezonevglsftp)).
- Always start the download server. Start an upload receiver (SC, LM) only when the PG cfg address of that side is this tool. A foreign `[CMS] CMSWEB_ADDR` (control, download and FIN together) is only a warning, attached to the accept failure if PG.CMS never connects.
- Never edit PG configuration from the suite. Report mismatches in `Check CMS Prerequisites`. Every PG cfg change the suite needs (required value, mode key, dev value, change log) goes in [PG_CONFIG.md](PG_CONFIG.md), not in SPEC.md.
- Decide every transfer protocol and target only through `Cms Transfer Plan` (`download` `[CMS] CMSWEB_SFTP`, `upload` `[CMS] NWDAF_SFTP`, `lm` `[ZONE] SFTP_YN`). Pass only that section's keys: it refuses foreign keys. Rule: value `strip().upper() == 'Y'` → SFTP, anything else → FTP. A disagreement with PG's source rule is a plan problem, not a silent choice. Never hard-code SFTP-only behaviour in a TC ([FTP or SFTP](SPEC.md#ftp-or-sftp--chosen-from-the-pg-cfg-at-startup)).
- A set TC whose service code has no `T_ZONE_LIST` row skips before the NTI (`Check CMS Service Code`, called by `CMS Set NTI` and `CMS Zone Info`). A lookup error or no lookup is never a SKIP ([Service code check](SPEC.md#service-code-check-skip-when-the-code-is-not-in-cms)).
- SFTP/FTP passwords only from environment variables, never a Robot argument or a committed value:
  - `PG_PWD_CMS_SFTP`: simulator download.
  - `PG_PWD_CMS_SFTP_UPLOAD`: SC receive server.
  - `PG_PWD_CMS_FIN_SSH`: real `pg` account on the tool host, for the FIN check. Optional; defaults to `PG_PWD_CMS_SFTP`.
- Suite Setup starts the download server and prepares the SC side (`Start CMS Upload Server`): it starts a local SC receiver only when `[SC] SC_PRIIP` is this tool (`Cms Is My Address`), logs in to that SC server to check `SC_PATH` (read only) for another IP, and starts nothing when it is empty. SC problems do not stop Suite Setup; they go to `${CMS_SC_PROBLEM}` and only the SC judgments react ([Prerequisites](SPEC.md#prerequisites-pg-configuration--the-suite-never-edits-it)). TC-003–018 are four sets of 4 TCs on real codes, already registered (neither the seed nor the suite writes them), each with a 20-line sample `tests/cms/data/<code>.dat`: 003–006 `TRAP_LTE_EQP_INFO` and 007–010 `TRAP_LTE_EQP_INFO_CO` (dev `ZN100004` RU/LCO, BARO-D: ANS, download + FIN, `T_CMSWEB_ZONE` INSERT, `STATUS`); 011–014 `TRAP_CM_ZONE_SUBWAYZONE_RU` (`ZN100001` RU, subway branch) and 015–018 `TRAP_CM_ZONE_CAMPUS` (`ZN100003` RU, general zone): ANS, download + FIN + `T_CMSWEB_ZONE` INSERT, `T_ZONE_CELL` + `T_ZONE_PCF_NOTI`, `STATUS`. `Cms Zone Cells Expected` picks the subway field positions by `ZONE_CODE`. The INSERT TCs call `Skip Unless SC_FTP_YN` with `N` before sending the NTI; the later TCs skip rather than fail on the startup values (`Skip Unless ZONE Picks Row`, `Skip Unless ZONE Loads Cells` for BARO-D). The `SC_FTP_YN=Y` SC upload is checked only on the ROBOT codes (TC-036–041 below), never on a real code. Running 011–018 replaces real `ZN100001`/`ZN100003` RU cells and sends real PCF Notis and LM uploads. TC-019–041 are the ROBOT `T_ZONE_LIST` flag sets, one NTI per set ([table](SPEC.md#pdb-result-setdata--setfilestatus)): 019–024 `TRAP_ROBOT_ZONE_TEST` (`ZN999990`, SC N/NOTI Y/LM Y/DCG N: ANS, download + FIN, `T_CMSWEB_ZONE` INSERT, `T_ZONE_CELL` from `tests/cms/data/TRAP_ROBOT_ZONE_TEST.dat` (LF line ends, RU LTE format), `T_ZONE_PCF_NOTI`, `STATUS` E); 025–028 `TRAP_ROBOT_ZONE_LM_N` (`ZN999991`, LM N: STATUS E without the LM upload); 029–032 `TRAP_ROBOT_ZONE_DCG` (`ZN999992`, DCG Y: local DCG FIN on the PG host); 033–035 `TRAP_ROBOT_ZONE_NOTI_N` (`ZN999993`, NOTI N: `F`/`Err ZoneCode`, no ZONE TCs); 036–038 `TRAP_ROBOT_ZONE_SC_DCG_N` (`ZN999980`, SC Y: SC gets data + `.FIN`, no `T_CMSWEB_ZONE` row); 039–041 `TRAP_ROBOT_ZONE_SC_DCG_Y` (`ZN999981`, SC Y + DCG Y). ZONE_CODE ranges: SC N `ZN999990`–, SC Y `ZN999980`– (user, 2026-12-10). LM is judged only by `STATUS` E and the RBUS PCF Noti only by `T_ZONE_PCF_NOTI` (user decision). Every download TC calls `PG DCG FIN Should Match` (SSH `find` under `${CMS_PG_LOCAL_DIR}`, read only). The PCF Noti log check (old TC-024, removed 2026-12-08 — keep `ZONE Should Log PCF Noti Send` and its tests) only shows that PG.ZONE *called* the PCF Noti send; its verdict is pinned by `CmsZoneNotiLogTests` — change the tests first. After seeding the SC N codes, PG.ZONE must be restarted (it reads `T_ZONE_LIST` only at startup); the suite never restarts PG. Only `config/db_seed/dev.sql` writes those six `T_ZONE_LIST` rows (an old `TRAP_ROBOT_ZONE_SC` row may remain unused) — the suite never writes `T_ZONE_LIST`, and the seed must not touch real codes. Received files are kept by default; with `${CMS_SC_CLEANUP}=True`, delete only the files named by `${CMS_SC_FILES}` from `${CMS_SC_UPLOAD_DIR}`.
- The simulator serves GET only. Real PG PUTs the `.FIN` to the tool host's real sshd (port 22), so `${CMS_REMOTE_DIR}` must exist there and be writable by `pg` ([File handling](SPEC.md#file-handling)). Keep `${CMS_FIN_MODE}=sshd` for real PG; `simulator` is for a patched or fake PG.
- FIN files are kept by default (`${CMS_FIN_CLEANUP}=False`). When cleanup is on, delete only FIN files matching this run's prefixes (`${CMS_FIN_PREFIXES}`). Never remove other files in the real directory.
- Tests that wait for PG to close the control channel must first call `Cms Should Be Connected`, so an already closed socket fails instead of passing.
- Give every NTI case a unique file name and `dateTime` (`cms_new_case` does this).
- The set TCs share one NTI per set through `CMS Set NTI`; do not call `Send CMS NTI` in them. Test Setup must not clear the file-server history, because later TCs of a set judge the earlier NTI.
- Negative "must not happen" checks observe a bounded window (`${CMS_QUIET_WINDOW}`) by file name, not by count.

## Task-Specific References

| Change | Read first |
|---|---|
| Connection, prerequisites, settings | [Channels](SPEC.md#channels) |
| PG cfg values to change | [PG_CONFIG.md](PG_CONFIG.md) |
| Message fields and order | [Message flow](SPEC.md#message-flow-ccmswebrun) |
| File names, FIN, retries | [File handling](SPEC.md#file-handling) |
| SC (NWDAF) forwarding | [SC forwarding](SPEC.md#sc-nwdaf-forwarding-runsftpsc) |
| PG.ZONE, LM upload, `STATUS` E/F | [ZONE processing](SPEC.md#zone-processing-pgzone--onlinezonevglsftp) |
| DB assertions | [PDB result](SPEC.md#pdb-result-setdata--setfilestatus) |

## Validation

```bash
robot --dryrun -V config/env/dev.py -d results tests/cms/
python -m unittest libraries.tests.test_cms_helper
```

A local peer run needs `paramiko` (present on the 142 test host). Run the suite
against a fake PG client with `--variable REMOTE_CONFIG_ENABLED:False --variable PG_SSH_ENSURE:False --variable PG_HOST:127.0.0.1 --exclude db`.
On 142 use `~/venv/bin/python` (system `python3` has no `paramiko`). For `sshd` mode without the real
`pg` password, start a second local `SftpServer` as the stand-in sshd and point `CMS_FIN_SSH_PORT` at it.
A dry run does not execute Python keyword bodies.
