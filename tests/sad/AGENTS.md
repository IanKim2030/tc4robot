# SAD Agent Instructions

## Required Reading

Read the [shared test guide](../AGENTS.md) and [TC conventions](../TC_CONVENTION.md).
PG.SAD (`SAD201`, `SADMain`) has no socket for the tool. The suite runs the OAM command
`pfmCMD $PKGID 000002 020804 0 <code> D,<arg>` over SSH on the PG host and reads the
SAD201 log. RBUS notis go to `PCF-ROBOT` (T_PCRF_CONN_LIST → tool host, port 8886; on dev an RBUS broker).

## Implementation Files

- Suite: [sad_tests.robot](sad_tests.robot)
- Keywords: [sad_keywords.robot](../../resources/sad_keywords.robot)
- Variables: [sad_variables.robot](../../resources/sad_variables.robot)
- Python: [SadHelper.py](../../libraries/SadHelper.py) · [PdbHelper.py](../../libraries/PdbHelper.py) · [SshHelper.py](../../libraries/SshHelper.py) (min2mdn, log mark/since and the 1005/1006 SMF session · T_PCF_SESSION_NOTI · WORK_ID helpers come from [SrasHelper.py](../../libraries/SrasHelper.py), imported as `SadSmf`)
- Offline tests: [test_sad_helper.py](../../libraries/tests/test_sad_helper.py)

## Essential Rules

- `pfmCMD` always prints `command success!` (`CSADMain::DoCmd` returns 0). Never judge its output; judge the SAD201 log and the PDB (and the RBUS receiver when it is enabled).
- Processing is asynchronous. Wait for the completion line (`Single JOB Normal finished - PDB <MIN> [total / succ]`) or `target empty` with `Wait SAD Log Line`. Never add a `Sleep`.
- `[COMMON] PCRF_SUPPORT` must not be `Y` (PG would read Altibase and send V1000). `Check SAD Prerequisites` stops the suite otherwise. Never edit PG configuration from the suite.
- Use only MINs between `${SAD_MIN_FIRST}` and `${SAD_MIN_LAST}` for 1002 (dev `1090070000`–`1090070500`) and between `${SAD_1003_MIN_FIRST}` and `${SAD_1003_MIN_LAST}` for 1003 (dev `1090071000`–`1090071999`) and between `${SAD_1004_MIN_FIRST}` and `${SAD_1004_MIN_LAST}` for 1004 (dev `1090072000`–`1090072999`) and between `${SAD_1005_MIN_FIRST}` and `${SAD_1005_MIN_LAST}` for 1005 (dev `1090073000`–`1090073999`) and between `${SAD_1006_MIN_FIRST}` and `${SAD_1006_MIN_LAST}` for 1006 (dev `1090074000`–`1090074999`). Suite Setup/Teardown delete every T_SESSION_INFO row of the first three ranges and the T_SMF_SESSION_INFO and T_PCF_SESSION_NOTI rows of the 1005 and 1006 ranges.
- 1003, 1004 and 1006 read a file from `[SAD] FILE_PATH` on the PG host. Create it only with `Write SAD List File` (name `ROBOT_SAD_<TC>.DAT`, removed in Test Teardown); never write other files there.
- 1003 and 1004 end with `DoWorkMinList Normal Finished!` or `Fail!` and a DEBUG `HIST UPDATE SQL[…]` line; wait with `Wait SAD List Finished`.
- 1005 reads only sessions whose DNN is in `[SAD] DNN` (read as `SAD_DNN`, split into `${SAD_DNN_LIST}`). Take DNNs from that list, never hard-code them; `${SAD_DNN_OUT}` must not be in it. 1005 ends with `Min Session Normal Finished! PDB [...]` (no MIN in the line); wait with `Wait SAD 1005 Finished` and judge T_PCF_SESSION_NOTI with the `SadSmf` (SrasHelper) keywords.
- 1006 uses the 1005 lookup over a list file. It ends with `Min List Session Normal Finished! PDB [...]` (note `MDN INSERT(Goldilocks) : G`, with a space) and a HIST line; wait with `Wait SAD 1006 Finished`. One WORK_ID covers the whole file and is taken before the file is opened.
- With `[COMMON] ALTIBASE_USE=Y` PG writes the 1005 and 1006 noti rows to Altibase too. The suite deletes them there only when `PDB_CONNSTR_2` is set (`${SAD_DB_CONN_2}`, as in SRAS); otherwise it warns at Suite Setup.
- SAD201 reads T_PCRF_CONN_LIST and the queue mapping only at startup. After seeding `PCF-ROBOT` or `PCF-ROBOT-VX`, restart SAD201 before running the suite with `stopMP -p SAD201` then `startMP -p SAD201` as the PG user ([Prerequisites](SPEC.md#prerequisites)). Never use `stopMP app` for this.
- On dev, port 8886 of the tool host belongs to an RBUS broker (`nRBusMain`, user pg), so `SAD_RBUS_RECEIVER` stays `False` and results come from the SAD201 log only ([RBUS on dev](SPEC.md#rbus-on-dev)). Turn the receiver on only where 8886 is free.
- The `rbus noti to:` and `RBus Noti Success` lines are DEBUG (141 logs them). They are logged for reference and never asserted.

## Task-Specific References

| Change | Read first |
|---|---|
| Trigger, log lines | [Trigger and log](SPEC.md#trigger-and-log) |
| 1002 processing | [1002 — DoWorkMin](SPEC.md#1002--doworkmin) |
| 1003 processing | [1003 — DoWorkLocalMinList](SPEC.md#1003--doworklocalminlist) |
| 1004 processing | [1004 — DoWorkMinList](SPEC.md#1004--doworkminlist) |
| 1005 processing | [1005 — DoWorkMinSessionSa](SPEC.md#1005--doworkminsessionsa) |
| 1006 processing | [1006 — DoWorkMinSessionListSa](SPEC.md#1006--doworkminsessionlistsa) |
| Seeding and cleanup | [Test data](SPEC.md#test-data) |
| Before a live run | [Prerequisites](SPEC.md#prerequisites) |

## Validation

```bash
python -m robot --dryrun -V config/env/dev.py -d results tests/sad/
python -m unittest discover -s libraries/tests -p 'test_sad_helper.py' -v
```

A live run needs `PG_PWD_PDB_1` and `PG_PWD_SSH`. It writes and deletes T_SESSION_INFO rows
in the test ranges, writes and deletes `ROBOT_SAD_*.DAT` in `[SAD] FILE_PATH`, and runs `pfmCMD` on the PG host.
