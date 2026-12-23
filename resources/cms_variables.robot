*** Settings ***
Documentation
...    CMSWEB 시뮬레이터 변수 — 도구가 SKT 통합 구성관리 시스템(CMSWEB) 서버 역할을 한다.
...
...    PG.CMS(CmsMain, 프로세스명 CMS201)가 PG_V2.cfg [CMS] CMSWEB_ADDR:CMSWEB_PORT 로
...    접속해 온다. ★ 표시 값은 기동 시 PG_V2.cfg [CMS] 에서 읽어 덮는다
...    (config/remote_settings.json, run_tests.sh cms). 여기 값은 dev(141) 실측 기본값이다.
...    근거: CMS 연동 규격서 v1.9 + PG 소스 Online/CMS.vGL.SFTP/CCMSWeb.cpp — tests/cms/SPEC.md


*** Variables ***
# ════════════════════════════════════════════
# 접속 — 도구가 Listen, PG.CMS 가 접속
# ════════════════════════════════════════════
${CMS_LISTEN_HOST}         0.0.0.0
${CMS_LISTEN_PORT}         9980                   # ★ [CMS] CMSWEB_PORT
${CMS_ALLOWED_PEER_IPS}    ${PG_HOST}             # 이 IP 에서 온 접속만 받는다
${CMS_ACCEPT_TIMEOUT}      40                     # PG 재접속 주기(약 10초)보다 넉넉히
${CMS_RECV_TIMEOUT}        10

# PG 가 접속하려는 주소 — 도구 호스트(${TOOL_HOST})여야 시험이 성립한다.
${CMS_PG_TARGET_ADDR}      ${EMPTY}               # ★ [CMS] CMSWEB_ADDR (비면 확인 생략)

# PG.CMS 세션키 — REG/HBC/ANS 의 sourceSessionKey 로 온다.
${CMS_PG_GROUP}            PGN                    # ★ [CMS] GROUP
${CMS_PG_KEY}              PGN99                  # ★ [CMS] KEY
${CMS_PG_TIMEOUT}          900                    # ★ [CMS] CMSWEB_TIMEOUT — 무수신 시 PG 가 끊는 초
${CMS_PG_USE_SFTP}         Y                      # ★ [CMS] CMSWEB_SFTP — 'Y'(공백·대소문자 무시)면 SFTP, 그 밖은 FTP (Cms Transfer Plan download)

# 도구(CMSWEB) 자신의 세션키 / messageId GROUP(3자리)
${CMS_SRC_GROUP}           CMS
${CMS_SRC_KEY}             CMS
${CMS_MSG_ID_GROUP}        CMS
${CMS_PROCESS}             CMS201                 # .RUN touch 대상 (ST.cfg 이름)
${CMS_ZONE_PROCESS}        G_ZONE201              # T_CMSWEB_ZONE 을 처리하는 PG.ZONE — Suite Setup 에서 함께 touch·재기동

