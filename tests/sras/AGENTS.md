# SRAS Agent Instructions

## Required Reading

Read the [shared test guide](../AGENTS.md) and [TC conventions](../TC_CONVENTION.md).
The tool is the **client** here (SRAS/NMC); PG.SRAS (`SRAS201`, `rtSrasMain`) is a
single-client TCP server on `PG_V2.cfg [SRAS] SRAS_PORT`.

## Implementation Files

- Suite: [sras_tests.robot](sras_tests.robot)
- Keywords: [sras_keywords.robot](../../resources/sras_keywords.robot)
- Variables: [sras_variables.robot](../../resources/sras_variables.robot)
- Python: [SrasHelper.py](../../libraries/SrasHelper.py) · [PdbHelper.py](../../libraries/PdbHelper.py) · [SshHelper.py](../../libraries/SshHelper.py)
- Offline tests: [test_sras_helper.py](../../libraries/tests/test_sras_helper.py)

## Essential Rules

- Send header and body with **one** `sendall` (`Sras Send Rd` does). PG reads the body with a single non-blocking `recv` 1 ms after the header and closes the connection when the body is incomplete ([PG receive quirks](SPEC.md#pg-receive-quirks)).
- Never send an RD body shorter than 6 bytes or longer than 12012 bytes; PG can crash or overflow. `sras_build_rd_body` refuses both — do not bypass it.
- PG answers RD **before** processing it. Judge DB/log results only after `Wait SRAS Processed` (HR→HA barrier). Never add a `Sleep`.
- `[SRAS] MODE` picks the path: exactly `SA` → SA, anything else (`LTE`, `NSA`) → NSA. Tag `sa` TCs run only in SA mode, tag `nsa` TCs (024–032) only in NSA mode, untagged TCs (001–003, 020) in both; Test Setup skips the rest. Give every new TC the right mode tag.
- Both modes require `[COMMON] PCRF_SUPPORT=N` (PG looks sessions up in Goldilocks = `PDB_CONNSTR`). NSA also needs `[SRAS] OPTION` 1/2/3/A. `Check SRAS Prerequisites` stops the suite otherwise. Never edit PG configuration from the suite.
- Seed sessions only through `Seed SRAS Session(s)`: it pre-deletes the MDN's rows the first time a TC uses it and registers the MDN for `Cleanup SRAS Test Data`.
- Use only MDNs from `${SRAS_MDN_BASE}` (dev `0109006xxxx`) with the index ranges in `sras_variables.robot`. Suite Setup/Teardown delete every session and NOTI row of that range — never point it at real subscribers.
- WORK_ID is shared with SAD201 and is not incremented atomically. Assert "greater than the value before the RD", not "+1".
- History values (T_SRAS_HIST) go to the stat DB, not PDB. TC-020/021 read the `HIST INSERT SUCCESS[...]` line from the PG log over SSH and skip when `${SRAS_LOG}` or `${PG_SSH_USER}` is empty.
- PG serves one client. If another SRAS/NMC client is connected, Suite Setup fails at the first HR.
- TC-018 (`spec-gap`) and TC-023 (`known-issue`) pin current PG behaviour that differs from the spec. Change their expectations only when PG changes.
- NSA TCs judge only the SRAS201 log (FOUND line, send failures, HIST IMS/LTE/DUAL counts); the RBus noti goes to the broker on the tool host, not to the suite. Seed with `Seed SRAS LTE Session` and take APNs from `${SRAS_NSA_APNS}` (from OPTION), never literals ([NSA mode](SPEC.md#nsa-mode-mode--sa)).

## Task-Specific References

| Change | Read first |
|---|---|
| Wire format, result codes | [Wire format](SPEC.md#wire-format) |
| Settings, DB selection | [PG configuration](SPEC.md#pg-configuration-read-at-startup) |
| SA processing, NOTI rows, WORK_ID | [RD processing — SA mode](SPEC.md#rd-processing--sa-mode) |
| NSA (LTE) processing, history counts, broker | [NSA mode](SPEC.md#nsa-mode-mode--sa) |
| MIN limit, duplicates | [Parser and the 999 limit](SPEC.md#parser-and-the-999-limit) |
| Seeding and cleanup | [Test data](SPEC.md#test-data) |
| Spec/code differences | [Spec gaps and known issues](SPEC.md#spec-gaps-and-known-issues) |

## Validation

```bash
robot --dryrun -V config/env/dev.py -d results tests/sras/
python -m unittest discover -s libraries/tests -p 'test_sras_helper.py' -v
```

The offline test runs a fake PG.SRAS (same framing and answer-before-process order).
A live run needs `PG_PWD_PDB_1` (and `PG_PWD_SSH` for TC-020/021); it writes and deletes
test rows in PDB and sends real RD traffic to PG.SRAS.
