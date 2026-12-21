# SSH — PG Process Startup and Post-Seed Commands

Two operations execute commands on `${PG_HOST}` through
[libraries/SshHelper.py](../../libraries/SshHelper.py), using different SSH clients.

| Operation | When | Keyword or function | Connection |
|---|---|---|---|
| Ensure PG processes are running | Suite Setup | `Ensure PG Process Running` in [ssh_keywords.robot](../../resources/ssh_keywords.robot) → `ensure_pg_process_running` | System `ssh` through subprocess; no Python package |
| Restart PG processes (default on) | Suite Setup, before the touch | `Restart PG Processes` → `restart_pg_processes` | `paramiko` |
| Commands after seed INSERT | End of `setup/db_seed.robot` | `Run Seed SSH Commands` → `run_remote_command` | `paramiko`; install with `pip install paramiko` |
| Read NAG/PCF ports from PG cfg | Runner before DB seed; Suite Setup for direct Robot CLI | `Load NAG Ports From BNOTI Cfg` → `read_remote_cfg` | System `ssh` (`cat`); no Python package |

Paramiko is imported lazily. It is unnecessary when no rows were inserted, the
command list is empty, or `--no-db-seed-ssh` is set. If an enabled command needs
Paramiko and it is missing, seeding fails with an installation hint.
On Python 3.6, upgrade pip to at least 21.3.1 before installing binary dependencies
(`cryptography`, `bcrypt`, and `pynacl`). Older pip 9 attempted a failing pynacl
source build on Rocky8, as observed on 2026-11-04.

## Account · Authentication

| Variable | Default | Meaning |
|---|---|---|
| `${PG_SSH_USER}` | Empty | Empty skips process startup; dev/stg use `pg` |
| `${PG_SSH_KEY_FILE}` | Empty | Key authentication takes precedence: system `-i`/`BatchMode=yes`, or Paramiko `key_filename` |
| Environment variable `PG_PWD_SSH` | Not set | Password authentication; never pass it as a Robot variable because that exposes it in `log.html` |

Both paths use the same account rules and bypass host-key confirmation through
`StrictHostKeyChecking=no` or Paramiko `AutoAddPolicy`. Password authentication
does not first attempt an SSH key agent.

- System SSH injects the password through OpenSSH's `SSH_ASKPASS`, without
  `sshpass`. The temporary askpass script contains no password literal and is
  deleted immediately after execution.
- Paramiko receives the password directly from `PG_PWD_SSH`, and returns exit
  status, stdout, and stderr through its channel. Connection, banner, and
  authentication timeouts are 10 seconds. The command timeout is
  `${DB_SEED_SSH_TIMEOUT}` (60 seconds).