# ════════════════════════════════════════════
# 파일 서버 — 도구가 다운로드 서버, PG.CMS 가 GET 한다
# ════════════════════════════════════════════
# 프로토콜은 기동 시 ${CMS_PG_USE_SFTP}([CMS] CMSWEB_SFTP)로 정한다(Cms Transfer Plan download). PG 소스 규칙('N' 만 FTP)과 갈리면 Suite Setup 실패.
${CMS_SFTP_HOST}           0.0.0.0
${CMS_SFTP_PORT}           2322                   # ★ [CMS] CMS_SFTP_PORT (없으면 PG 기본 22) — SFTP 모드
# FTP 모드 — PG 소스(RunFtpCMS)가 FTP_PORT=21 을 **고정**으로 쓴다(cfg 키 없음).
# 142 의 일반 계정은 1024 미만 포트를 못 연다 → root 로 돌리거나, 21 을 다른 포트로
# 리다이렉트하고 --variable CMS_FTP_PORT:<포트> 로 맞춘다.
${CMS_FTP_HOST}            0.0.0.0
${CMS_FTP_PORT}            21
${CMS_FTP_PASSIVE_PORTS}   ${EMPTY}               # 예: 60000-60050 (비우면 pyftpdlib 임의 포트)
# 계정은 SFTP/FTP 공통(CMSWEB 다운로드 계정). 비밀번호는 환경변수 PG_PWD_CMS_SFTP 로만 받는다.
${CMS_SFTP_USER}           ${EMPTY}               # 환경 파일에서 채운다(dev: pg)
# NTI COLUMN_DATA 의 디렉터리. 시뮬레이터 가상 루트에 만들고(GET), PG 의 FIN 은 도구 호스트
# 실제 파일시스템의 같은 절대 경로로 간다 — 그래서 실제 FIN 계정이 쓸 수 있어야 한다.
# 근거(2026-11-24, 142 조회): pg:x:500:500::/PG, /PG/FTP/CMS = pg:pg drwxr-xr-x(비어 있음).
${CMS_REMOTE_DIR}          /PG/FTP/CMS
${CMS_FILE_BYTES}          128                    # 샘플 파일이 없을 때 만드는 시험 파일 크기(바이트)
# 실제 샘플 파일 디렉터리 — <serviceCode>.dat 가 있으면 그 파일을 그대로 올리고 크기도 실제 크기를 쓴다.
${CMS_DATA_DIR}            ${CURDIR}/../tests/cms/data
${CMS_FIN_TIMEOUT}         30                     # NTI 후 FIN 업로드까지 대기(초)
${CMS_QUIET_WINDOW}        10                     # "안 일어나야 하는" 판정의 관찰 시간(초)
# PG 호스트(${PG_HOST})의 PG.CMS 로컬 수신 디렉터리 — 받은 파일은 <이 디렉터리>/<YYYYMMDD>/ 에 둔다(로그 LOCAL Directory).
# DCG_FTP_YN=Y 면 그 옆에 <이름>.FIN 을 만든다(Make DCG FIN File). 슈트는 SSH(${PG_SSH_USER})로 find 만 한다.
${CMS_PG_LOCAL_DIR}        /PG/FTP/CMS

# ════════════════════════════════════════════
# FIN — PG.CMS 가 GET 성공 후 빈 .FIN 을 PUT 한다
# ════════════════════════════════════════════
# sshd      : 실제 PG 동작. CCMSWeb.cpp RunSFtpCMS 의 SFTPUploader 는 .port() 를 주지 않아
#             SFTP 기본 22(도구 호스트의 실제 sshd)로 올린다. 슈트는 그 sshd 에 SFTP 로 붙어 확인한다.
# simulator : FIN 도 시뮬레이터 SFTP 로 오는 경우(포트를 고친 PG, 가짜 PG).
# ※ FTP 모드(CMSWEB_SFTP=N)는 FIN 을 GET 과 같은 FTP 세션으로 올리므로 기동 시 simulator 로 바뀐다.
${CMS_FIN_MODE}            sshd
${CMS_FIN_SSH_HOST}        127.0.0.1              # 슈트가 도구 호스트(142)에서 돈다 — PG 는 CMSWEB_ADDR:22 로 올린다
${CMS_FIN_SSH_PORT}        22                     # SFTP 기본 포트(DEV/Common SFTPCurlBase.h)
# PG 는 GET 과 FIN PUT 에 같은 CMSWEB 계정(userId_/passWd_)을 쓴다. 슈트의 확인용 비밀번호는
# 환경변수 PG_PWD_CMS_FIN_SSH(도구 호스트 실제 pg 계정) — 없으면 PG_PWD_CMS_SFTP(같은 값, dev 142 확인).
${CMS_FIN_SSH_USER}        ${CMS_SFTP_USER}
${CMS_FIN_CLEANUP}         ${FALSE}               # 기본은 남긴다. ${TRUE} 면 Suite Teardown 이 이번 실행의 FIN 만 지운다

