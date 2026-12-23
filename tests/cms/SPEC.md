# CMS (CMSWEB) — Specification

The tool plays **CMSWEB**, SKT's integrated configuration management system (CMS).
PG's CMS process (`CmsMain`, process name `CMS201`) is the client: it connects to
`PG_V2.cfg [CMS] CMSWEB_ADDR:CMSWEB_PORT`, receives file notifications (NTI),
fetches the files from the tool's SFTP simulator, uploads a `.FIN` marker to the
tool host's **real sshd** and records the result in `T_CMSWEB_ZONE`. For a service code with `SC_FTP_YN=Y` it then forwards the file
and a `.FIN` to the SC (NWDAF) server, which the tool also plays.

Sources: CMS interface specification v1.9 and the PG source
`Online/CMS.vGL.SFTP/CCMSWeb.cpp`, `CParseJson.cpp`, `CCMSEnv.cpp`,
`CommonOdbcDefine.hpp` (reference tree on 172.22.40.2, read 2026-11-23).

## Channels

| Channel | Direction | Port (dev, from `PG_V2.cfg [CMS]`) | Notes |
|---|---|---|---|
| Control | PG.CMS → tool (tool listens) | `CMSWEB_PORT` 9980 → `${CMS_LISTEN_PORT}` | 13B header + EUC-KR JSON |
| Files (SFTP) | PG.CMS → tool SFTP simulator | `CMS_SFTP_PORT` (absent → 22) → `${CMS_SFTP_PORT}` | `CMSWEB_SFTP` not `N`. GET data file only |
| Files (FTP) | PG.CMS → tool FTP simulator | 21, fixed in PG source (`FTP_PORT`, no cfg key) → `${CMS_FTP_PORT}` | `CMSWEB_SFTP=N`. GET + `.FIN` PUT in the same session |
| FIN (SFTP) | PG.CMS → tool host real sshd | 22 (no `.port()` in PG) → `${CMS_FIN_SSH_PORT}` | PUT empty `.FIN` as real OS user `pg` |
| SC forward | PG.CMS → tool SC receiver | SFTP: `[CMS] NWDAF_SFTP_PORT` 32001 (absent → 22) → `${CMS_SC_SFTP_PORT}`; FTP: `[CMS] NWDAF_FTP_PORT` (absent → 21) → `${CMS_SC_FTP_PORT}` | PUT data file + `.FIN` (only `SC_FTP_YN=Y`). `NWDAF_SFTP=N` selects FTP |
| Result | PG.CMS → PDB | — | `T_ZONE_LIST` lookup, `T_CMSWEB_ZONE` insert |

### Prerequisites (PG configuration — the suite never edits it)

The download server **always** starts. The upload receivers (SC, LM) start only for an address in the PG cfg
that is **this tool**: equal to `${TOOL_HOST}` or one of this host's IPs (`Cms Is My Address`):

| Side | PG cfg address | This tool | Other IP | Empty |
|---|---|---|---|---|
| Download (GET) + FIN + control | `[CMS] CMSWEB_ADDR` (one key for all three, `CCMSWeb.cpp`) | Start the download server | Still start it (NAT/VIP may route that address here); log a warning. If PG.CMS then never connects, Suite Setup fails with that warning attached | Not checked (remote cfg off, fake PG) |
| SC upload | `[SC] SC_PRIIP` | Start the SC receiver | Start nothing; log in to that server and check `SC_PATH` | Start nothing; SC side unavailable |
| LM upload (PG.ZONE) | `[ZONE] SFTP_ADDR` / `ODALM_ACT_ADDR` | Start the LM receiver | Start nothing; log in and check the path | Start nothing; LM side unavailable |

`Check CMS Prerequisites` runs before any server starts and fails Suite Setup once with every download-side port problem.
An SC or LM problem (empty address, port clash, login failure) does **not** stop the suite: it is kept in
`${CMS_SC_PROBLEM}`/`${CMS_LM_PROBLEM}`. The "no SC upload" check of the `T_CMSWEB_ZONE` INSERT TCs
(005/009/012/016) is skipped with a warning. An LM problem makes PG.ZONE's LM upload fail, so the `STATUS` TCs
(006/010/014/018/024/028/032) see `STATUS='F'` and add the reason.
The required values, the mode keys, the current dev values and the change log are in
[PG_CONFIG.md](PG_CONFIG.md). Keep PG cfg changes there, not here.

### FTP or SFTP — chosen from the PG cfg at startup

One function decides protocol and connection data for each transfer direction:
`Cms Transfer Plan` (`cms_transfer_plan` in CmsHelper, decided 2026-12-23).
`Resolve CMS Settings` calls it for `download` and `upload`, and `Resolve CMS LM Target` calls it for `lm`.
Each direction accepts only the cfg keys of its own section. A key from another section or direction raises
an error, so the similar names in `[CMS]` and `[ZONE]` (`…SFTP_PORT`) cannot mix.

| Direction | Section, flag | SFTP | FTP |
|---|---|---|---|
| `download` (PG.CMS ← CMSWEB) | `[CMS] CMSWEB_SFTP` | `CMS_SFTP_PORT` (empty, 0 or not a number → 22, like PG `strtol`) | 21, fixed in PG source (no cfg key). The tool listens on `${CMS_FTP_PORT}` |
| `upload` (PG.CMS → SC/NWDAF) | `[CMS] NWDAF_SFTP` | `NWDAF_SFTP_PORT` (→ 22) | `NWDAF_FTP_PORT` (→ 21) |
| `lm` (PG.ZONE → UPM/LM) | `[ZONE] SFTP_YN` | `SFTP_ADDR` / `SFTP_PORT` / `SFTP_PATH` | `ODALM_ACT_ADDR` / `ODALM_PORT` / `ODALM_PATH_01` |

**Protocol rule (tool).** The flag value after `strip().upper()` equal to `Y` → SFTP; anything else,
empty included → FTP (user decision, 2026-12-23).
PG's source rules differ, and both are case-sensitive:
- CMS (`CCMSEnv.cpp:276/283`): only a first character `N` means FTP.
- ZONE (`CZone::sendNotiUpm`): only a first character `Y` means SFTP.

For `Y`/`N` the rules agree. For other values (empty, `y`, `n`, `X`, `YES`) the tool and PG could
use different protocols. The plan records that as a *problem* and asks for `Y` or `N` in the cfg.

**Problems and notes.**

| Case | Handling |
|---|---|
| Rule mismatch with PG | Problem |
| CMS port empty / ≤ 0 / not a number | Same default as PG (22/21), note (WARN) |
| CMS port has trailing characters (`2322x`) | Leading digits, like `strtol`, note |
| Port > 65535 | Problem |
| ZONE port empty / ≤ 0 | Problem: PG uses `atoi` with no default, so it connects to port 0. The tool receiver uses 22/21 |
| ZONE address or path empty, address not an IP/host name, SFTP path not starting with `/` | Problem |
| Flag not exactly `Y`/`N` (spaces, lower case) | Note |

Where a problem goes depends on the direction:

| Direction | Problem goes to | Effect |
|---|---|---|
| `download` | `Check CMS Prerequisites` | Suite Setup fails: no TC runs |
| `upload` | `${CMS_SC_PROBLEM}` | Only the SC judgments react |
| `lm` | `${CMS_LM_PROBLEM}` (only when a code has `LM_FTP_YN=Y`) | The ZONE `STATUS` TCs add it to a `F` failure |

Every decision is logged on the console (`[Suite] <direction> <protocol> (...) → <target>`).

| Setting | SFTP | FTP |
|---|---|---|
| CMSWEB download | `Cms Sftp Start` on `${CMS_SFTP_PORT}` | `Cms Ftp Start` on `${CMS_FTP_PORT}` (PG: 21) |
| FIN | Real sshd (`CMS_FIN_MODE=sshd`) | Same FTP session; `CMS_FIN_MODE` is switched to `simulator` |
| SC forward | `Cms Sc Sftp Start` on `${CMS_SC_PORT}` | `Cms Sc Ftp Start` on `${CMS_SC_PORT}` |