A previous plaintext password commit is documented under
[environment credentials](../ENVIRONMENTS.md#credentials).

## Ensure PG process startup — `.RUN` touch

Touch `${PG_SSH_RUN_DIR}/<name>.RUN` for each required PG process; the default
directory is `/PG/BIN/PDB_RUN`. Message responses can still return `SC` while a
downstream process is stopped, leaving only DB or notification checks to fail.

| Suite | Required processes | Developer reference |
|---|---|---|
| NAG | `G_BNOTI201`, `G_LRS201`, `CDS201` | [NAG flow](../callflow/nag_callflow.md) |
| PCF | `CDS201` | [PCF flow](../callflow/pcf_callflow.md) |
| LRS | `G_LRS201`, `CDS201` | [LRS flow](../callflow/lrs_callflow.md) |
| CDS | `CDS201`, `P_SDM601`, `R_SDM601`, `SNOTI501`, `BSUBS201`, `RDS601` | [CDS flow](../callflow/cds_callflow.md) |
| RTS | `RTS201`, `P_SDM601`, `SNOTI501` | [RTS flow](../callflow/rts_callflow.md) |
| CMS | `CMS201`, `G_ZONE201` | `${CMS_PROCESS}`, `${CMS_ZONE_PROCESS}` in [cms_variables.robot](../../resources/cms_variables.robot) |

### Restart, then touch — `Restart PG Processes` (default on, all suites above)

A process can stay `Active` while it no longer works. On 2026-12-17 two processes had
lost their PDB link days earlier and never recovered: `R_SDM601` reconnected with
autocommit off and lost every reservation insert (TC-CDS-020), and `G_ZONE201` failed
`ReconnectPdb` and stopped reading `T_CMSWEB_ZONE` (TC-CMS-006). See
[PG_INCIDENTS.md](PG_INCIDENTS.md). So `Ensure PG Process Running` first restarts the
processes, one at a time, so each suite starts with fresh DB connections, and **then** touches
the `.RUN` files:

1. `stopMP -p <name>`, then wait until pfmCLI no longer shows `Active`.
   Sending `startMP` before that may not take effect.
2. `startMP -p <name>`, then wait until it is `Active` with a new PID.
3. A process that was not `Active` to begin with gets `startMP` only.

Each process gets `${PG_PROC_RESTART_WAIT}` (10s) for stop and start together, polling every
`${PG_PROC_RESTART_INTERVAL}` (1s). Shortened from 60s on 2026-12-18: CDS restarts six processes.
`stopMP`/`startMP` return exit code 0 even for an unknown name, so the result is judged
only from pfmCLI. If the new PID is not `Active` within that time, the restart prints a
`[PG] ⚠ 재기동 …` warning and moves on; the final Active check (`${PG_PROC_WAIT}`, 30s) then
fails the setup if the process never comes up. A name missing from pfmCLI raises
`SshEnsureError` at once, and no TC runs. Each restart prints one line, such as
`[PG] 재기동 R_SDM601 — PID 1192293 → 1244369 (11초)`. After any restart the setup
waits `${PG_PROC_RESTART_SETTLE}` (5s) for listeners and DB connections, touches the `.RUN`
files, and waits `${PG_PROC_RESTART_SETTLE}` again.

**The order matters (2026-12-18).** `CDS201` deletes its own `.RUN` at the end of start-up
(`CDS.vGL/CCdsMain.cpp`, `RunFile::Remove`) and creates it again only when a CDS order channel
connects. `G_BNOTI201` treats a missing `CDS201.RUN` as Inactive and answers NAG/PCF Hello with
`9999 Inactive Status`. When the touch came before the restart, the file was gone and all 17 NAG
TCs failed. The second wait gives `G_BNOTI201` time to see the file again (it checks about every 5s).

Suites that receive PCF SBI notifications (CDS, RTS) open the listener **before** the restart.
`SNOTI501` connects to the tool over HTTP/2 as soon as it starts; with no listener it drops
notifications (`PCF[…] is NOT FOUND`) until its next reconnect about 18s later. TC-RTS-001 failed
this way.

Within one suite a process is restarted only once. The NAG suite calls the touch
twice (NAG path, then PCF path), and `CDS201` is not taken down again. Each new suite
restarts its own list again.

Turn it off with `--no-proc-restart` (`PG_PROC_RESTART=False`): for example, to
reproduce or observe a PG defect that only appears in a long-running process.
Restarting hides those defects. It is skipped under the same conditions as the
touch. `config/env/prd.py` sets `PG_PROC_RESTART = False`. The restart takes about
10–15 seconds per process; the CDS list of six adds about a minute.

### Status report and Active check — `Wait PG Processes Active` (all suites)

A touch is only a signal. A process that starts and dies at once is not caught by it
(2026-12-17: `BSUBS201` was `Exit`, so the CDS setup failed later with UPM 10506
`Connection refused`). After the restart and the touch, `Ensure PG Process Running` runs
`${PG_PFM_STATUS_CMD}` (default `. $HOME/.profile; pfmCLI -i 01 -p`) over SSH. It
repeats the check every `${PG_PROC_INTERVAL}` (3s), for up to `${PG_PROC_WAIT}` (30s),
until every required process shows `STATUS=Active`. If one does not, the setup fails
before any socket opens and names the process and its status, such as
`BSUBS201=Exit` or `RDS601=NOT FOUND`. The check is skipped under the same conditions
as the touch, or with `--no-proc-check` (`PG_PROC_CHECK=False`).

The console and `log.html` show a table of every required process: `STATUS`, `PID`,
`RE-CNT` and the start time from `ps -o lstart`. A process that is not Active is
marked `<-- Active 아님`. The table is printed on the first check and on the last
check; while waiting, each retry prints one line.

```
[PG] 프로세스 상태 — pg@192.168.15.141 21:24:35 (확인 1회, 1초 경과)
  PROCESS      STATUS    PID       RE-CNT STARTED
  CDS201       Active    777443    0      12-11 13:40:32
  BSUBS201     Active    1097434   0      12-17 21:18:57
```

Every suite prints this table before its TCs start:

| Suite | Where | Processes |
|---|---|---|
| NAG, PCF, LRS, RTS, CDS, CMS | end of `Ensure PG Process Running` (after touch and restart) | the lists in the table above |
| SAD | `Start SAD Session` | `${SAD_PROCESS}` = `SAD201` |
| SRAS | `Start SRAS Session` | `${SRAS_PROCESS}` = `SRAS201` |
| UPM | Suite Setup, before `Suite UPM Connect` | `${UPM_PROCESS}` = `BSUBS201` (10506; source rocky8 `/home/kky/SRC/DEV/Online/BSUBS.vGL`) |
| NWDAF | Suite Setup, before `Suite NWDAF Connect` | `${NWDAF_PROCESS}` = `G_NWQOS201` (10305 `NW_QOS_PORT`; source rocky8 `NWQOS.vGL` → `G_NWQosMain`. `A_NWQOS201` is the Altibase build, Standby) |

SAD, SRAS, UPM and NWDAF only report and check; they are not touched or restarted, because
their `.RUN` paths are unconfirmed.

The check runs only in the Suite Setup, not before each TC. When it fails, no TC runs:
every TC is reported as FAIL with "Parent suite setup failed".

UPM/NWDAF/SAD/SRAS do not touch or restart because their `.RUN` paths are unconfirmed.
Do not invent paths. NAG/PCF/LRS wait `${PG_SSH_SETTLE}` (default 3 seconds)
after touching the flag before opening sockets: the flag is only a signal, and
PG needs time to start. CDS/RTS perform other setup, including DB access, during that interval.

An empty `${PG_SSH_USER}` or disabled `${PG_SSH_ENSURE}` (`--no-ssh-ensure`)
skips startup. Once configured, a missing `ssh` executable or failed connection
or command raises `SshEnsureError`, failing Suite Setup and preventing TCs from
running against stopped processes.

## Remote command after seed INSERT

If [configuration seeding](PDB.md#db-setup-seed-before-execution-configdb_seedsql)
inserts at least one row across DB1 and DB2, run `${DB_SEED_SSH_CMDS}` in order
to make PG reload its configuration. Each command opens a separate SSH session;
wait `${DB_SEED_SSH_GAP}` between commands.

```python
# config/env/stg.py: enabled
DB_SEED_SSH_ENABLE = True
DB_SEED_SSH_CMDS   = ['stopMP app', 'startMP app']
DB_SEED_SSH_GAP    = '5s'

# config/env/dev.py: disabled; enable for one run with --db-seed-ssh
DB_SEED_SSH_ENABLE = False
```

| Variable | Default | Meaning |
|---|---|---|
| `@{DB_SEED_SSH_CMDS}` | Empty | Empty skips commands |
| `${DB_SEED_SSH_GAP}` | `5s` | Pause between commands, not after the final command |
| `${DB_SEED_SSH_TIMEOUT}` | `60` | Timeout in seconds per command |
| `${DB_SEED_SSH_PREFIX}` | `. $HOME/.profile >/dev/null 2>&1; ` | Put before every command. Non-interactive SSH does not read `.profile`, so without it `stopMP` is not on PATH (stg ksh: `stopMP: not found`, exit 127). |
| `${DB_SEED_SSH_ENABLE}` | `${TRUE}` | dev overrides to False; stg to True. CLI flags `--db-seed-ssh`/`--no-db-seed-ssh` override the environment file. |

No commands run when zero rows were inserted or `--db-seed-check` is enabled.
For enabled commands, an empty `${PG_SSH_USER}` is a failure rather than a skip.
A nonzero remote exit status fails seeding and prevents the main suite execution.

## Read NAG/PCF ports from `BarodNoti.cfg`

The runner resolves ports before DB seed and freezes them for both phases. Direct
Robot CLI runs resolve them in NAG Suite Setup. `cat ${BNOTI_CFG_PATH}` on
`${PG_HOST}` supplies only ports without explicit environment or CLI overrides:

```ini
[Barod.IF]
Barod.IF.Port.PCF=8011 # → ${PCF_PG_PORT}
Barod.IF.Port.NAG=8012 # → ${NAG_PG_PORT}
```

| Variable | Default | Meaning |
|---|---|---|
| `${BNOTI_CFG_PATH}` | `/PG/CFG/BarodNoti.cfg` | Empty skips (`bash run_tests.sh nag --no-bnoti-cfg`) |
| `${BNOTI_CFG_SECTION}` | `Barod.IF` | Section to read |
| `${BNOTI_CFG_KEY_PCF}` / `${BNOTI_CFG_KEY_NAG}` | `Barod.IF.Port.PCF` / `Barod.IF.Port.NAG` | Keys |

An empty `${PG_SSH_USER}` fails enabled remote lookup. Fully overridden ports need
no remote lookup. For remaining ports, keep the defaults from
`nag_variables.robot` / `pcf_variables.robot`. Once enabled, an SSH failure, a
missing section or key, an empty value, or a non-integer value fails configuration resolution.
It never silently falls back: the removed `DynamicVars` looked up a wrong key for
a long time without anyone noticing, because the fallback matched the real value
([ENVIRONMENTS](../ENVIRONMENTS.md)). `#` starts an inline comment.

## Startup Settings Beyond NAG

All runner targets resolve the [remote catalog](../../config/remote_settings.json)
before DB seed. The catalog also maps `PG_V2.cfg [CDS] O_PORT` to `CDS_SCH_PORT`
and `R_PORT` to `CDS_RCH_PORT`. Every resolved value and its source is reported at startup —
see [ENVIRONMENTS.md](../ENVIRONMENTS.md#configuration-report). `PG_CFG_PATH` controls that file path. Confirmed
settings for other nodes can be added through `REMOTE_CONFIG_MAP_PATH`, preserving
CLI > environment > remote > resource-default priority. See the
[startup catalog contract](../ENVIRONMENTS.md#startup-remote-configuration-catalog).
`--no-remote-config` disables all remote reads; an empty SSH account fails an
enabled lookup instead of silently retaining defaults.