# ════════════════════════════════════════════
# SC(NWDAF) 전달 — SC_FTP_YN='Y' 서비스코드면 PG 가 받은 파일과 .FIN 을 다시 올린다
# ════════════════════════════════════════════
# CCMSWeb::RunSFtpSC — sftp://[SC] SC_PRIIP:[CMS] NWDAF_SFTP_PORT[CMS] SC_PATH/<파일>, 계정 scUserId_.
# NWDAF_SFTP 가 'N' 이면 RunFtpSC — ftp://SC_PRIIP:[CMS] NWDAF_FTP_PORT, CWD SC_PATH 후 PUT(같은 계정).
# dev(141 PG_V2.cfg, 2026-11-24 조회): SC_PRIIP=192.168.15.142, NWDAF_SFTP=Y, NWDAF_SFTP_PORT=32001,
# SC_PATH=/PG/FTP/CMS (중복 키는 마지막 값).
${CMS_SC_SFTP_HOST}        0.0.0.0
${CMS_SC_SFTP_PORT}        32001                  # ★ [CMS] NWDAF_SFTP_PORT (없으면 PG 기본 22)
${CMS_SC_FTP_PORT}         21                     # ★ [CMS] NWDAF_FTP_PORT (없으면 PG 기본 21) — FTP 모드
${CMS_SC_FTP_PASSIVE_PORTS}    ${EMPTY}
${CMS_SC_PG_ADDR}          ${EMPTY}               # ★ [SC] SC_PRIIP — 이 도구면 SC 수신 서버 기동, 다른 IP 면 그 서버 확인, 비면 SC 판정 불가
${CMS_SC_USE_SFTP}         Y                      # ★ [CMS] NWDAF_SFTP — 'Y' 면 SFTP, 그 밖은 FTP (Cms Transfer Plan upload)
${CMS_SC_PATH}             /PG/FTP/CMS            # ★ [CMS] SC_PATH — PG 가 올리는 절대 경로(가상 경로)
# SC_PATH 를 이 실제 디렉터리로 받는다. 비면 임시 디렉터리. dev 는 환경 파일에서 채운다.
${CMS_SC_UPLOAD_DIR}       ${EMPTY}
# 비밀번호는 환경변수 PG_PWD_CMS_SFTP_UPLOAD 로만 받는다.
${CMS_SC_SFTP_USER}        pg
${CMS_SC_TIMEOUT}          60                     # NTI 후 SC 업로드 두 파일까지 대기(초) — GET·FIN 뒤에 온다
${CMS_SC_CLEANUP}          ${FALSE}               # 기본은 SC 로 올라온 데이터 파일·FIN 을 남긴다. ${TRUE} 면 이번 실행 것만 지운다
# SC 업로드 판정 방식 — file: SC 수신 쪽(도구 서버 또는 SC_PRIIP 서버 SC_PATH)의 파일을 본다(크기까지).
# log: PG 호스트의 PG.CMS201 로그(${CMS_LOG})에서 이 시험 파일의 Put 줄을 본다(크기는 못 본다).
# SC 서버가 받은 파일을 바로 처리해 치우는 환경(stg)은 log 로 둔다. 로그는 ${PG_SSH_USER} 로 읽는다.
${CMS_SC_VERIFY}           file
${CMS_LOG}                 /LOG/RT/SESSION.CMS201.01.*    # PG.CMS201 로그(셸 글롭, 날짜별 파일) — CMS_SC_VERIFY=log 일 때 읽는다