`CMS_SFTP_PORT`, `NWDAF_SFTP_PORT`, `NWDAF_FTP_PORT`, `CMSWEB_SFTP` and `NWDAF_SFTP` are catalog entries with
`"pg_default"` (22, 22, 21, `Y`, `Y`). When the key is missing, the report marks it `없음 → PG 기본값`. The three
ports are read as `string` (since 2026-12-23), so a malformed value reaches the plan instead of stopping the run in
`RuntimeConfig`.

The FTP simulator is `FtpServerHelper.FtpServer` (pyftpdlib). It runs on its own IOLoop
so the download and SC servers can run together. Accounts and password environment
variables are the same as for SFTP.

- **Port 21 needs privilege.** On 142, `kky` cannot bind below 1024
  (`ip_unprivileged_port_start=1024`, no sudo), and nothing listens on 21. If binding
  fails, Suite Setup says why. To run FTP mode, either run as root or redirect 21 to an
  unprivileged port (`iptables -t nat -A PREROUTING -p tcp --dport 21 -j REDIRECT
  --to-port 2121`) and pass `--variable CMS_FTP_PORT:2121`. With a redirect, also fix
  the passive range with `CMS_FTP_PASSIVE_PORTS` and open it.
- **ASCII mode.** PG calls `SetAscii` (TYPE A). Generated test files contain no line breaks, so
  ASCII conversion cannot change their size. A real sample file with LF line breaks can
  change size in FTP mode; SFTP mode copies it byte for byte.

**Test data files.** If `tests/cms/data/<SERVICE_CODE>.dat` exists, `Send CMS NTI` uploads that
file unchanged. It also uses the file's real size in the file name (`_<size>.dat`) and as the
expected `FILESIZE`. A code with no sample gets `CMS_FILE_BYTES` (default 128) generated bytes.
`.gitattributes` marks the samples binary so line-ending conversion cannot change their size.
- **Unconfirmed:** how `NLCFTP::GetDir` lists files. Its source is not in the reference
  tree; pyftpdlib supports `NLST`, `LIST` and `MLSD` with a file argument.
- **Unconfirmed — FIN in FTP mode may never arrive.** `RunFtpCMS` only builds the FIN
  name (`makeFinFile`) and calls `FtpWork.Put(cFinFile, …)` without creating a local file;
  `RunFtpSC` creates one first (`makeCheckFile`). If `NLCFTP::Put` fails on a missing local
  file, PG logs `Put Fin File error` and carries on, and TC-004 then fails on the FIN
  wait. The fake PG always uploads an empty FIN, so it cannot show this. Check the PG log
  on the first real FTP run.
- A cfg port that is present but not a valid number (`0`, `22abc`) stops the suite,
  while PG falls back to its default (`strtol` ≤ 0). Fix the cfg value instead.
- In FTP mode `[CMS] NWDAF_FTP_PORT` must not be 21 when the CMSWEB FTP server is moved
  off 21 by a redirect. Both PG uploads would then reach the CMSWEB server. The SC test
  fails with that message.

After changing them, restart `CMS201`. The SFTP accounts must match the ones PG.CMS
uses for its `SYSTEM_TYPE` (compiled into PG, dev `SYSTEM_TYPE=IN`). dev (user-confirmed
2026-11-24): download account `pg` (CMSWEB `userId_`/`passWd_`), upload account `pg`
(SC `scUserId_`/`scPassWd_`), each with its own password.
Give user names in the environment file (`CMS_SFTP_USER`, `CMS_SC_SFTP_USER`) and the
passwords only through environment variables:

| Variable | Use |
|---|---|
| `PG_PWD_CMS_SFTP` | CMSWEB download simulator (GET, SFTP `${CMS_SFTP_PORT}` or FTP `${CMS_FTP_PORT}`). Required. |
| `PG_PWD_CMS_SFTP_UPLOAD` | SC receive server (SFTP `${CMS_SC_SFTP_PORT}` or FTP `${CMS_SC_FTP_PORT}`), started in Suite Setup. Required. |
| `PG_PWD_CMS_FIN_SSH` | Real `pg` OS account on the tool host. The suite logs in to `${CMS_FIN_SSH_HOST}:${CMS_FIN_SSH_PORT}` with it to check, wait for and delete the CMSWEB FIN. Optional: when unset, `PG_PWD_CMS_SFTP` is used, because PG PUTs the FIN with the CMSWEB download account (dev 142: the same password, checked 2026-11-24). |

Each simulator accepts only its own password.

**Unconfirmed — FIN credentials:** in `CCMSWeb.cpp`, `RunSFtpCMS` logs in with the
CMSWEB *download* credentials (`userId_`/`passWd_`) for both the GET and the FIN PUT.
The FIN PUT goes to port 22, so it succeeds only if 142's real `pg` password equals
the download password. If the two differ, every FIN PUT fails and CmsMain exits.

FIN target (`sshd` mode, Suite Setup `Check CMS FIN Target`): the suite logs in as
`${CMS_FIN_SSH_USER}` (default `${CMS_SFTP_USER}`) and checks that `${CMS_REMOTE_DIR}`
exists and is writable. It writes and deletes an empty probe file. Any failure stops
Suite Setup **before** an NTI is sent, because a failed FIN PUT makes CmsMain exit.

dev on 142 (read 2026-11-24 as `kky`): `pg:x:500:500::/PG:/bin/ksh`.
`/PG/FTP/CMS` exists as `pg:pg drwxr-xr-x` and is empty, so `pg` can write there and
`kky` can only read. `/CMS/ROBOT` (the earlier default) does not exist. The default
`${CMS_REMOTE_DIR}` is therefore `/PG/FTP/CMS`. The simulator creates the same
relative path under its virtual root.

Port, session key, timeout, address and FTP/SFTP mode are read at startup from
`PG_V2.cfg [CMS]` through [config/remote_settings.json](../../config/remote_settings.json).
Those entries carry `"targets": ["cms"]`, so other single-node runs do not read them.
The startup configuration report shows the source of each value.

## Wire format

```
Cmd(3) REG|DRG|HBC|NTI|ANS + Length(10, ASCII %010d) + Body(EUC-KR JSON, PG prefixes "\n")
```

**Send compact JSON.** `CParseJson::GetValue` is not a JSON parser. It finds the
key with `strstr` and requires `"` (string) or `["` (array) **immediately after
the colon**. `COLUMN_DATA` must additionally start with `["/`. `"key": "v"` is read
as empty and PG raises `PG_ALARM_CMSWEB_NTI_MSG_ERROR`. `CmsHelper.cms_pack` always
uses `separators=(',', ':')`.

## Message flow (CCMSWeb::Run)

| Step | Sender | Message | PG behavior |
|---|---|---|---|
| Connect | PG | `REG {"sourceSessionKey":[GROUP,KEY]}` | Sent right after connect |
| Register | tool | `REG {"result":"REG_OK"}` | If `result` exists and is not `REG_OK`, PG closes and reconnects (1 s × 10 cycle) |
| Heartbeat | tool | `HBC {"result":"HBC_OK","dateTime":…}` | PG replies `HBC {sourceSessionKey,dateTime,result:"HBC_OK"}` |
| Idle | — | — | No message for `CMSWEB_TIMEOUT` (dev 900 s) → PG closes |
| Notify | tool | `NTI` (Report, `data.COLUMN_DATA:["/dir/file.dat"]`) | PG sends `ANS` **before** validating fields |
| Ack | PG | `ANS {sourceSessionKey,messageId(echo),dateTime,data:"NTI_OK"}` | — |
| Close | PG | `DRG` | Tool answers `DRG {"result":"DRG_OK"}` |

NTI is rejected after ANS (no SFTP) when any of these are empty: `messageType`, `dateTime`, `serviceCode`,
`messageId`, `sourceSessionKey`, `COLUMN_HEAD`. It is also rejected when `COLUMN_DATA` lacks `dat`.
`messageId` is 18 chars: group(3) + `YYMMDDHHMISS` + sequence(3) (dev rows: `CMS261013131458003`).

## File handling

