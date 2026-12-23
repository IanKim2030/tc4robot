# PG configuration for the CMS suite

The suite never edits the PG configuration. When Suite Setup stops on a PG setting, change
`PG_V2.cfg` (`${PG_CFG_PATH}`, dev `/PG/CFG/PG_V2.cfg` on `${PG_HOST}`) as listed here, restart
`CMS201`, and run the suite again. Record every change in the [change log](#change-log).

Keep all PG cfg changes the CMS suite needs in this file. [SPEC.md](SPEC.md) links here
instead of repeating them.

## How to change

1. Edit the key in `PG_V2.cfg`. A key repeated in a section uses its **last** value, as PG does,
   so change the last occurrence (or remove the earlier ones). The suite's cfg reader logs a
   warning for each repeated key.
2. Restart `CMS201`. PG reads the cfg only at startup.
3. Run the suite. Suite Setup reads the keys over SSH through
   [config/remote_settings.json](../../config/remote_settings.json) (entries with `"targets": ["cms"]`)
   and prints each value with its source. A missing key with a `"pg_default"` is shown as
   `없음 → PG 기본값`.
4. Add a row to the [change log](#change-log).

## Keys that must match the tool

Suite Setup collects every mismatch and fails once, before any NTI is sent.

| Key | Required value | Checked by | Suite Setup message starts with |
|---|---|---|---|
| `[CMS] CMSWEB_ADDR` | `${TOOL_HOST}` or this host's IP (dev `192.168.15.142`), or an address that reaches this tool. Control, download and FIN all use it. The download server starts anyway | `Check CMS Prerequisites` (warning) + `Accept CMS Session` | warning `[CMS] CMSWEB_ADDR=… 는 이 도구(…)의 IP 가 아닙니다 — …`, appended to the accept timeout |
| `[CMS] CMS_SFTP_PORT` | ≥ 1024 in SFTP mode; 22 is the tool host's real sshd. dev `2322` (not `2222`, the UPM receiver) | `Check CMS Prerequisites` | same, `CMS_SFTP_PORT=…` |
| `[CMS] NWDAF_SFTP_PORT` | ≥ 1024 when the SC receiver is local and SFTP | `Start CMS Upload Server` (warning, SC TCs fail) | `SC 수신 서버 전제가 맞지 않습니다 — …` |
| `[CMS] NWDAF_SFTP_PORT` / `NWDAF_FTP_PORT` | Different from the CMSWEB download port | `Start CMS Upload Server` | same |
| `[CMS] NWDAF_FTP_PORT` | Not 21 in FTP mode when the CMSWEB FTP server is moved off 21 by a redirect | `Start CMS Upload Server` | same |
| Any port key | A valid number. PG falls back to its default for `0` or `22abc`; the suite stops instead | Settings report | — |

## Keys that choose a mode

Change these only to test another mode. The suite follows whatever the cfg says.

| Key | Effect | Notes |
|---|---|---|
| `[CMS] CMSWEB_SFTP` | Use `Y` or `N`. Tool: `Y` (spaces and case ignored) → SFTP on `CMS_SFTP_PORT`, anything else → FTP download on 21 with `.FIN` in the same FTP session. PG: only first character `N` → FTP. Another value (empty, `y`, `n`, `X`) makes the two differ → Suite Setup fails | FTP needs port 21 on the tool host — see [FTP or SFTP](SPEC.md#ftp-or-sftp--chosen-from-the-pg-cfg-at-startup) |
| `[CMS] NWDAF_SFTP` | Use `Y` or `N`. `Y` → SC upload by SFTP (`NWDAF_SFTP_PORT`), anything else → FTP (`NWDAF_FTP_PORT`). PG: only first character `N` → FTP. A mismatch goes to `${CMS_SC_PROBLEM}` | Used only for `SC_FTP_YN=Y` codes (TC-038/041, ROBOT codes `TRAP_ROBOT_ZONE_SC_DCG_N`/`_Y`) |
| `[SC] SC_PRIIP` | This tool → the tool runs the SC receiver. Other IP → no server; the suite logs in to that server read-only (`PG_PWD_CMS_SFTP_UPLOAD`), unless `CMS_SC_VERIFY=log`. Empty → no server, SC TCs cannot judge | [SC forwarding](SPEC.md#sc-nwdaf-forwarding-runsftpsc). An SC server that removes files at once needs `CMS_SC_VERIFY=log` in the environment file (stg): the suite then reads PG's `Put` lines from `CMS_LOG` — see [How the SC upload is judged](SPEC.md#how-the-sc-upload-is-judged-cms_sc_verify) |
| `[CMS] SC_PATH` | Directory PG uploads to on the SC | Local mode mounts it onto `${CMS_SC_UPLOAD_DIR}` |
| `[CMS] CMSWEB_PORT` | Port the tool listens on (`${CMS_LISTEN_PORT}`) | — |
| `[CMS] GROUP` / `KEY` | Expected REG `sourceSessionKey` (TC-001) | — |
| `[CMS] CMSWEB_TIMEOUT` | PG closes after this many seconds without a message | Keep it longer than the longest wait (`${CMS_ZONE_WAIT}`, `${CMS_QUIET_WINDOW}`), or TC-044 fails |
| `[ZONE] SFTP_YN` | PG.ZONE LM upload: use `Y` or `N`. `Y` → SFTP; anything else (or missing, PG default `N`) → FTP. PG: only first character `Y` → SFTP, so `y`/`YES` differ → `${CMS_LM_PROBLEM}` | Used only for `LM_FTP_YN=Y` codes (result in TC-006/010/014/018/024; TC-028 is the `LM_FTP_YN=N` code) |
| `[ZONE] SFTP_ADDR` / `SFTP_PORT` / `SFTP_PATH` | LM SFTP target. `SFTP_ADDR` = `${TOOL_HOST}` → the tool runs the LM receiver (port ≥ 1024, different from the CMSWEB and SC ports); other IP → the suite logs in read-only with `PG_PWD_CMS_LM` | Empty or 0 port → PG connects to port 0 (`atoi`, no default): a problem. `SFTP_PATH` must start with `/`. Account compiled in PG (`SYSTEM_TYPE=IN` → `upm_ems`) |
| `[ZONE] ODALM_ACT_ADDR` / `ODALM_PORT` / `ODALM_PATH_01` | LM FTP target (when `SFTP_YN` is not `Y`). Same local/remote rule | Empty or 0 port → PG connects to port 0: a problem. Account `ems` (`SYSTEM_TYPE=IN`) |

The `[ZONE]` keys are all optional for the suite. If one is missing or wrong, Suite Setup only logs a warning
and the LM upload of PG.ZONE fails, so it sets `STATUS='F'` and the `STATUS` TCs (006/010/014/018/024) fail with the reason.
PG.ZONE loads `T_ZONE_LIST` once at startup: after changing `LM_FTP_YN`/`NOTI_YN` or adding a code, restart PG.ZONE too.

**PG.ZONE log level (PCF Noti log check, no TC since 2026-12-08).** The PCF Noti send lines (`## Z <DATE> ...`) are written at DEBUG. With a higher level
the check skips. The level is `[LOG] LOG_LEVEL` (`-3` DEBUG, `-2` INFO, `-1` WARNING, `0` CRITICAL); 141 has `-3`
(read 2026-12-02), so nothing needs changing. The log is `/LOG/RT/SESSION.G_ZONE201.01.<YYYYMMDD>` (`config/env/dev.py`
`CMS_ZONE_LOG`). If the level is raised, the check skips; record any change below.

## Current dev values

PG 141, read 2026-11-24 (last value wins). Re-read before relying on them; the settings report
of a run shows the live values.

| Key | Value |
|---|---|
| `[CMS] CMSWEB_ADDR` | `192.168.15.142` |
| `[CMS] CMSWEB_PORT` | `9980` |
| `[CMS] CMS_SFTP_PORT` | `2322` |
| `[CMS] CMSWEB_TIMEOUT` | `900` |
| `[SC] SC_PRIIP` | `192.168.15.142` |
| `[CMS] NWDAF_SFTP` | `Y` (an earlier line has `N`) |
| `[CMS] NWDAF_SFTP_PORT` | `32001` |
| `[CMS] NWDAF_FTP_PORT` | `32001` |
| `[CMS] SC_PATH` | `/PG/FTP/CMS` |
| `[ZONE]` keys | Not read yet — the first run's settings report shows them |

## Change log

Add a row for every change made to the PG cfg for this suite.

| Date | Host | Key | Old → new | Reason |
|---|---|---|---|---|
| 2026-11-24 | 141 | `[CMS]` / `[SC]` keys above | — → baseline as read | First read when the suite was set up; already pointing at 142. Earlier values not recorded |