# ════════════════════════════════════════════
# ZONE — PG.ZONE 이 T_CMSWEB_ZONE 의 STATUS 'C' 행을 처리한다(Online/ZONE.vGL.SFTP CZone::Run)
# ════════════════════════════════════════════
# 30초(DB_INTERVAL)마다 PACKAGE_ID 가 같고 30분 안에 들어온 'C' 행을 하나 집어 'R' 로 바꾸고,
# 파일을 T_ZONE_CELL 로 올린 뒤 NOTI_YN=Y 면 PCRF Noti, LM_FTP_YN=Y 면 LM(ODALM)으로 업로드한다.
# 끝나면 'E'(정상, IN/DEL/MAIN_CNT 기록), LM 업로드 실패·파일 열기 실패·기동 때 읽은 T_ZONE_LIST 에 코드 없음이면 'F'.
# LM 업로드: [ZONE] SFTP_YN 첫 글자가 'Y' 면 SFTP(SFTP_ADDR:SFTP_PORT, SFTP_PATH), 아니면 FTP
# (ODALM_ACT_ADDR:ODALM_PORT, CWD ODALM_PATH_01, TYPE A). 파일은 `<이름>.DAT` 다음 빈 `<이름>.FIN`.
# 키가 없으면 PG 기본값(SFTP_YN=N, 나머지 빈 값) — LM 설정이 없어도 슈트는 멈추지 않는다(LM 업로드가 실패하면 ZONE STATUS 'F').
${CMS_LM_USE_SFTP}         N                      # ★ [ZONE] SFTP_YN — 'Y' 면 SFTP, 그 밖은 FTP (Cms Transfer Plan lm)
${CMS_LM_SFTP_ADDR}        ${EMPTY}               # ★ [ZONE] SFTP_ADDR
${CMS_LM_SFTP_PORT}        ${EMPTY}               # ★ [ZONE] SFTP_PORT (비면 PG 는 0 으로 붙는다 → 설정 문제, 도구 수신은 22)
${CMS_LM_SFTP_PATH}        ${EMPTY}               # ★ [ZONE] SFTP_PATH
${CMS_LM_FTP_ADDR}         ${EMPTY}               # ★ [ZONE] ODALM_ACT_ADDR
${CMS_LM_FTP_PORT}         ${EMPTY}               # ★ [ZONE] ODALM_PORT (비면 PG 는 0 으로 붙는다 → 설정 문제, 도구 수신은 21)
${CMS_LM_FTP_PATH}         ${EMPTY}               # ★ [ZONE] ODALM_PATH_01
# 계정은 PG 소스에 고정(CZoneEnv.cpp, SYSTEM_TYPE 별) — dev SYSTEM_TYPE=IN: SFTP upm_ems / FTP ems.
# 비밀번호는 환경변수 PG_PWD_CMS_LM 으로만 받는다(도구가 LM 수신 서버면 그 비밀번호만 받는다).
${CMS_LM_SFTP_USER}        upm_ems
${CMS_LM_FTP_USER}         ems
${CMS_LM_HOST}             0.0.0.0                # 도구가 LM 수신 서버일 때 bind 주소
${CMS_LM_FTP_PASSIVE_PORTS}    ${EMPTY}
# LM 경로를 이 실제 디렉터리로 받는다(도구가 LM 수신 서버일 때). 비면 임시 디렉터리.
${CMS_LM_UPLOAD_DIR}       ${EMPTY}
${CMS_ZONE_WAIT}           120                    # NTI 후 ZONE 처리(LM 업로드·STATUS E/F)까지 대기(초) — ZONE 은 30초 주기
# PCF Noti 송신 호출 판정(ZONE Should Log PCF Noti Send, 옛 TC-024 — TC 는 2026-12-08 삭제) — PG 호스트의 PG.ZONE 로그 파일 경로(셸 글롭 허용, 예: 날짜별 파일).
# 비어 있으면(기본) 그 판정은 SKIP 한다. dev 는 config/env/dev.py 가 /LOG/RT/SESSION.G_ZONE201.01.* 로 채운다.
# 송신 줄은 DEBUG 레벨이라 ZONE 로그 레벨이 DEBUG 가 아니면 SKIP 한다. 읽기는 ${PG_SSH_USER}/PG_PWD_SSH 로.
${CMS_ZONE_LOG}            ${EMPTY}