1. PG downloads `sftp://CMSWEB_ADDR:CMS_SFTP_PORT/<dir>/<file>` into `LOCAL_PATH/YYYYMMDD`.
   `<dir>` is the absolute directory from `COLUMN_DATA` (`${CMS_REMOTE_DIR}`).
2. If the name is `<name>_<YYYYMMDDHHMISS>_<size>.dat`, PG renames it to `<name>_<datetime>.dat` and compares sizes.
   On mismatch it retries up to 3 times (`ERR_GET_FILE`). The retries look for the renamed name, so only the first GET hits the tool.
3. On success PG PUTs an empty file to `sftp://CMSWEB_ADDR/<dir>/<fin>`: `<serviceCode>_<NTI dateTime digits>_<GROUP><KEY>_<YYYYMMDDhhmmss>.FIN`.
   The uploader sets no `.port()` (`RunSFtpCMS`, `SFTPUploader`), so libcurl uses SFTP port 22.
   That is the tool host's real sshd, and the file lands in the real `<dir>` as the real `pg` user.
   If the PUT fails, `RunSFtpCMS` returns false. `Run()` then returns false and CmsMain exits
   (`gDoErrExit`) without a `T_CMSWEB_ZONE` row. **This stops the shared PG's CMS process.**
4. `_V..` version suffixes are stripped from `serviceCode` before the zone lookup. The FIN name keeps the original code.

`${CMS_FIN_MODE}` selects where the suite observes the FIN:

| Mode | Use | Check | Cleanup |
|---|---|---|---|
| `sshd` (default) | Real PG | SFTP client to `${CMS_FIN_SSH_HOST}:${CMS_FIN_SSH_PORT}` (127.0.0.1:22) as `${CMS_FIN_SSH_USER}`, listing `${CMS_REMOTE_DIR}` | Kept by default. With `${CMS_FIN_CLEANUP}=True`, Suite Teardown deletes only `.FIN` files that match this run's prefixes; a failure is logged as WARN |
| `simulator` | PG built with the FIN port, a fake PG, or FTP mode (set automatically) | Simulator upload history | Not needed (temp dir, removed when the server stops) |

## PDB result (`setData` / `setFileStatus`)

`T_ZONE_LIST` is looked up by `SERVICE_CODE`: Goldilocks unless `PCRF_SUPPORT=Y`.
`T_CMSWEB_ZONE` always gets a row in Goldilocks, and in Altibase as well when `ALTIBASE_USE=Y`.

| Case | STATUS | REASON | FILESIZE | ZONE_CODE |
|---|---|---|---|---|
| Fetched, zone registered (`NOTI_YN=Y`) | `C` (PG.ZONE then sets `R` → `E`/`F`) | `OK` | actual size | from `T_ZONE_LIST` |
| Size mismatch / not fetched | `W` | `Waiting State` | 0 | from `T_ZONE_LIST` |
| Not registered or `NOTI_YN=N` | `F` | `Err ZoneCode` | 0 | `NO` |
| FIN upload failed | no row, CmsMain exits | — | — | — |

