# CMS 시험 샘플 파일

`<SERVICE_CODE>.dat` 이름으로 실제 데이터 파일을 둔다(예: `TRAP_LTE_EQP_INFO.dat`).

- `Send CMS NTI` 는 이 파일이 있으면 내용을 그대로 SFTP 서버에 올린다.
  파일명의 크기 자리(`<이름>_<일시>_<크기>.dat`)와 T_CMSWEB_ZONE FILESIZE 기대값도 이 파일의 실제 크기를 쓴다.
- 파일이 없는 서비스코드는 `CMS_FILE_BYTES`(기본 128) 바이트 시험 데이터를 만든다.
- `TRAP_ROBOT_ZONE_TEST.dat` 은 저장소에 있는 PG.ZONE 셀 파일이다(RU LTE 형식, `f0|f1|CUID|f3|f4|ENB|f6|BTS|CELL|f9|LTE`,
  줄 끝 LF, 마지막 줄도 LF 로 끝나야 한다). TC-022 은 이 파일에서 기대 T_ZONE_CELL 행을 계산한다 — 줄을 바꾸면 기대값도 바뀐다.
- `TRAP_ROBOT_ZONE_LM_N.dat`(TC-025~028), `TRAP_ROBOT_ZONE_DCG.dat`(TC-029~032) 는 `TRAP_ROBOT_ZONE_TEST.dat` 과 같은 내용의 복사본이다.
  PG.ZONE 이 적재할 수 있는 셀 파일이 필요해서 두었다. T_ZONE_CELL 은 ZONE_CODE(ZN999991/992)별이라 셀이 겹치지 않는다.
- SC_FTP_YN=Y 코드(`TRAP_ROBOT_ZONE_SC_DCG_N`/`_Y`)와 `TRAP_ROBOT_ZONE_NOTI_N` 은 샘플이 없어 시험 데이터를 만든다(ZONE 이 처리하지 않음).
- TC-003~018 샘플(각 20줄, 원본 바이트 그대로 — CP949, 줄 끝 LF). 실제 등록 코드라 시드·슈트는 T_ZONE_LIST 를 바꾸지 않는다.

  | 파일 | 코드(dev) | TC | 원본 |
  |---|---|---|---|
  | `TRAP_LTE_EQP_INFO.dat` | ZN100004 RU (BARO-D, 파싱 안 함) | 003~006 | 114 `/PG/USER/bong/go/src/pg/cmd/cms/zone/TRAP_LTE_EQP_INFO_20250709160000.DAT` 앞 20줄 |
  | `TRAP_LTE_EQP_INFO_CO.dat` | ZN100004 LCO (BARO-D, 파싱 안 함) | 007~010 | 114 `.../zone/TRAP_LTE_EQP_INFO_CO_20250709170000.DAT` 앞 20줄 |
  | `TRAP_CM_ZONE_SUBWAYZONE_RU.dat` | ZN100001 RU (지하철 분기, 14필드) | 011~014 | 공동이용망 연동샘플 `995_TRAP_CMS_ZONE_SUBWAY_RU_CO_V1_20210828171108_2582252.dat` |
  | `TRAP_CM_ZONE_CAMPUS.dat` | ZN100003 RU (일반 존 LTE, 11필드) | 015~018 | 공동이용망 연동샘플 `997_TRAP_CMS_ZONE_CAMPUS_CO_V1_20210828171301_118569.dat` |

  존 파일 둘은 원본 앞부분에서 LOCATION_ID 가 겹치지 않는 20줄을 골랐다 — TC-013/017 의 기대 셀은 20건이다.
  원본 이름은 `_CO` 지만 PLMN/TAC 컬럼이 없는 RU 형식이라 RU 코드로 보낸다.
- `.gitattributes` 에서 binary 로 지정했다 — 줄바꿈이 바뀌면 크기가 달라진다.
- FTP(TYPE A) 모드에서는 LF 가 CRLF 로 바뀌어 크기가 달라질 수 있다. SFTP 모드는 그대로다.