# ════════════════════════════════════════════
# 서비스코드 / PDB
# ════════════════════════════════════════════
# 기본 서비스코드(필드 누락 시험 등). 시드가 T_ZONE_LIST 에 SC_FTP_YN=N, NOTI_YN=Y 로 넣는다.
${CMS_SERVICE_CODE}        TRAP_ROBOT_ZONE_TEST
# T_ZONE_LIST 에 없는 서비스코드 — PG 가 ZONE_CODE='NO', STATUS='F' 로 기록한다.
${CMS_SERVICE_CODE_UNREG}    TRAP_ROBOT_ZONE_UNREG
# 실제 코드 목록 — Suite Setup 이 시작 전에 각 코드의 T_ZONE_LIST 값(SC_FTP_YN 등)을 조회해 보여 준다(막지 않는다).
# PG 는 조회 전에 마지막 '_V..' 를 뗀다(deleteVersion) — 버전 붙은 코드를 넣어도 조회 키는 PG 와 같다.
# NTI 정상 세트 서비스코드는 TC 에 고정돼 있다(TC-003~006 TRAP_LTE_EQP_INFO, TC-007~010 TRAP_LTE_EQP_INFO_CO —
# 둘 다 dev ZN100004(BARO-D) RU/LCO, 샘플 tests/cms/data/<코드>.dat 는 114 zone/ 원본 앞 20줄).
# 이 목록은 시작 전 조회·표시용이다 — TC 의 코드를 바꾸면 여기도 맞춘다. 슈트는 T_ZONE_LIST 를 INSERT/UPDATE 하지 않는다.
@{CMS_SERVICE_CODES_SC}    TRAP_LTE_EQP_INFO    TRAP_LTE_EQP_INFO_CO
# ROBOT 시험 전용 코드(TC 에 고정) — config/db_seed/dev.sql 이 이 여섯 코드만 T_ZONE_LIST 에 넣는다.
# ZONE_CODE 대역: SC_FTP_YN=N 세트 ZN999990~, SC_FTP_YN=Y 세트 ZN999980~ (모두 RU).
#   코드                       ZONE_CODE SC NOTI LM DCG  세트
#   TRAP_ROBOT_ZONE_TEST       ZN999990  N  Y    Y  N    TC-019~024 PG.ZONE 일반 존 처리(셀·PCF NOTI·STATUS E)
#   TRAP_ROBOT_ZONE_LM_N       ZN999991  N  Y    N  N    TC-025~028 LM 업로드 없이 ZONE 처리
#   TRAP_ROBOT_ZONE_DCG        ZN999992  N  Y    N  Y    TC-029~032 로컬 DCG FIN + ZONE 처리
#   TRAP_ROBOT_ZONE_NOTI_N     ZN999993  N  N    N  N    TC-033~035 F/Err ZoneCode, ZONE 미처리
#   TRAP_ROBOT_ZONE_SC_DCG_N   ZN999980  Y  Y    N  N    TC-036~038 SC 전달, T_CMSWEB_ZONE 행 없음
#   TRAP_ROBOT_ZONE_SC_DCG_Y   ZN999981  Y  Y    N  Y    TC-039~041 SC 전달 + 로컬 DCG FIN
# PG.ZONE 이 행을 처리하는 조건은 SC_FTP_YN=N 이고 NOTI_YN=Y. ZONE 은 T_ZONE_LIST 를 기동 때만 읽는다(시드 뒤 재기동).
@{CMS_SERVICE_CODES_ROBOT}    TRAP_ROBOT_ZONE_TEST    TRAP_ROBOT_ZONE_LM_N    TRAP_ROBOT_ZONE_DCG
...                           TRAP_ROBOT_ZONE_NOTI_N    TRAP_ROBOT_ZONE_SC_DCG_N    TRAP_ROBOT_ZONE_SC_DCG_Y
# SC_FTP_YN=Y 세트 코드 — 이 코드의 NTI 는 SC 로 올라올 파일 이름을 ${CMS_SC_FILES}(정리 대상)에 남긴다
@{CMS_SERVICE_CODES_SC_Y}    TRAP_ROBOT_ZONE_SC_DCG_N    TRAP_ROBOT_ZONE_SC_DCG_Y
# PG.ZONE 셀 적재 — 실제 존 코드 세트(TC 에 고정). 시드는 이 코드를 넣거나 바꾸지 않는다(이미 등록된 행을 쓴다).
# 샘플은 공동이용망 연동샘플(2021-08-28)에서 LOCATION_ID 가 겹치지 않는 앞 20줄 — 기대 셀 20건.
#   TRAP_CM_ZONE_SUBWAYZONE_RU  dev ZN100001 RU (지하철 전용 분기) — TC-011~014, tests/cms/data/TRAP_CM_ZONE_SUBWAYZONE_RU.dat
#   TRAP_CM_ZONE_CAMPUS         dev ZN100003 RU (일반 존)          — TC-015~018, tests/cms/data/TRAP_CM_ZONE_CAMPUS.dat
@{CMS_SERVICE_CODES_ZONE}    TRAP_CM_ZONE_SUBWAYZONE_RU    TRAP_CM_ZONE_CAMPUS
# PG.ZONE 이 셀을 적재하지 않는 존 코드(ZoneDefine.hpp ZONECODE_BAROD) — 셀·T_ZONE_PCF_NOTI 판정 대상이 아니다.
${CMS_ZONECODE_BAROD}      ZN100004               # BARO-D — 파싱 없이 UPM Noti·LM 업로드만
${CMS_ZONE_SHOW}           ${TRUE}                # ${FALSE} 면 시작 전 T_ZONE_LIST 조회를 건너뛴다(PDB 없는 가짜 PG 시험)