`SC_FTP_YN=Y` forwards the file to the SC server and writes **no** row. See [SC forwarding](#sc-nwdaf-forwarding-runsftpsc).

The suite never INSERTs or UPDATEs `T_ZONE_LIST`. The DB seed (`config/db_seed/dev.sql`, run by `run_tests.sh`
before the suite) upserts only six ROBOT test codes; the real codes are never touched. ZONE_CODE ranges: `SC_FTP_YN=N`
codes `ZN999990`–, `SC_FTP_YN=Y` codes `ZN999980`– (changed 2026-12-10; before that `ZN999999`/`997`/`998`).

| SERVICE_CODE | ZONE_CODE | ZONE_TYPE | SC_FTP_YN | NOTI_YN | LM_FTP_YN | DCG_FTP_YN | Used by |
|---|---|---|---|---|---|---|---|
| `TRAP_ROBOT_ZONE_TEST` | `ZN999990` | RU | N | Y | Y | N | TC-019–024 (PG.ZONE general zone set), default `CMS_SERVICE_CODE` |
| `TRAP_ROBOT_ZONE_LM_N` | `ZN999991` | RU | N | Y | N | N | TC-025–028 (PG.ZONE without the LM upload) |
| `TRAP_ROBOT_ZONE_DCG` | `ZN999992` | RU | N | Y | N | Y | TC-029–032 (local DCG FIN, then PG.ZONE as usual) |
| `TRAP_ROBOT_ZONE_NOTI_N` | `ZN999993` | RU | N | N | N | N | TC-033–035 (`F`/`Err ZoneCode`; PG.ZONE never processes it) |
| `TRAP_ROBOT_ZONE_SC_DCG_N` | `ZN999980` | RU | Y | Y | N | N | TC-036–038 (SC forward: file + `.FIN` to the SC, no `T_CMSWEB_ZONE` row) |
| `TRAP_ROBOT_ZONE_SC_DCG_Y` | `ZN999981` | RU | Y | Y | N | Y | TC-039–041 (SC forward + local DCG FIN) |

`TRAP_ROBOT_ZONE_SC_DCG_N` replaced `TRAP_ROBOT_ZONE_SC` on 2026-12-10. The seed never deletes, so an old
`TRAP_ROBOT_ZONE_SC` row may remain in `T_ZONE_LIST`; nothing uses it. PG.ZONE reads `T_ZONE_LIST` only at startup:
restart it after seeding the `SC_FTP_YN=N` codes (`ZN999990`–`993`), or their rows end `F`.

What each flag does (judged by the TCs above):

| Flag | Y | N | How the suite judges it |
|---|---|---|---|
| `SC_FTP_YN` | PG.CMS uploads the file + `.FIN` to the SC (NWDAF), no `T_CMSWEB_ZONE` row | no SC upload, row written | SC receiver / remote `SC_PATH`; row count by `MSG_ID` |
| `LM_FTP_YN` | PG.ZONE uploads to LM (UPM) | no LM upload | `STATUS='E'` only (user decision 2026-12-10) |
| `DCG_FTP_YN` | PG.CMS makes an empty local `<name>.FIN` right after the CMSWEB FIN | no local FIN | `find ${CMS_PG_LOCAL_DIR} -maxdepth 2` over SSH ([DCG local FIN](#dcg-local-fin-dcg_ftp_yn)) |
| `NOTI_YN` | PG.ZONE sends the PCF Noti (RBUS) | PG.CMS writes `F`/`Err ZoneCode` | `T_ZONE_PCF_NOTI` row only (RBUS cannot be received) |

PG.ZONE processes a row only when `SC_FTP_YN=N` and `NOTI_YN=Y`.
TC-019–041 fail without an NTI if the startup lookup shows different values (seed not run); a ROBOT code with no row skips ([Service code check](#service-code-check-skip-when-the-code-is-not-in-cms)).

TC-003–018 use real codes as they are already registered; neither the seed nor the suite writes them. Each sends a
20-line sample `tests/cms/data/<code>.dat`:

| Code | dev `ZONE_CODE` / type | TC | Sample |
|---|---|---|---|
| `TRAP_LTE_EQP_INFO` | `ZN100004` RU (BARO-D) | 003–006 | 114 `zone/TRAP_LTE_EQP_INFO_20250709160000.DAT`, first 20 lines |
| `TRAP_LTE_EQP_INFO_CO` | `ZN100004` LCO (BARO-D) | 007–010 | 114 `zone/TRAP_LTE_EQP_INFO_CO_20250709170000.DAT`, first 20 lines |
| `TRAP_CM_ZONE_SUBWAYZONE_RU` | `ZN100001` RU (subway branch) | 011–014 | shared-network sample `995_TRAP_CMS_ZONE_SUBWAY_RU_CO_V1`, first 20 lines with distinct `LOCATION_ID` |
| `TRAP_CM_ZONE_CAMPUS` | `ZN100003` RU (general zone) | 015–018 | shared-network sample `997_TRAP_CMS_ZONE_CAMPUS_CO_V1`, first 20 lines with distinct `LOCATION_ID` |

Every set TC skips without an NTI if the code is not registered ([Service code check](#service-code-check-skip-when-the-code-is-not-in-cms)). The later TCs also skip by the startup values
instead of failing: `SC_FTP_YN=Y` or `NOTI_YN=N` → no `T_CMSWEB_ZONE`/PG.ZONE TCs, and a `ZONE_CODE` of `ZN100004`
(BARO-D) → no cell / `T_ZONE_PCF_NOTI` checks (`Skip Unless ZONE Loads Cells`).
Running 011–018 replaces the real `ZN100001` and `ZN100003` RU cells with the 20-line samples, sends real PCF Notis
for both codes and uploads to LM. For a `ZONE_CODE` `ZN100003` row PG.CMS inserts a second row with the same `MSG_ID` and
`DATE`: `TRAP_CM_ZONE_BAND_STYLE` / `ZN100006`, `FILENAME` `TRAP_CMS_ZONE_BAND_STYLE_<processing time>.dat` (a symlink to
the received file; `CCMSWeb::setData`, seen on 141 2026-12-08). PG.ZONE processes it too, so the real `ZN100006` RU cells
are replaced and a `ZN100006` PCF Noti is sent (LM only if its `LM_FTP_YN=Y`). TC-016 checks that row
(`PG Should Record Band Style Copy`). Because one `MSG_ID` can have two rows, every `T_CMSWEB_ZONE` lookup uses
`MSG_ID` + `SERVICE_CODE` (the `_V..`-stripped code). The 5G set (`TRAP_5G_EQP_INFO`) and the BIZ set (`TRAP_CM_ZONE_BIZ`) were removed
on 2026-12-08. The `SC_FTP_YN=Y` SC upload is checked only by the ROBOT SC sets (TC-036–041, `TRAP_ROBOT_ZONE_SC_DCG_N`/`_Y`), so no real code is forwarded.
PG.ZONE reads `T_ZONE_LIST` only at startup: after the seed changes a row (for example `LM_FTP_YN`), restart PG.ZONE.

Before any TC runs, Suite Setup (`Show CMS Zone List`) reads `SC_FTP_YN`, `NOTI_YN` and `ZONE_CODE` and prints them.
It reads the EQP set codes (`CMS_SERVICE_CODES_SC`: `TRAP_LTE_EQP_INFO`, `TRAP_LTE_EQP_INFO_CO`),
the ROBOT codes (`CMS_SERVICE_CODES_ROBOT`) and the real zone codes (`CMS_SERVICE_CODES_ZONE`: `TRAP_CM_ZONE_SUBWAYZONE_RU`, `TRAP_CM_ZONE_CAMPUS`),
from DB1 and, if configured, DB2.

- The values never stop the suite. If PDB is unreachable, Suite Setup logs a warning and starts anyway.
- `CMS_ZONE_SHOW=False` skips the lookup (fake-PG runs without PDB).
- PG strips a trailing `_V...` before the lookup (`deleteVersion`), so a code such as `TRAP_5G_EQP_INFO_V1` reads the `TRAP_5G_EQP_INFO` row.
  The lookup uses the same key.
- PG reads `T_ZONE_LIST` from Altibase when `Pcrf_Support=Y`, otherwise from Goldilocks. TCs judge by the DB1 values.

The TCs use those values as follows:

- **`T_CMSWEB_ZONE` INSERT TCs (005, 009, 012, 016):** each TC first calls `Skip Unless SC_FTP_YN` with `N`. If the value read at startup is `Y` (PG uploads to the SC and writes no row), the TC is skipped before any NTI is sent. Otherwise it sends the NTI, checks the CMSWEB `.FIN`, then:
  - `PG Should Record CMSWEB Zone Row`: the `T_CMSWEB_ZONE` row must match (expected `ZONE_CODE` = the value read at startup). Then the SC side is watched for
    `CMS_QUIET_WINDOW` seconds; the data file and `.FIN` must not arrive (`PG Should Not Upload To SC`).
    The expected row follows `CCMSWeb::setData`:

    | `NOTI_YN` | File size | STATUS | REASON | FILESIZE |
    |---|---|---|---|---|
    | `N` | any | `F` | `Err ZoneCode` | 0 |
    | `Y` | 0 | `W` | `Waiting State` | 0 |
    | `Y` | > 0 | `C`, or `R`/`E`/`F` once PG.ZONE has picked it up (`@{CMS_STATUS_OK}`) | `OK` | real size |

    The INSERT TCs accept any of `C`/`R`/`E`/`F` because PG.ZONE changes `STATUS` within seconds and keeps
    `REASON='OK'` and `FILESIZE`. The ZONE result itself is judged by TC-006/010/014/018/024/028/032 ([ZONE processing](#zone-processing-pgzone--onlinezonevglsftp)).
  - No lookup or a lookup error (PDB unreachable) fails without an NTI; no `T_ZONE_LIST` row skips.

### Service code check (skip when the code is not in CMS)

Order in every set TC: service code check → protocol and connection data
(decided once in Suite Setup, [FTP or SFTP](#ftp-or-sftp--chosen-from-the-pg-cfg-at-startup)) → NTI and transfer.
`CMS Set NTI` calls `Check CMS Service Code` before it sends, and `CMS Zone Info` calls it with `required=True`.
The state comes from the startup lookup (`Cms Service Code Check`, decided 2026-12-23):

| State | Meaning | Set TC without values (`CMS Set NTI` only, e.g. 003/004) | TC that needs values (`CMS Zone Info`) |
|---|---|---|---|
| `found` | `T_ZONE_LIST` row exists | Runs | Runs |
| `missing` | Lookup succeeded, no row | **SKIP**, no NTI. Reason in the SKIP message (report) and a WARN log line | **SKIP** |
| `error` | Lookup query failed (PDB fault, SQL error); kept apart from `missing` (`Cms Zone Lookup Failed`) | Runs, with a WARN line | FAIL |
| `unknown` | Not looked up (`CMS_ZONE_SHOW=False`, PDB connect failed) | Runs (fake-PG runs have no PDB) | FAIL |

A lookup failure is never read as "not registered": an environment fault must not turn into a SKIP.
TC-043 (unregistered code on purpose) uses `Send CMS NTI` directly and is not affected.

The suite never deletes `T_CMSWEB_ZONE` rows; it only reads them. Suite Teardown logs this run's NTI `MSG_ID`s
(`Log CMS Zone Rows Kept`) so the rows PG inserted can be found. Each NTI has a unique `MSG_ID`, so old rows do not affect the checks.

## ZONE processing (PG.ZONE — `Online/ZONE.vGL.SFTP`)

PG.ZONE picks up the rows PG.CMS inserted and finishes them (`CZone::Run`, source read 2026-12-01):

1. Every 30 s (`DB_INTERVAL`) it selects one `T_CMSWEB_ZONE` row with its `PACKAGE_ID`, `STATUS='C'` and
   `DATE` within the last 30 minutes, and sets `STATUS='R'`.
2. It looks the service code up in the `T_ZONE_LIST` map it loaded **at startup** (`SERVICE_CODE`, `ZONE_CODE`,
   `ZONE_TYPE`, `LM_FTP_YN`, `NOTI_YN`). A code added later is unknown until PG.ZONE restarts → `STATUS='F'`.
   **`ZONE_CODE` `ZN100004` is BARO-D** (`ZONECODE_BAROD`): PG.ZONE only does the LM upload (`LM_FTP_YN=Y`)
   and sets `E`/`F` (`sendNotiUpm`). No `T_ZONE_CELL`, no `T_ZONE_PCF_NOTI`, no PCRF notification.
   The EQP set codes on dev (`TRAP_LTE_EQP_INFO`, `TRAP_LTE_EQP_INFO_CO`, TC-003–010) use `ZN100004`, so the steps below are tested
   with the real zone codes `TRAP_CM_ZONE_SUBWAYZONE_RU` (`ZN100001`, TC-011–014) and `TRAP_CM_ZONE_CAMPUS` (`ZN100003`, TC-015–018)
   and the ROBOT codes `TRAP_ROBOT_ZONE_TEST` (`ZN999990`, TC-019–024), `TRAP_ROBOT_ZONE_LM_N` (`ZN999991`, TC-025–028) and `TRAP_ROBOT_ZONE_DCG` (`ZN999992`, TC-029–032).
3. It parses the local file (`LOCAL_PATH/FILENAME`, `|`-separated) into `T_ZONE_CELL` and inserts a
   `T_ZONE_PCF_NOTI` row (`ZONE_CODE`, `RAT_TYPE` `L` — `S` for `FILE_TYPE` `SA`, `TABLE_INFO` `T_ZONE_CELL`, `DATE` = the row's `DATE`).
   `FILE_TYPE` is the `ZONE_TYPE` PG.CMS wrote. For a general zone code and `RU`, one line is
   `f0|f1|CUID|f3|f4|ENB|f6|BTS_NAME|CELL|f9|LTE` (the last field loses its final character, so every line must end with LF):
   `LTE` → `RAT_TYPE` `L`, `LOCATION_ID` `ENB:CELL` (just `ENB` when it is > 1048575); otherwise `W`, `f3:f4:ENB`.
   The subway code `ZN100001` has its own `RU` branch, one field earlier: `f0|f1|f2|CUID|ENB|f5|BTS_NAME|CELL|...`,
   always `RAT_TYPE` `L`, `LOCATION_ID` `ENB:CELL` (just `ENB` when > 1048575). `CELL` is read as an integer, so `02` → `2`.
   A `CUID` longer than 13 characters (`SIZE_CUID_BUFF` 13+1) fails the line; an empty one becomes `0`, an empty name `NULL`.
   A new `LOCATION_ID` is inserted with `STATUS='I'`. An existing one hits a duplicate key and is updated instead
   (`UpdateZoneCellInfo`: `STATUS='M'`, `DATE` moved; `CUID`/`BTS_NAME` keep their old values; only when the old `DATE`
   is more than 2 minutes earlier and `STATUS` is not `D`). Either way the row's `DATE` = the `T_CMSWEB_ZONE` row's `DATE`,
   so a second run of the same file sees `M` (seen 2026-12-01). Re-loading within 2 minutes leaves the old `DATE`. `tests/cms/data/TRAP_ROBOT_ZONE_TEST.dat`, `TRAP_CM_ZONE_CAMPUS.dat` (general) and `TRAP_CM_ZONE_SUBWAYZONE_RU.dat` (subway) follow these formats (a `LOCATION_ID` repeated within one file keeps its first line: the second INSERT hits the duplicate key and the 2-minute condition stops the UPDATE),
   and `Cms Zone Cells Expected` computes the expected rows from the sent file with the same rules (it picks the subway branch by `ZONE_CODE`). Bad lines are counted, not fatal; only a file that cannot be opened → `F`.
   Existing `T_ZONE_CELL` rows of that zone older than 2 minutes become `D`.
4. `NOTI_YN=Y` → PCF/PCRF notification over **RBUS** (`CZoneNotiNew::Send` → `CNotiSender::SendAll` → `CRbusNotiTarget`):
   message type `Z`, versions `V2000` and `V1000`, body = the processing date. Targets come from PDB `T_PCRF_CONN_LIST`
   (`PRI_IP`/`PRI_PORT`, `SEC_IP`/`SEC_PORT`) and `T_PCRF_QUEUE_LIST`. Then the old `Z` `V3850` via `CZoneNoti`, whose
   `SaveSTT` writes `T_NOTI_STAT` (OAMP statistics); the new sender's `SaveSTT` is disabled. Send results are ignored —
   see [PCF Noti delivery](#pcf-noti-delivery-zone-log-no-tc). It is not an SBI (HTTP) notification, so `HttpNotiServer` cannot receive it.
5. `LM_FTP_YN=Y` → LM (ODALM) upload, then `STATUS='F'` if it failed:
   - `[ZONE] SFTP_YN` first character `Y` → SFTP `sftp://SFTP_ADDR:SFTP_PORT SFTP_PATH/<name>.DAT`, then `<name>.FIN`
     (account compiled per `SYSTEM_TYPE`; dev `IN` → `upm_ems`).
   - Otherwise FTP to `ODALM_ACT_ADDR:ODALM_PORT`, `TYPE A`, `CWD ODALM_PATH_01`, same two files (dev `IN` → `ems`).
   - `<name>` is `FILENAME` without its last 4 characters (`.dat`), so `X_20261201100000.dat` → `X_20261201100000.DAT` + `.FIN`.
6. `STATUS='E'`, `REASON='OK'`, with `IN_CNT`/`DEL_CNT`/`MAIN_CNT` from `T_ZONE_CELL`.

Rows PG.CMS wrote as `F` (`NOTI_YN=N`, unregistered) or `W` are never picked up (`GetNewZone` selects `STATUS='C'` only;
only `W` rows can return to `C`, via `UpdateWaitFile`). So a `NOTI_YN=N` code gets no `T_ZONE_CELL`, no `T_ZONE_PCF_NOTI`
and no PCF Noti — inside PG.ZONE, `NOTI_YN` gates only the PCF Noti send, but PG.ZONE never sees the row.
The NOTI_YN=N set (033–035) therefore has no PG.ZONE TCs; "no cells / no `T_ZONE_PCF_NOTI` / status stays `F`" TCs were
dropped on 2026-12-02 because PG.ZONE does not run for such a row. With `SC_FTP_YN=Y` there is no row.
The ZONE TCs therefore skip when `SC_FTP_YN=Y` or `NOTI_YN=N` (`Skip Unless ZONE Picks Row`).

The suite reads the LM target from `PG_V2.cfg [ZONE]` (all optional, see [PG_CONFIG.md](PG_CONFIG.md)).
Suite Setup (`Start CMS LM Server`) prepares the LM side only when a set service code has `LM_FTP_YN=Y`:

| LM address | Mode | Suite Setup |
|---|---|---|
| `${TOOL_HOST}` or this host's IP | `local` | Starts an LM receiver (SFTP or FTP) on the cfg port and mounts the LM path onto `${CMS_LM_UPLOAD_DIR}`, so PG.ZONE's upload succeeds |
| Any other IP | `remote` | Logs in with the LM account (`PG_PWD_CMS_LM`) and checks the path is readable. Writes nothing |

No TC checks the LM file names or sizes. A successful LM upload shows only through the `STATUS` TCs (006/010/014/018/024/028/032): PG.ZONE sets `E` after the upload
and `F` if it failed. The suite must therefore still be running when PG.ZONE uploads (those TCs wait for it).
The LM side is prepared when any looked-up code (set or ROBOT) has `LM_FTP_YN=Y`.

An LM problem (empty address, port clash, login failure) does **not** stop the suite. It is kept in
`${CMS_LM_PROBLEM}`; the `STATUS` TCs (006/010/014/018/024/028/032) add it to their message when PG.ZONE ends with `F`.

**Side effects.** The EQP set codes (`ZN100004`, BARO-D) only trigger the UPM Noti and LM upload. The real zone codes
`ZN100001` (subway RU) and `ZN100003` (CAMPUS RU) replace their real RU cells with the 20-line samples, add `T_ZONE_PCF_NOTI`
rows and send real PCF Notis. Each ROBOT code `ZN999990`–`992`
replaces its own `T_ZONE_CELL` rows (older ones become `D`), adds a `T_ZONE_PCF_NOTI` row and sends a real PCF Noti
for its zone code to every `T_PCRF_CONN_LIST` target. The suite deletes none of these rows.

### PCF Noti delivery (ZONE log, no TC)

The PCF Noti check reads the PG.ZONE log. It was TC-024; that TC was commented out on 2026-12-02 and **removed from the suite on 2026-12-08** (user request; later TCs moved up by one). The keyword `ZONE Should Log PCF Noti Send`, its unit tests and `CMS_ZONE_LOG` stay, so a new TC only has to call the keyword. It judges that the send was **called** for this row,
not that the PCF received it. First reviewed 2026-12-01; re-reviewed against `ZONE.vGL.SFTP` on 2026-12-02.

**Source (`CZone::sendNoti`, CZone.cpp 252–270).** With `NOTI_YN='Y'` PG.ZONE sends two notifications, then goes on to
the LM upload and `STATUS='E'`:

| Order | Sender | Message | Transport | Log line (DEBUG) | Statistics |
|---|---|---|---|---|---|
| 1 | `CZoneNotiNew::Send` → `CNotiSender::SendAll` | `Z` `V2000` + `V1000`, body = `DATE` | RBUS (`T_PCRF_CONN_LIST` / `T_PCRF_QUEUE_LIST`) | `## Z <DATE> / ##Z <DATE>` | none — `SaveSTT` is under `#if 0` since 2021-04-22 |
| 2 | `CZoneNoti::Send` → `CNoti::Send` | `Z` `V3850`, body = `DATE` | old `CNoti` targets | `## Z <DATE>` | `SaveSTT` → `T_NOTI_STAT` |

Both `Send()` return values are ignored, so `STATUS='E'` says nothing about the Noti.

| Way to check | Usable | Why |
|---|---|---|
| `T_CMSWEB_ZONE.STATUS='E'` | No | Set whether or not the sends succeeded |
| `T_NOTI_STAT` | No | Only the old `V3850` sender writes it. Rows are per target, `MSG_TYPE='ZONE'`, cumulative `SEND_SUCC`/`SEND_FAIL`, with no `DATE` or `ZONE_CODE`. It goes to the OAMP statistics (Oracle `OStat` / Vertica `VStat`), not the PDB |
| `T_ZONE_NOTI_STAT` | No | LM FTP results (`TYPE='FTP'`, `CZoneNoti::Add`), not the PCF Noti |
| `T_ZONE_PCF_NOTI` | Partly (TC-023) | The row that drives the Noti; not proof of sending |
| Receive it in the tool | No | Needs an RBUS receiver (`DEV/Common/RBusClient.cpp`) and the tool added to `T_PCRF_CONN_LIST`, a shared PG table every Noti process reads |
| **PG.ZONE log over SSH** | **Yes — send called** | The two DEBUG lines above carry this row's `DATE` |

**Acceptance criteria** (`ZONE Should Log PCF Noti Send` → `Cms Zone Noti Log Verdict`):

1. Wait until PG.ZONE has finished the row (`Wait For ZONE To Finish Row`); take `DATE` from `T_CMSWEB_ZONE`.
2. On `${PG_HOST}`, `grep -F` `${CMS_ZONE_LOG}` for the `MSG_ID` and `## Z <DATE>` (read only, `${PG_SSH_USER}` / `PG_PWD_SSH`).
3. Verdict:

| Verdict | Log evidence | Result |
|---|---|---|
| `NOT_IN_LOG` | No INFO `Get New Zone Info MsgId [<MSG_ID>]` (`CZoneGDB::GetNewZone`) | FAIL — wrong path or rotated file |
| `NO_DEBUG` | Picked, but neither DEBUG `Update New Zone Info MsgId [<MSG_ID>]` nor a send line | SKIP — raise the ZONE log level to DEBUG |
| `NOT_SENT` | DEBUG on, but the new or the old send line is missing | FAIL — names the missing one |
| `SENT` | Both `## Z <DATE> / ##Z <DATE>` and `## Z <DATE>` | PASS |

Lines with another `DATE` do not count. `${CMS_ZONE_LOG}` empty (default) or `${PG_SSH_USER}` empty → SKIP.

**Test-first status (2026-12-02).** The verdict is fixed by unit tests (`CmsZoneNotiLogTests` in
`libraries/tests/test_cms_helper.py`, written before the helper).

**141 log (checked 2026-12-02, read only).** Two processes run: `G_ZONE201` (Goldilocks) and `A_ZONE201` (Altibase).
Only `G_ZONE201` processes `T_CMSWEB_ZONE`; the `A_ZONE201` log has none of the lines above.
The log is `/LOG/RT/SESSION.G_ZONE201.01.<YYYYMMDD>`, one file per day (`[COMMON] FILE_LOG_KEEP_DAYS=5`), so
`config/env/dev.py` sets `CMS_ZONE_LOG = '/LOG/RT/SESSION.G_ZONE201.01.*'` and a run past midnight still finds the line.
`[LOG] LOG_LEVEL=-3` is DEBUG, so the send lines are there. A real row from that day, run through `Cms Zone Noti Log Verdict`, gives `SENT`:

```
[13:12:44:810703][Info   ] CZoneGDB.cpp      :0449| [01] Get New Zone Info MsgId [CMS261202131059003]
[13:12:45:115192][Debug  ] CZoneGDB.cpp      :0566| Update New Zone Info MsgId [CMS261202131059003]
[13:12:45:500340][Debug  ] CZoneNotiNew.cpp  :0009| ## Z 20261202131214 / ##Z 20261202131214
[13:12:45:500415][Debug  ] CZoneNoti.cpp     :0013| ## Z 20261202131214
[13:12:45:955179][Debug  ] CZone.cpp         :0231| End Noti
```

The suite has never run this check against 141.

## SC (NWDAF) forwarding (RunSFtpSC)

Source (2026-11-24): `CCMSWeb::Run` (zone lookup → `RunSFtpSC` → `return true`), `RunSFtpSC`, `makeCheckFile`, `CCMSEnv.cpp`.

1. The source runs the forward after `RunSFtpCMS`. On 141 (2026-12-09 13:44) PG went on to the SC step even after the
   GET failed three times, and the SC upload then failed with `No such file or directory` for the missing local file.
   PG then looks up `T_ZONE_LIST`. If `SC_FTP_YN='Y'`, it calls `RunSFtpSC` when `[CMS] NWDAF_SFTP=Y`, and plain-FTP `RunFtpSC` (`NWDAF_FTP_PORT`) otherwise.
   It then returns **without `setData`**, so no `T_CMSWEB_ZONE` row is written. The return value of `RunSFtpSC` is ignored: an SC failure only raises `PG_ALARM_FILE_PUT_ERROR` and does not stop CmsMain.
2. PG creates an empty `<file without the last 3 chars>FIN` to upload. With `DCG_FTP_YN=N` it is not left in the local
   directory (seen 2026-12-09); with `DCG_FTP_YN=Y` see [DCG local FIN](#dcg-local-fin-dcg_ftp_yn). The file is the renamed `<name>_<datetime>.dat`, so the FIN is `<name>_<datetime>.FIN`.
3. PG uploads `sftp://<[SC] SC_PRIIP>:<[CMS] NWDAF_SFTP_PORT><[CMS] SC_PATH>/<file>`, then the `.FIN`, as `scUserId_`/`scPassWd_` (default port 22 if unset).

The dev values of these keys are in [PG_CONFIG.md](PG_CONFIG.md#current-dev-values).

The tool's SC receiver (`Cms Sc Sftp Start`) listens on `${CMS_SC_SFTP_PORT}`. It mounts the
virtual prefix `${CMS_SC_PATH}` onto the real directory `${CMS_SC_UPLOAD_DIR}` (dev
`/home/kky/ROBOT/cmsweb/upload`, created if missing). Uploads outside the prefix land in a temp root.
Suite Setup prepares the SC side (`Start CMS Upload Server`) together with the download server.
`[SC] SC_PRIIP` decides how:

| `[SC] SC_PRIIP` | Mode | Suite Setup | No-upload check of TC-005/009/012/016 (`SC_FTP_YN=N`) |
|---|---|---|---|
| `${TOOL_HOST}` or this host's IP | `local` | Starts the tool's SC receiver. Port checks: SFTP port ≥ 1024, and different from the download server's port | Receiver history and `${CMS_SC_UPLOAD_DIR}` |
| Any other IP | `remote` | Starts nothing. Logs in to `SC_PRIIP:<NWDAF_SFTP_PORT or NWDAF_FTP_PORT>` with PG's SC account (`CMS_SC_SFTP_USER` + `PG_PWD_CMS_SFTP_UPLOAD`) and checks that `SC_PATH` is readable. Writes nothing | Polls `SC_PATH` on that server for the data file and `.FIN` (same size checks) |

| Empty | `none` | Starts nothing. PG's SC upload has nowhere to go | The no-upload check is skipped with a warning |

A failed check (ports, login, path) does not stop the suite; see [Prerequisites](#prerequisites-pg-configuration--the-suite-never-edits-it).
Fake-PG runs with the remote cfg off must pass `--variable CMS_SC_PG_ADDR:<tool IP>` to get a local SC receiver.

The NTI TCs are split by side:

- TC-004/008 (and 012/016 first) check the CMSWEB side: PG downloaded the file, and the `.FIN` exists in the CMSWEB directory.
- TC-005/009/012/016 check `T_CMSWEB_ZONE` when `SC_FTP_YN=N`, then that nothing arrived at the SC.
- TC-038/041 check the SC side for `SC_FTP_YN=Y` on the ROBOT codes `TRAP_ROBOT_ZONE_SC_DCG_N`/`_Y` (`ZN999980`/`981`): the renamed data file (same size) and the empty `.FIN` arrive (`PG Should Upload File And FIN To SC`), then no `T_CMSWEB_ZONE` row exists for the `MSG_ID` (`PG Should Not Record CMSWEB Zone Row`, read once after the upload, any `SERVICE_CODE`, DB1 and DB2). It fails when the SC side is not ready (`${CMS_SC_PROBLEM}`).
- The real-code sets' INSERT TCs skip when their code has `SC_FTP_YN=Y`.

Files are kept by default. With `${CMS_SC_CLEANUP}=True`, Suite Teardown deletes only the names this
run expected (`${CMS_SC_FILES}`), locally or on the remote SC.

### How the SC upload is judged (`CMS_SC_VERIFY`)

Some SC servers process and remove uploaded files at once (stg, 2026-12-23: `SC_PATH` was always empty).
On those, checking the file on the server fails even when PG uploaded correctly.
The environment file chooses the evidence with `CMS_SC_VERIFY`. Case and spaces are ignored.

| Value | Evidence | Size checked | Used in |
|---|---|---|---|
| `file` (default) | The file on the SC side: the tool's receiver (`local`) or `SC_PATH` on the `SC_PRIIP` server (`remote`) | Yes | dev |
| `log` | `Put` lines for this test's files in the PG.CMS201 log `${CMS_LOG}` (default `/LOG/RT/SESSION.CMS201.01.*`), read over SSH as `${PG_SSH_USER}` | No | stg |

Any other value is an SC problem (`${CMS_SC_PROBLEM}`): TC-038/041 fail and the no-upload check is skipped with a warning.

With `log`:

- Suite Setup does not log in to a remote SC server. A local receiver is still started when `SC_PRIIP` is this tool, so PG has somewhere to upload.
  It fails as an SC problem when `CMS_LOG` or `PG_SSH_USER` is empty.
- Teardown does not clean the remote SC server.
- The rule comes from `CCMSWeb.cpp` (`RunFtpSC` / `RunSFtpSC`):

| Result | Rule |
|---|---|
| Data uploaded | `Put Filename [<data>]` is present and `Put ENB File error [<data>]` is absent. Both paths log this line only after the data `Put` succeeds |
| FIN uploaded | Data uploaded, `Put Filename [<fin>]` is present, and `Put Fin File error [<fin>]` is absent. FTP logs the FIN `Put Filename` line even after a failure, so the error line decides |
| FAIL at once | A named error line for this test's data or FIN |
| FAIL after `${CMS_SC_TIMEOUT}` s | Neither file has its lines. The message adds the last three error lines that carry no file name (`CMSWEB (SC) FTP Open Fail`, `SFTP Upload Error`, `REMOTE Directory error`), as a hint only: they cannot be tied to this test |

- The no-upload check (`SC_FTP_YN=N`) reads the log for `${CMS_QUIET_WINDOW}` s and fails if a `Put` line for this test's data file appears.

## DCG local FIN (DCG_FTP_YN)

PG.CMS reads `NVL(DCG_FTP_YN, 'N')` with the other `T_ZONE_LIST` columns (`CCMSIfGDB.cpp:0108`, 141 log 2026-12-09).
With `Y`, right after the CMSWEB FIN and before the SC step, it logs
`CCMSWeb.cpp:1544 Make DCG FIN File for [/PG/FTP/CMS/<YYYYMMDD>/<name>.dat]` and leaves an empty
`/PG/FTP/CMS/<YYYYMMDD>/<name>.FIN` next to the received file. `<name>.FIN` is the same name the SC gets (`case['sc_fin']`).
Seen on 141 on 2026-12-09 15:40 with `SC_FTP_YN=Y`; that `SC_FTP_YN=N` codes get it too follows from the log position
(before the SC branch) and is confirmed by TC-030 on its first run.

`PG DCG FIN Should Match` runs in every set's download TC (020/026/030/034/037/040). It runs
`find ${CMS_PG_LOCAL_DIR} -maxdepth 2 -name <name>.FIN -printf '%p %s\n'` on `${PG_HOST}` as `${PG_SSH_USER}`:
`Y` → the file appears within `${CMS_FIN_TIMEOUT}` s and is 0 bytes; `N` → it never appears during `${CMS_QUIET_WINDOW}` s
(polled). Without `${PG_SSH_USER}`, `Y` fails and `N` only warns. The suite deletes nothing on the PG host.

## When the environment is not ready, no TC runs (FAIL)

`Prepare CMSWEB` runs every setup step inside `Start CMSWEB Session`. If any step fails, it logs
`[Suite] CMS TC 미수행 — <reason>` at ERROR level and fails Suite Setup with `CMS TC 미수행 — <reason>`.
No TC body runs; every TC is FAIL with `Parent suite setup failed: CMS TC 미수행 — <reason>`, and the
exit code is non-zero. Typical reasons:

- A setting the TCs need is empty (`Check CMS Settings Present` lists them all).
- A password is missing, or the download/upload server cannot start (port in use, no permission).
- PG.CMS does not connect to `${CMS_LISTEN_PORT}` within `${CMS_ACCEPT_TIMEOUT}` s, or sends no REG.
- A PG cfg prerequisite is wrong (`CMSWEB_ADDR`, SC server unreachable) — fix it as in [PG_CONFIG.md](PG_CONFIG.md).


## Test cases

| TC | Check | Tags |
|---|---|---|
| 001 | REG `sourceSessionKey` = cfg GROUP/KEY (received in Suite Setup) | reg |
| 002 | HBC reply fields | hbc |
| 003 / 007 | EQP sets (`TRAP_LTE_EQP_INFO` RU / `TRAP_LTE_EQP_INFO_CO` LCO, dev `ZN100004` BARO-D, 20-line 114 samples). NTI → ANS echoes `messageId`, `NTI_OK` | nti lte (lco) |
| 004 / 008 | SFTP GET + FIN name rule | sftp lte (lco) |
| 005 / 009 | `SC_FTP_YN=N` (else SKIP) — `T_CMSWEB_ZONE` INSERT by `NOTI_YN` and size (F/Err ZoneCode, W/Waiting State, OK), then no SC upload | db lte (lco) |
| 006 / 010 | PG.ZONE result: `STATUS` leaves `C`/`R` within `${CMS_ZONE_WAIT}` s and is `E`/`OK` (BARO-D: UPM Noti + LM upload with `LM_FTP_YN=Y`); `F` fails with likely causes (SKIP when `SC_FTP_YN=Y` or `NOTI_YN=N`) | db zone lte (lco) |
| 011 / 015 | Zone sets (`TRAP_CM_ZONE_SUBWAYZONE_RU`: dev `ZN100001` RU / `TRAP_CM_ZONE_CAMPUS`: dev `ZN100003` RU — real codes, already registered). NTI → ANS; skips before the NTI if the code is not registered | nti zone subway / campus |
| 012 / 016 | `SC_FTP_YN=N` (else SKIP) — download of the 20-line cell file + FIN, then `T_CMSWEB_ZONE` INSERT as in 005, no SC upload; 016 also the `TRAP_CM_ZONE_BAND_STYLE`/`ZN100006` copy row (same `MSG_ID`, `DATE`, size) | sftp db zone subway / campus |
| 013 / 017 | `T_ZONE_CELL` rows = the sample parsed with PG.ZONE's rules for the code (subway branch / general RU; 20 rows), then the `T_ZONE_PCF_NOTI` row (`ZONE_CODE`, `L`, `T_ZONE_CELL`). SKIP when PG.ZONE does not pick the row or the `ZONE_CODE` is BARO-D | db zone subway / campus |
| 014 / 018 | PG.ZONE result `E`/`OK` (includes the LM upload); SKIP when `SC_FTP_YN=Y` or `NOTI_YN=N` | db zone subway / campus |
| 019 | `TRAP_ROBOT_ZONE_TEST` set (`ZN999990`, SC N, NOTI Y, LM Y, DCG N). NTI → ANS; fails before the NTI if any flag or the `ZONE_CODE` differs | nti zone |
| 020 | Download of the cell file + FIN, no local DCG FIN | sftp zone dcg |
| 021 | `T_CMSWEB_ZONE` INSERT (`OK`/size/`ZN999990`, STATUS `C`/`R`/`E`/`F`), no SC upload | db zone |
| 022 | `T_ZONE_CELL` rows = the sample file parsed with PG.ZONE's rules (`LOCATION_ID`, `CUID`, `BTS_NAME`, `RAT_TYPE`, STATUS `I` new or `M` kept). Read once after the `T_CMSWEB_ZONE` row leaves `C`/`R` | db zone |
| 023 | `T_ZONE_PCF_NOTI` row (`ZN999990`, `L`, `T_ZONE_CELL`) — the RBUS PCF Noti is judged by this row only | db zone |
| 024 | PG.ZONE result `E`/`OK` (includes the LM upload, judged by `E` only) | db zone |
| 025 | `TRAP_ROBOT_ZONE_LM_N` set (`ZN999991`, SC N, NOTI Y, LM N, DCG N). NTI → ANS | nti zone lm |
| 026 | Download + FIN, no local DCG FIN | sftp zone lm dcg |
| 027 | `T_CMSWEB_ZONE` INSERT (`OK`/size/`ZN999991`), no SC upload | db zone lm |
| 028 | PG.ZONE result `E`/`OK` without an LM upload | db zone lm |
| 029 | `TRAP_ROBOT_ZONE_DCG` set (`ZN999992`, SC N, NOTI Y, LM N, DCG Y). NTI → ANS | nti zone dcg |
| 030 | Download + FIN, then the local DCG FIN (0 bytes) | sftp zone dcg |
| 031 | `T_CMSWEB_ZONE` INSERT (`OK`/size/`ZN999992`), no SC upload | db zone dcg |
| 032 | PG.ZONE result `E`/`OK` | db zone dcg |
| 033 | `TRAP_ROBOT_ZONE_NOTI_N` set (`ZN999993`, SC N, NOTI N, LM N, DCG N). NTI → ANS | nti zone |
| 034 | Download (128 B generated, no sample) + FIN, no local DCG FIN — PG.CMS downloads before the `T_ZONE_LIST` lookup | sftp zone dcg |
| 035 | `T_CMSWEB_ZONE` INSERT `F`/`Err ZoneCode`/0/`ZN999993`, no SC upload. PG.ZONE never picks an `F` row | db zone |
| 036 | `TRAP_ROBOT_ZONE_SC_DCG_N` set (`ZN999980`, SC Y, NOTI Y, LM N, DCG N). NTI → ANS | nti sc |
| 037 | Download (128 B generated) + FIN, no local DCG FIN | sftp sc dcg |
| 038 | SC receives `<code>_<dateTime>.dat` (same size) + empty `.FIN`, then no `T_CMSWEB_ZONE` row for the `MSG_ID`. The SC wait implies the CMSWEB FIN came first | sc db |
| 039 | `TRAP_ROBOT_ZONE_SC_DCG_Y` set (`ZN999981`, SC Y, NOTI Y, LM N, DCG Y). NTI → ANS | nti sc dcg |
| 040 | Download (128 B generated) + FIN, then the local DCG FIN (0 bytes) | sftp sc dcg |
| 041 | As 038 with `DCG_FTP_YN=Y` | sc db dcg |
| 042 | `serviceCode` missing → ANS only, no GET | nti negative |
| 043 | Unregistered service code → FIN, `F`/`Err ZoneCode`/`NO` | db negative |
| 044 | `REG_NOK` → PG closes and re-registers | reg negative |

No TC sends a 0-byte file. On 2026-11-26 PG (141) did not PUT the FIN for a 0-byte file; the `W`/`Waiting State` row
for size 0 in the table above comes from the source and is unverified.

003–006 (`TRAP_LTE_EQP_INFO`), 007–010 (`TRAP_LTE_EQP_INFO_CO`), 011–014 (`TRAP_CM_ZONE_SUBWAYZONE_RU`),
015–018 (`TRAP_CM_ZONE_CAMPUS`) and the ROBOT flag sets 019–024, 025–028, 029–032, 033–035, 036–038 and 039–041
are sets; 003, 007, 011, 015, 019, 025, 029, 033, 036 and 039 send their set's one NTI.
Each set sends **one** NTI (`CMS Set NTI`): the set's first TC sends it and store the case; the later TCs of the set judge that same NTI.
A TC sends its own NTI only when none is stored for the code (run alone, or the first TC failed before the ANS check passed).
Test Setup therefore does not clear the file-server history; every check looks up this case's unique file name or prefix.
PG either writes `T_CMSWEB_ZONE` (`SC_FTP_YN=N`) or uploads to the SC (`SC_FTP_YN=Y`), never both,
so with `SC_FTP_YN=Y` the `T_CMSWEB_ZONE` and PG.ZONE TCs of a set are skipped, based on the value read in Suite Setup.

044 first checks that the control socket is still open (`Cms Should Be Connected`,
non-blocking `MSG_PEEK`). If PG already closed it, for example because `CMSWEB_TIMEOUT`
is shorter than an earlier quiet window, the test fails instead of passing on the
already closed socket.

Every NTI case uses a unique file name and `dateTime`. Late side effects of an
earlier case therefore cannot satisfy or break a later one.

## Validation status (2026-11-24)

- `libraries/tests/test_cms_helper.py`: wire format, PG parser compatibility (ported `GetValue`), naming, socket receive, `cms_should_be_connected` (socketpair), FIN SFTP client against a local paramiko stand-in for sshd, SC receiver (`SC_PATH` mount, wait for both files, size check, name-only cleanup).
- Fake PG client that follows `CCMSWeb.cpp`, including a `RunSFtpSC` port, on 142 (Py 3.6.8, `~/venv`): `--exclude db`, `CMS_PG_TIMEOUT` 20 s. 8/8 pass in both modes:
  - `simulator`: the FIN goes to the simulator.
  - `sshd`: the FIN goes to a local stand-in sshd.
  - TC-006 (later the `SC_FTP_YN=Y` SC upload TC, removed 2026-12-08): the SC upload landed in `/home/kky/ROBOT/cmsweb/upload` (sshd run) or a temp dir (simulator run), and Teardown removed exactly those two files.
  - The same TC fails alone when `CMS_SC_PG_ADDR` ≠ `TOOL_HOST`.
  - TC-013 (now TC-044, REG_NOK) fails as intended when the fake closes the connection before it.
- **Not tested:** the real sshd path (127.0.0.1:22 as `pg`), because the `pg` password was not available.
  Before the first real run, an operator with `PG_PWD_CMS_FIN_SSH` should run Suite Setup.
  `Check CMS FIN Target` verifies login and write access to `/PG/FTP/CMS`.
- Real PG 141: not run. Its cfg (read 2026-11-24) already points at 142: `CMSWEB_ADDR`, `CMS_SFTP_PORT=2322`, `[SC] SC_PRIIP`, `NWDAF_SFTP=Y/32001`.
  A real run waits for the passwords and an operator check of the FIN credentials (see above).
