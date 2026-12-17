# AGENTS.md

## Project Overview

A Robot Framework-based regression automation testing tool for PG (PCRF Gateway).

- `tests/`: executable `.robot` suites expressing business scenario flow.
- `resources/`: reusable Robot keywords and shared variables (`.resource`, `*_keywords.robot`, and `*_variables.robot`).
- `libraries/`: Python custom libraries for complex logic, protocols, networking, and database integration. Use this lowercase directory name consistently in imports and documentation.
- `results/`: generated `output.xml`, `log.html`, and `report.html`; excluded from Git.

Hosts (details in [docs/ENVIRONMENTS.md](docs/ENVIRONMENTS.md#hosts)):

- `192.168.15.141` (account `pg`): dev PG process host. Restart one process at a time (`stopMP -p <PROC>` → `startMP -p <PROC>`).
- `192.168.15.142` (account `kky`): regression test host. Robot suites run here; start with `source ~/venv/bin/activate` (it also exports the `PG_PWD_*` secrets), then `cd ~/ROBOT/tc4robot`.
- `172.22.40.2:2222` (rocky8, account `kky`): PG C++ development source under `/home/kky`. Read-only.

Read the target folder's `AGENTS.md` before editing. Folder guides contain local
implementation details; the rules below apply across the repository.

## Commands (Always run before finishing)

Run the mandatory syntax/keyword check after changes. Run the other checks when
applicable to the task, and report unavailable tools or test targets rather than
claiming success. Commands below run from the repository root.

- **Syntax & Keyword Check (required):** `robot --dryrun -V config/env/dev.py -d results tests/`
- **Single Test Run:** `robot -V config/env/dev.py -d results -t "Test Case Name" tests/path/to_suite.robot`
- **Tag-based Regression Run:** `robot -V config/env/dev.py -d results -i regression tests/`
- **Robot Lint & Format:** `robocop check .` / `robotidy .`
- **Python Library Test & Lint:** `pytest libraries/tests/` and `ruff check libraries/`

The explicit variable file is required here. Single-test and tag runs execute real
suite setup/teardown and can access PG, DB, and SSH services; use the selected
environment and the folder's execution guidance. A dry run does not execute Python
keyword bodies or prove runtime correctness.

`regression` tags and the lint/format tools are not currently
configured as a complete validation toolchain. Until configured, use existing test
tags and report the missing checks. Do not install packages or add dependencies
without prior confirmation. Detailed validation belongs in the folder guides and
[development workflow](docs/agent/workflow.md).

## Architecture & Coding Rules

### 1. Robot Framework (`.robot`, `.resource`)

- **Spacing:** separate keywords and arguments with exactly four spaces. Do not use tabs or two-space separators.
- **Separation of responsibilities:** keep business scenario flow in suites. Move nested `IF`/`FOR`, parsing, and repeated or complex logic into resource keywords or Python libraries.
- **Variable naming:** use `${UPPER_SNAKE_CASE}` for global, suite, and shared variables; use `${lower_snake_case}` for local variables.
- **Waiting:** do not introduce fixed `Sleep` calls. Use `Wait Until Keyword Succeeds` to poll an observable state with a bounded timeout.
- **Test independence:** test cases must pass independently of execution order. Clean up created data and sessions in `[Teardown]` or `Suite Teardown`.

### 2. DB Seed Session Lifecycle (`config/db_seed/<env>.sql`)

Sessions that PG reads from the DB are created by the DB seed, not by suites.
Each node run follows this procedure:

1. **Create if absent** — when the node starts, the seed checks each session and inserts only the missing ones. Never overwrite or delete sessions that already existed.
2. **Restart processes** — restart the affected PG processes so that they load the new sessions. Skip this step when nothing was inserted.
3. **Run tests.**
4. **Complete** — the node's tests finish, whether they pass or fail.
5. **Delete created sessions** — delete only the sessions this run inserted in step 1. Pre-existing sessions stay.
6. **Restart processes** — restart the same PG processes so that they drop the deleted sessions. Skip this step when nothing was deleted.

Details, current implementation status, and commands are in [PDB.md](docs/shared/PDB.md#db-setup-seed-before-execution-configdb_seedsql) and [SSH.md](docs/shared/SSH.md#remote-command-after-seed-insert).

### 3. Python Custom Libraries (`libraries/*.py`)

- Add type hints and docstrings to every public keyword function. Type hints must be compatible with Robot argument conversion and the supported Python runtime.
- Prefix internal functions that must not be exposed as Robot keywords with an underscore, such as `_helper`.
- Raise `AssertionError` with a clear failure reason for keyword assertion failures so the cause is visible in `log.html`.

## Boundaries (Do NOT do)

- **Do not change shared variables without impact analysis:** search all references across the repository and identify every affected suite before editing shared variables in `resources/`.
- **Do not bypass failing tests:** never remove or weaken assertions, or add skip tags, merely to make regression tests pass.
- **Do not commit secrets or generated output:** use environment variables or environment configuration for IPs, accounts, and tokens; do not hardcode them in test or library logic. Never commit `results/` contents or tracked plaintext credentials.
- **Never write a password in any document:** not in `*.md`, `SPEC.md`, comments, commit messages, incident logs, or agent memory, even as an example or "temporary" note. Document only the environment variable name (`PG_PWD_*`, `REMOTE_SSH_PWD`) or the local file path. Passwords live in the runner's shell environment (142: `~/venv/bin/activate`) or in a local file outside the repository (dev PC: `~/.tc4robot/remote_ssh_pwd`). If a password appears in a document or in command output, remove it and tell the user so the password can be changed. Details: [docs/ENVIRONMENTS.md](docs/ENVIRONMENTS.md#credentials).
- **Do not add dependencies without prior confirmation:** this includes additions to `requirements.txt` or `pyproject.toml`.
- Preserve existing user changes and keep edits within the requested scope. Documentation edits do not authorize an unrelated suite or protocol redesign.

## Task Completion Checklist

Include the following in the completion report:

1. Changed files and the reason for each main change.
2. A summary of `robot --dryrun` or targeted test results, including checks that could not run.
3. The affected test suites when shared keywords or variables change.