${CMS_DB_TBL_ZONE}         T_CMSWEB_ZONE
# 행은 MSG_ID + SERVICE_CODE 로 찾는다 — MSG_ID 하나에 행이 2건일 수 있다: PG.CMS 는 ZONE_CODE ZN100003(CAMPUS) 행을 넣은 뒤
# 같은 MSG_ID·DATE 로 TRAP_CM_ZONE_BAND_STYLE(ZN100006) 행을 하나 더 넣는다(CCMSWeb::setData, 파일은 심볼릭 링크).
# SERVICE_CODE 는 PG 와 같이 '_V..' 를 뗀 값(Cms Zone Lookup Code)이다.
${CMS_BAND_STYLE_FROM_ZONE}       ZN100003
${CMS_BAND_STYLE_SERVICE_CODE}    TRAP_CM_ZONE_BAND_STYLE
${CMS_BAND_STYLE_ZONE_CODE}       ZN100006
${CMS_BAND_STYLE_FILE_RE}         ^TRAP_CMS_ZONE_BAND_STYLE_\\d{14}\\.dat$
${CMS_DB_SQL_ZONE_BY_MSG}    SELECT ZONE_CODE, FILE_TYPE, SERVICE_CODE, FILENAME, STATUS, REASON, FILESIZE, IN_CNT, DEL_CNT, MAIN_CNT, DATE FROM T_CMSWEB_ZONE WHERE MSG_ID = ? AND SERVICE_CODE = ?
# SC_FTP_YN=Y 음성 판정용 — 서비스코드와 관계없이 이 MSG_ID 의 행
${CMS_DB_SQL_ZONE_ANY_BY_MSG}    SELECT SERVICE_CODE, ZONE_CODE, STATUS FROM T_CMSWEB_ZONE WHERE MSG_ID = ?
${CMS_DB_SQL_ZONE_LIST}    SELECT SERVICE_CODE, ZONE_CODE, SC_FTP_YN, NOTI_YN, LM_FTP_YN, NVL(DCG_FTP_YN, 'N') AS DCG_FTP_YN FROM T_ZONE_LIST WHERE SERVICE_CODE = ?
# PG.ZONE 이 이 NTI 의 행을 처리하며 넣은 셀·PCF Noti 행 — DATE 는 T_CMSWEB_ZONE.DATE 와 같다(CZone::Run 의 cDate)
${CMS_DB_SQL_ZONE_CELL}    SELECT LOCATION_ID, CUID, BTS_NAME, STATUS, RAT_TYPE FROM T_ZONE_CELL WHERE ZONE_CODE = ? AND FILE_TYPE = ? AND DATE = (SELECT DATE FROM T_CMSWEB_ZONE WHERE MSG_ID = ? AND SERVICE_CODE = ?)
${CMS_DB_SQL_PCF_NOTI}     SELECT ZONE_CODE, RAT_TYPE, TABLE_INFO FROM T_ZONE_PCF_NOTI WHERE ZONE_CODE = ? AND DATE = (SELECT DATE FROM T_CMSWEB_ZONE WHERE MSG_ID = ? AND SERVICE_CODE = ?)
# T_CMSWEB_ZONE 은 조회만 한다 — 슈트는 행을 지우지 않는다(PG 가 넣은 행은 그대로 남긴다).
${CMS_DB_WAIT}             30s
${CMS_DB_WAIT_INTERVAL}    2s

# PG 상태 코드 (CCMSWeb::setFileStatus)
${CMS_STATUS_APPLIED}      C                      # 정상 수집 — REASON 'OK'
# 정상 수집(INSERT) 판정에 허용하는 STATUS — PG.CMS 는 'C'/'OK' 로 넣지만 PG.ZONE 이 곧 'R'(처리 중) →
# 'E'(정상)/'F'(실패) 로 바꾼다(REASON 'OK' 와 FILESIZE 는 그대로). INSERT TC 는 CMS 가 넣은 값만 보고,
# ZONE 처리 결과(E/F)는 ZONE 판정 TC 가 따로 본다.
@{CMS_STATUS_OK}           C    R    E    F
${CMS_STATUS_END}          E                      # ZONE 처리 끝(정상)
@{CMS_STATUS_ZONE_PENDING}    C    R              # ZONE 이 아직 안 집었거나(C) 처리 중(R)
${CMS_STATUS_FAILED}       F                      # 'Err ZoneCode' / 'Err Get File' …
${CMS_STATUS_WAITING}      W                      # 크기 0/불일치 — REASON 'Waiting State'
${CMS_REASON_OK}           OK
${CMS_REASON_ZONE}         Err ZoneCode
${CMS_REASON_WAITING}      Waiting State
