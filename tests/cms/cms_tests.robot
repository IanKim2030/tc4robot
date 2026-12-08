*** Settings ***
Documentation
...    CMS(CMSWEB) 연동 기능 검증 — 도구(ROBOT)가 CMSWEB 서버, PG.CMS(CMS201)가 클라이언트
...
...    [테스트 대상]
...    PG.CMS → 도구로 Port:${CMS_LISTEN_PORT}로 접속 (13B 헤더 + EUC-KR JSON, 규격 v1.9)
...    PG.CMS → 도구 파일 서버 (NTI 파일 GET) — [CMS] CMSWEB_SFTP (Y:SFTP, N:FTP) 로 기동 시 고른다
...      SFTP(기본): ${CMS_SFTP_PORT}([CMS] CMS_SFTP_PORT), .FIN 은 도구 호스트 실제 ssh ${CMS_FIN_SSH_PORT}
...      FTP(CMSWEB_SFTP=N): ${CMS_FTP_PORT}(PG.CMS 21포트 고정), .FIN 도 같은 FTP 세션으로 온다
...    PG.CMS → PDB T_CMSWEB_ZONE (처리 결과)
...
...    [전제 — PG 설정, ${PG_HOST} SSH 연결후 설정파일 다운로드 후 적용]
...    PG_V2.cfg 설정 적용: [CMS] CMSWEB_ADDR=${TOOL_HOST}, CMSWEB_SFTP(SFTP 모드), CMS_SFTP_PORT=1024 이상(도구 SFTP 포트).
...    FTP 모드에서는 도구가 무조건 21 을 열어야 한다(root 또는 리다이렉트 + --variable CMS_FTP_PORT).
...    다르면 Suite Setup 이 무엇을 바꿔야 하는지 알려 주고 중단한다.
...    파일 계정(SFTP/FTP 공통) = 환경 파일 CMS_SFTP_USER + 환경변수 PG_PWD_CMS_SFTP(시뮬레이터 다운로드)
...    / PG_PWD_CMS_FIN_SSH(도구 호스트 실제 pg 계정 — FIN 확인, 없으면 PG_PWD_CMS_SFTP). ${CMS_REMOTE_DIR} 는 그 계정이 쓸 수 있어야 한다.
...    T_ZONE_LIST 는 조회만 한다(이미 등록된 행을 쓴다). Suite Setup 이 시작 전에
...    세트 서비스코드(${CMS_SERVICE_CODES_SC}), 실제 존 코드 세트(${CMS_SERVICE_CODES_ZONE}), ROBOT 시험 코드와
...    ${CMS_SERVICE_CODE} 의 SC_FTP_YN 등을 조회해 보여 준다.
...    [서버 기동 — PG 설정의 주소가 이 도구(${TOOL_HOST} 또는 이 호스트의 IP)일 때만 도구가 SFTP/FTP 서버를 띄운다]
...    다운로드 [CMS] CMSWEB_ADDR : 다운로드 서버는 **항상** 띄운다. 제어 채널·GET·FIN 이 모두 이 주소로 가므로 이 도구 IP 가
...                                아니면 경고하고, PG.CMS 가 접속하지 않으면 그 경고와 함께 CMS TC 미수행.
...    SC 업로드 [SC] SC_PRIIP   : 이 도구면 SC 수신 서버 기동 / 다른 IP 면 기동하지 않고 그 서버에 SC 계정으로 접속해 확인
...                                (PG_PWD_CMS_SFTP_UPLOAD) / 비면 기동하지 않음. NWDAF_SFTP='N' 이면 FTP, 아니면 SFTP.
...    LM 업로드 [ZONE] SFTP_ADDR·ODALM_ACT_ADDR : SC 와 같은 규칙(PG_PWD_CMS_LM), LM_FTP_YN=Y 세트 코드가 있을 때만.
...    SC·LM 쪽을 준비하지 못하면 슈트는 계속하고 그 업로드 판정 TC 만 FAIL 한다("업로드 없음" 확인은 경고 후 생략).
...    PG 는 SC_PATH(${CMS_SC_PATH})로 올리고 도구가 SC 수신 서버면 그것을 ${CMS_SC_UPLOAD_DIR} 에 받는다.
...
...    [Suite 정책]
...    Suite Setup    : Prepare CMSWEB (T_ZONE_LIST 값 표시 → REG 수신 → REG_OK 까지). 설정값 없음·
...                     다운로드 서버 기동 실패·PG.CMS 미접속이면 TC 를 수행하지 않고 실패(CMS TC 미수행).
...                     SC·LM 쪽 준비 실패는 슈트를 멈추지 않는다(해당 업로드 판정 TC 만 FAIL)
...    Test Setup     : Check CMS Session (제어 채널 확인 — 파일 서버 이력은 지우지 않음)
...    Suite Teardown : Close CMSWEB (T_CMSWEB_ZONE 행은 지우지 않음 — 이번 실행 MSG_ID 만 로그, FIN·SC 파일도 남김)
...
...    [TC 번호 체계]
...    001       REG 세션키
...    002       HBC HeartBeat
...    003 ~ 006 NTI LTE EQP RU 세트(TRAP_LTE_EQP_INFO, dev ZN100004 RU)
...    007 ~ 010 NTI LTE EQP LCO 세트(TRAP_LTE_EQP_INFO_CO, dev ZN100004 LCO)
...              ANS / CMSWEB 다운로드 → FIN / T_CMSWEB_ZONE INSERT(SC_FTP_YN=N) / STATUS E·F(PG.ZONE — BARO-D 라
...              UPM Noti·LM 업로드만, 셀 적재 없음). 샘플은 114 zone/ 원본 앞 20줄(tests/cms/data/<코드>.dat)
...              (NTI 는 세트당 1번 — 세트 첫 TC 가 보내고 뒤 TC 는 그 NTI 를 이어서 판정, CMS Set NTI)
...              (시작 전 조회한 T_ZONE_LIST 값으로 SKIP 결정: SC_FTP_YN=Y → T_CMSWEB_ZONE·ZONE TC SKIP)
...    011 ~ 014 PG.ZONE 셀 적재 — 지하철 RU 세트(TRAP_CM_ZONE_SUBWAYZONE_RU, dev ZN100001 RU, 이미 등록된 행)
...    015 ~ 018 PG.ZONE 셀 적재 — CAMPUS RU 세트(TRAP_CM_ZONE_CAMPUS, dev ZN100003 RU, 이미 등록된 행)
...              ANS / 다운로드 → FIN·T_CMSWEB_ZONE INSERT / T_ZONE_CELL 적재·T_ZONE_PCF_NOTI / STATUS E·F
...              (샘플은 공동이용망 연동샘플 20줄 — 실제 ZN100001·ZN100003 RU 셀이 바뀌고 PCF Noti·LM 업로드가 나간다.
...               CAMPUS 는 PG.CMS 가 BAND_STYLE(ZN100006) 행을 하나 더 넣어 ZN100006 셀도 바뀐다 — 016 이 그 행을 본다)
...    019 ~ 025 PG.ZONE 일반 존 처리 세트(ROBOT 시험 코드 TRAP_ROBOT_ZONE_TEST: ZN999999, SC_FTP_YN=N, LM_FTP_YN=Y,
...              NOTI_YN=Y — DB 시드) — ANS / 다운로드 → FIN / T_CMSWEB_ZONE INSERT / T_ZONE_CELL 적재 /
...              T_ZONE_PCF_NOTI / (024 PCF Noti 송신 호출 — 일시 비활성) / STATUS E·F
...    026 ~ 028 NOTI_YN=N 세트(ROBOT 시험 코드 TRAP_ROBOT_ZONE_NOTI_N: ZN999997, SC_FTP_YN=N, LM_FTP_YN=N,
...              NOTI_YN=N — DB 시드) — ANS / 다운로드 → FIN / T_CMSWEB_ZONE INSERT(F/Err ZoneCode/0)
...              (PG.ZONE 은 'C' 행만 집으므로 이 행은 처리하지 않는다 — ZONE 판정 TC 없음)
...    029 ~ 031 SC 전달 세트(ROBOT 시험 코드 TRAP_ROBOT_ZONE_SC: ZN999998, SC_FTP_YN=Y, LM_FTP_YN=N,
...              NOTI_YN=Y — DB 시드) — ANS / 다운로드 → FIN / SC 로 파일·FIN 업로드, T_CMSWEB_ZONE 행 없음
...              (PG.CMS 는 SC 로 올리고 setData 없이 끝난다 — 행이 없으니 ZONE 판정 TC 없음)
...    032 ~ 033 NTI 이상 — 필수 필드 누락 / 미등록 서비스코드
...    034       세션 — REG_NOK 재접속

Resource    ../../resources/variables.robot
Resource    ../../resources/common_keywords.robot
Resource    ../../resources/cms_keywords.robot

Suite Setup      Prepare CMSWEB
Suite Teardown   Close CMSWEB
Test Setup       Check CMS Session


*** Test Cases ***

# ════════════════════════════════════════════════════════════════
# 세션 등록 (규격 3.1 / 4.3)
# ════════════════════════════════════════════════════════════════

TC-CMS-001 REG - PG 세션키 확인 → REG_OK
    [Documentation]    접속 직후 PG.CMS 가 보낸 REG 의 sourceSessionKey 가 PG_V2.cfg [CMS] GROUP/KEY 인지 확인한다(Suite Setup 에서 수신).
    [Tags]    cms    reg
    REG Should Carry PG Session Key

# ════════════════════════════════════════════════════════════════
# Heartbeat (규격 3.3 / 4.5)
# ════════════════════════════════════════════════════════════════

TC-CMS-002 HBC - CMSWEB (요청) → PG.CMS (응답) → CMSWEB 응답확인
    [Documentation]    도구(CMSWEB)가 HBC 를 보내면 PG.CMS 가 sourceSessionKey / dateTime / result=HBC_OK 응답을 확인한다.
    [Tags]    cms    hbc
    ${reply}=    Send CMS HBC And Expect Reply
    HBC Reply Should Be Valid    ${reply}

# ════════════════════════════════════════════════════════════════
# NTI 파일 연동 — LTE EQP RU 세트 (TRAP_LTE_EQP_INFO: dev ZN100004 RU, BARO-D)
# 샘플 tests/cms/data/TRAP_LTE_EQP_INFO.dat (114 zone/TRAP_LTE_EQP_INFO_20250709160000.DAT 앞 20줄).
# BARO-D 라 PG.ZONE 은 내용을 읽지 않고 UPM Noti·LM 업로드만 한다 — 셀 판정 TC 없음.
# NTI 는 TC-003 이 1번 보내고 004~006 은 그 NTI 를 이어서 판정한다(CMS Set NTI).
# ════════════════════════════════════════════════════════════════

TC-CMS-003 NTI(LTE EQP RU) - ANS 수신 (messageId 에코, NTI_OK)
    [Documentation]    도구(CMSWEB)가 TRAP_LTE_EQP_INFO NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    이 NTI 가 이 세트(003~006)의 유일한 NTI 다 — 004~006 은 이 NTI 를 이어서 판정한다.
    [Tags]    cms    nti    lte
    CMS Set NTI    TRAP_LTE_EQP_INFO

TC-CMS-004 NTI(LTE EQP RU) - CMSWEB 파일 다운로드 → FIN 생성
    [Documentation]
    ...    PG.CMS 가 CMSWEB 에서 COLUMN_DATA 경로의 파일(tests/cms/data/TRAP_LTE_EQP_INFO.dat)을 ${CMS_FILE_PROTO} 로
    ...    다운로드하고, 같은 디렉터리에 빈 파일 <serviceCode>_<dateTime>_<GROUP><KEY>_<시각>.FIN 이 생겼는지 본다(규격 5.1 / 5.4.2).
    ...    NTI 는 다시 보내지 않고 TC-003 의 NTI 를 판정한다(단독 실행 등으로 없으면 새로 보낸다).
    [Tags]    cms    sftp    lte
    ${case}=    CMS Set NTI    TRAP_LTE_EQP_INFO
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}

TC-CMS-005 NTI(LTE EQP RU) - T_CMSWEB_ZONE INSERT 확인 (SC_FTP_YN=N), SC 업로드 없음
    [Documentation]
    ...    시작 전 조회한 TRAP_LTE_EQP_INFO 의 T_ZONE_LIST.SC_FTP_YN 이 N 일 때만 수행하고, Y 면 SKIP 한다.
    ...    NTI 는 다시 보내지 않고 TC-003 의 NTI 를 판정한다(없으면 새로 보낸다).
    ...    PG.CMS 가 T_CMSWEB_ZONE 에 INSERT 한 행(FILENAME=크기 자리를 뗀 이름, ZONE_CODE=T_ZONE_LIST 값(dev ZN100004),
    ...    SERVICE_CODE, FILESIZE, REASON)을 보고 SC 로 업로드하지 않았는지 본다(SC 쪽을 볼 수 없으면 그 확인만 경고 후 생략).
    ...    NOTI_YN=N → F / 'Err ZoneCode' / 0, NOTI_YN=Y 크기 0 → W / 'Waiting State' / 0,
    ...    NOTI_YN=Y 크기 > 0 → 'OK' / 실제 크기. STATUS 는 PG.ZONE 이 곧 C → R → E/F 로 바꾸므로 넷 다 허용하고,
    ...    ZONE 처리 결과(E/F)는 TC-006 이 본다.
    ...    T_ZONE_LIST 에 등록이 없거나 조회하지 못했으면 FAIL.
    [Tags]    cms    db    lte
    ${zone}=    CMS Zone Info    TRAP_LTE_EQP_INFO
    Skip Unless SC_FTP_YN    ${zone}    N
    ${case}=    CMS Set NTI    TRAP_LTE_EQP_INFO
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Record CMSWEB Zone Row    ${case}    ${zone}

TC-CMS-006 NTI(LTE EQP RU) - T_CMSWEB_ZONE STATUS 처리 결과 확인 (E: 정상, F: 실패)
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 T_CMSWEB_ZONE 행을 처리한 결과 STATUS 가 'E'(정상)인지 본다. ZONE 은 30초마다
    ...    'C' 행을 집어 'R' 로 바꾸고, 끝나면 'E'(IN_CNT/DEL_CNT/MAIN_CNT 기록) 또는 'F' 로 바꾼다.
    ...    'F' 면 원인 후보(LM 업로드 실패, 파일 열기 실패, ZONE 이 기동 때 읽은 T_ZONE_LIST 에 코드 없음)와 함께 FAIL.
    ...    LM_FTP_YN=Y 면 ZONE 이 LM 업로드를 마친 뒤 STATUS 를 바꾸므로, 'E' 는 LM 업로드 성공도 뜻한다
    ...    (LM 수신 쪽은 Suite Setup 이 준비한다 — 파일명·크기는 따로 보지 않는다).
    ...    SC_FTP_YN=Y(행 없음)·NOTI_YN=N(ZONE 이 집지 않음)이면 SKIP.
    ...    NTI 는 다시 보내지 않고 TC-003 의 NTI 를 판정한다(없으면 새로 보낸다).
    [Tags]    cms    db    zone    lte
    ${zone}=    CMS Zone Info    TRAP_LTE_EQP_INFO
    Skip Unless ZONE Picks Row    ${zone}
    ${case}=    CMS Set NTI    TRAP_LTE_EQP_INFO
    ZONE Should Finish CMSWEB Zone Row    ${case}

# ════════════════════════════════════════════════════════════════
# NTI 파일 연동 — LTE EQP LCO 세트 (TRAP_LTE_EQP_INFO_CO: dev ZN100004 LCO, BARO-D)
# 샘플 tests/cms/data/TRAP_LTE_EQP_INFO_CO.dat (114 zone/TRAP_LTE_EQP_INFO_CO_20250709170000.DAT 앞 20줄).
# BARO-D 라 PG.ZONE 은 내용을 읽지 않고 UPM Noti·LM 업로드만 한다 — 셀 판정 TC 없음.
# NTI 는 TC-007 이 1번 보내고 008~010 은 그 NTI 를 이어서 판정한다(CMS Set NTI).
# ════════════════════════════════════════════════════════════════

TC-CMS-007 NTI(LTE EQP LCO) - ANS 수신 (messageId 에코, NTI_OK)
    [Documentation]    도구(CMSWEB)가 TRAP_LTE_EQP_INFO_CO NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    이 NTI 가 이 세트(007~010)의 유일한 NTI 다 — 008~010 은 이 NTI 를 이어서 판정한다.
    [Tags]    cms    nti    lte    lco
    CMS Set NTI    TRAP_LTE_EQP_INFO_CO

TC-CMS-008 NTI(LTE EQP LCO) - CMSWEB 파일 다운로드 → FIN 생성
    [Documentation]
    ...    PG.CMS 가 CMSWEB 에서 파일(tests/cms/data/TRAP_LTE_EQP_INFO_CO.dat)을 ${CMS_FILE_PROTO} 로 다운로드하고,
    ...    같은 디렉터리에 빈 <serviceCode>_<dateTime>_<GROUP><KEY>_<시각>.FIN 을 올렸는지 본다.
    ...    NTI 는 다시 보내지 않고 TC-007 의 NTI 를 판정한다(없으면 새로 보낸다).
    [Tags]    cms    sftp    lte    lco
    ${case}=    CMS Set NTI    TRAP_LTE_EQP_INFO_CO
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}

TC-CMS-009 NTI(LTE EQP LCO) - T_CMSWEB_ZONE INSERT 확인 (SC_FTP_YN=N), SC 업로드 없음
    [Documentation]
    ...    시작 전 조회한 TRAP_LTE_EQP_INFO_CO 의 SC_FTP_YN 이 N 일 때만 수행하고, Y 면 SKIP 한다.
    ...    PG.CMS 가 T_CMSWEB_ZONE 에 INSERT 한 행(FILENAME=크기 자리를 뗀 이름, ZONE_CODE=T_ZONE_LIST 값(dev ZN100004),
    ...    FILE_TYPE LCO, SERVICE_CODE, FILESIZE, REASON)을 보고 SC 로 업로드하지 않았는지 본다. NOTI_YN 에 따른 기대값은 TC-005 와 같다.
    ...    STATUS 는 PG.ZONE 이 곧 C → R → E/F 로 바꾸므로 넷 다 허용하고, 처리 결과는 TC-010 이 본다.
    [Tags]    cms    db    lte    lco
    ${zone}=    CMS Zone Info    TRAP_LTE_EQP_INFO_CO
    Skip Unless SC_FTP_YN    ${zone}    N
    ${case}=    CMS Set NTI    TRAP_LTE_EQP_INFO_CO
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Record CMSWEB Zone Row    ${case}    ${zone}

TC-CMS-010 NTI(LTE EQP LCO) - T_CMSWEB_ZONE STATUS 처리 결과 확인 (E: 정상, F: 실패)
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 행을 처리한 결과 STATUS 가 'E'(정상)인지 본다 — BARO-D 라 UPM Noti 와
    ...    LM 업로드(LM_FTP_YN=Y)만 하고 'E', LM 업로드 실패 등이면 'F'(원인 후보와 함께 FAIL). ${CMS_ZONE_WAIT}초까지 기다린다.
    ...    SC_FTP_YN=Y(행 없음)·NOTI_YN=N(ZONE 이 집지 않음)이면 SKIP.
    [Tags]    cms    db    zone    lte    lco
    ${zone}=    CMS Zone Info    TRAP_LTE_EQP_INFO_CO
    Skip Unless ZONE Picks Row    ${zone}
    ${case}=    CMS Set NTI    TRAP_LTE_EQP_INFO_CO
    ZONE Should Finish CMSWEB Zone Row    ${case}

# ════════════════════════════════════════════════════════════════
# PG.ZONE 셀 적재 — 지하철 RU 세트 (TRAP_CM_ZONE_SUBWAYZONE_RU: dev ZN100001 RU — 이미 등록된 행, 시드·슈트는 바꾸지 않는다)
# 실제 존이라 ZN100001 RU 셀이 이 파일로 바뀌고, PCF Noti·LM 업로드가 실제로 나간다.
# 샘플 tests/cms/data/TRAP_CM_ZONE_SUBWAYZONE_RU.dat (공동이용망 995_TRAP_CMS_ZONE_SUBWAY_RU_CO_V1 에서
# LOCATION_ID 가 겹치지 않는 앞 20줄, 지하철 RU 형식 14필드) — 기대 셀 20건도 이 파일에서 지하철 규칙으로 만든다.
# NTI 는 TC-011 이 1번 보내고 012~014 는 그 NTI 를 이어서 판정한다(CMS Set NTI).
# ════════════════════════════════════════════════════════════════

TC-CMS-011 NTI(지하철 RU) - ANS 수신 (messageId 에코, NTI_OK)
    [Documentation]
    ...    도구(CMSWEB)가 TRAP_CM_ZONE_SUBWAYZONE_RU NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    시작 전 조회한 T_ZONE_LIST 에 이 코드가 없으면 NTI 를 보내지 않고 FAIL. 이 NTI 가 이 세트(011~014)의 유일한 NTI 다.
    [Tags]    cms    nti    zone    subway
    CMS Zone Info    TRAP_CM_ZONE_SUBWAYZONE_RU
    CMS Set NTI    TRAP_CM_ZONE_SUBWAYZONE_RU

TC-CMS-012 NTI(지하철 RU) - 기지국 파일 다운로드 → FIN, T_CMSWEB_ZONE INSERT 확인 (SC_FTP_YN=N)
    [Documentation]
    ...    시작 전 조회한 SC_FTP_YN 이 N 일 때만 수행하고, Y 면 SKIP 한다.
    ...    PG.CMS 가 기지국 파일(tests/cms/data/TRAP_CM_ZONE_SUBWAYZONE_RU.dat)을 ${CMS_FILE_PROTO} 로 다운로드하고 빈 .FIN 을
    ...    올린 뒤, T_CMSWEB_ZONE 에 INSERT 한 행(ZONE_CODE=T_ZONE_LIST 값(dev ZN100001), FILENAME, SERVICE_CODE, FILESIZE,
    ...    REASON — NOTI_YN 에 따른 기대값은 TC-005 와 같다)을 보고 SC 로 업로드하지 않았는지 본다.
    ...    STATUS 는 PG.ZONE 이 곧 C → R → E/F 로 바꾸므로 넷 다 허용하고, 처리 결과는 TC-014 가 본다.
    [Tags]    cms    sftp    db    zone    subway
    ${zone}=    CMS Zone Info    TRAP_CM_ZONE_SUBWAYZONE_RU
    Skip Unless SC_FTP_YN    ${zone}    N
    ${case}=    CMS Set NTI    TRAP_CM_ZONE_SUBWAYZONE_RU
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Record CMSWEB Zone Row    ${case}    ${zone}

TC-CMS-013 NTI(지하철 RU) - 기지국 파일 DB 적재(T_ZONE_CELL)·PCF NOTI 테이블 INSERT(T_ZONE_PCF_NOTI) 확인
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 'C' 행을 집어 기지국 파일을 T_ZONE_CELL 에 적재했는지 본다(CZone::zoneDataParsing 지하철 RU 분기).
    ...    기대 행은 보낸 파일을 PG 와 같은 규칙으로 읽어 만든다 — CUID f3, LOCATION_ID 'ENB(f4):CELL(f7)'(ENB > 1048575 면 ENB),
    ...    BTS_NAME f6, RAT 'L'. STATUS 'I'(처음 적재) 또는 'M'(이미 있던 셀 유지), DATE = T_CMSWEB_ZONE.DATE (20건).
    ...    이어서 T_ZONE_PCF_NOTI 행 1건(ZONE_CODE, RAT_TYPE 'L', TABLE_INFO 'T_ZONE_CELL')을 본다(CZoneGDB::InsertPcfNoti).
    ...    SC_FTP_YN=Y·NOTI_YN=N(ZONE 이 집지 않음)이거나 ZONE_CODE 가 BARO-D 면 SKIP.
    [Tags]    cms    db    zone    subway
    ${zone}=    CMS Zone Info    TRAP_CM_ZONE_SUBWAYZONE_RU
    Skip Unless ZONE Loads Cells    ${zone}
    ${case}=    CMS Set NTI    TRAP_CM_ZONE_SUBWAYZONE_RU
    ZONE Should Load Zone Cells    ${case}    ${zone}
    ZONE Should Insert PCF Noti Row    ${case}    ${zone}

TC-CMS-014 NTI(지하철 RU) - T_CMSWEB_ZONE STATUS 처리 결과 확인 (E: 정상, F: 실패)
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 행을 처리한 결과 STATUS 가 'E'(정상)인지 본다 — 셀 적재, T_ZONE_PCF_NOTI, PCF Noti,
    ...    LM 업로드(LM_FTP_YN=Y)를 마친 뒤 'E'(IN_CNT/DEL_CNT/MAIN_CNT 기록), LM 업로드 실패 등이면 'F'.
    ...    'F' 면 원인 후보(LM 수신 준비 실패 사유 포함)와 함께 FAIL. ${CMS_ZONE_WAIT}초까지 기다린다.
    ...    SC_FTP_YN=Y(행 없음)·NOTI_YN=N(ZONE 이 집지 않음)이면 SKIP.
    [Tags]    cms    db    zone    subway
    ${zone}=    CMS Zone Info    TRAP_CM_ZONE_SUBWAYZONE_RU
    Skip Unless ZONE Picks Row    ${zone}
    ${case}=    CMS Set NTI    TRAP_CM_ZONE_SUBWAYZONE_RU
    ZONE Should Finish CMSWEB Zone Row    ${case}

# ════════════════════════════════════════════════════════════════
# PG.ZONE 셀 적재 — CAMPUS RU 세트 (TRAP_CM_ZONE_CAMPUS: dev ZN100003 RU — 이미 등록된 행, 시드·슈트는 바꾸지 않는다)
# 실제 존이라 ZN100003 RU 셀이 이 파일로 바뀌고, PCF Noti·LM 업로드가 실제로 나간다. PG.CMS 가 같은 MSG_ID 로
# TRAP_CM_ZONE_BAND_STYLE(ZN100006) 행을 하나 더 넣으므로(CCMSWeb::setData) ZN100006 RU 셀·PCF Noti 도 바뀐다.
# 샘플 tests/cms/data/TRAP_CM_ZONE_CAMPUS.dat (공동이용망 997_TRAP_CMS_ZONE_CAMPUS_CO_V1 에서
# LOCATION_ID 가 겹치지 않는 앞 20줄, 일반 존 RU LTE 형식 11필드) — 기대 셀 20건도 이 파일에서 만든다.
# NTI 는 TC-015 가 1번 보내고 016~018 은 그 NTI 를 이어서 판정한다(CMS Set NTI).
# ════════════════════════════════════════════════════════════════

TC-CMS-015 NTI(CAMPUS RU) - ANS 수신 (messageId 에코, NTI_OK)
    [Documentation]
    ...    도구(CMSWEB)가 TRAP_CM_ZONE_CAMPUS NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    시작 전 조회한 T_ZONE_LIST 에 이 코드가 없으면 NTI 를 보내지 않고 FAIL. 이 NTI 가 이 세트(015~018)의 유일한 NTI 다.
    [Tags]    cms    nti    zone    campus
    CMS Zone Info    TRAP_CM_ZONE_CAMPUS
    CMS Set NTI    TRAP_CM_ZONE_CAMPUS

TC-CMS-016 NTI(CAMPUS RU) - 기지국 파일 다운로드 → FIN, T_CMSWEB_ZONE INSERT 확인 (SC_FTP_YN=N)
    [Documentation]
    ...    시작 전 조회한 SC_FTP_YN 이 N 일 때만 수행하고, Y 면 SKIP 한다.
    ...    PG.CMS 가 기지국 파일(tests/cms/data/TRAP_CM_ZONE_CAMPUS.dat)을 ${CMS_FILE_PROTO} 로 다운로드하고 빈 .FIN 을
    ...    올린 뒤, T_CMSWEB_ZONE 에 INSERT 한 행(ZONE_CODE=T_ZONE_LIST 값(dev ZN100003), FILENAME, SERVICE_CODE, FILESIZE,
    ...    REASON — NOTI_YN 에 따른 기대값은 TC-005 와 같다)을 보고 SC 로 업로드하지 않았는지 본다.
    ...    STATUS 는 PG.ZONE 이 곧 C → R → E/F 로 바꾸므로 넷 다 허용하고, 처리 결과는 TC-018 이 본다.
    ...    ZONE_CODE ZN100003 이면 PG.CMS 가 같은 MSG_ID·DATE 로 TRAP_CM_ZONE_BAND_STYLE(ZN100006) 행을 하나 더 넣는다
    ...    (CCMSWeb::setData — FILENAME TRAP_CMS_ZONE_BAND_STYLE_<처리 시각>.dat, 원본을 가리키는 심볼릭 링크) — 그 행도 본다.
    ...    PG.ZONE 은 그 행도 처리하므로 실제 ZN100006 RU 셀도 이 파일로 바뀐다.
    [Tags]    cms    sftp    db    zone    campus
    ${zone}=    CMS Zone Info    TRAP_CM_ZONE_CAMPUS
    Skip Unless SC_FTP_YN    ${zone}    N
    ${case}=    CMS Set NTI    TRAP_CM_ZONE_CAMPUS
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Record CMSWEB Zone Row    ${case}    ${zone}
    PG Should Record Band Style Copy    ${case}    ${zone}

TC-CMS-017 NTI(CAMPUS RU) - 기지국 파일 DB 적재(T_ZONE_CELL)·PCF NOTI 테이블 INSERT(T_ZONE_PCF_NOTI) 확인
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 'C' 행을 집어 기지국 파일을 T_ZONE_CELL 에 적재했는지 본다(CZone::zoneDataParsing 일반 존 RU).
    ...    기대 행은 보낸 파일을 PG 와 같은 규칙으로 읽어 만든다 — LTE 줄은 'ENB:CELL'(ENB > 1048575 면 ENB)·RAT 'L',
    ...    그 밖은 'f3:f4:f5'·RAT 'W'. STATUS 'I'(처음 적재) 또는 'M'(이미 있던 셀 유지), DATE = T_CMSWEB_ZONE.DATE (20건).
    ...    이어서 T_ZONE_PCF_NOTI 행 1건(ZONE_CODE, RAT_TYPE 'L', TABLE_INFO 'T_ZONE_CELL')을 본다(CZoneGDB::InsertPcfNoti).
    ...    SC_FTP_YN=Y·NOTI_YN=N(ZONE 이 집지 않음)이거나 ZONE_CODE 가 BARO-D 면 SKIP.
    [Tags]    cms    db    zone    campus
    ${zone}=    CMS Zone Info    TRAP_CM_ZONE_CAMPUS
    Skip Unless ZONE Loads Cells    ${zone}
    ${case}=    CMS Set NTI    TRAP_CM_ZONE_CAMPUS
    ZONE Should Load Zone Cells    ${case}    ${zone}
    ZONE Should Insert PCF Noti Row    ${case}    ${zone}

TC-CMS-018 NTI(CAMPUS RU) - T_CMSWEB_ZONE STATUS 처리 결과 확인 (E: 정상, F: 실패)
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 행을 처리한 결과 STATUS 가 'E'(정상)인지 본다 — 셀 적재, T_ZONE_PCF_NOTI, PCF Noti,
    ...    LM 업로드(LM_FTP_YN=Y)를 마친 뒤 'E'(IN_CNT/DEL_CNT/MAIN_CNT 기록), LM 업로드 실패 등이면 'F'.
    ...    'F' 면 원인 후보(LM 수신 준비 실패 사유 포함)와 함께 FAIL. ${CMS_ZONE_WAIT}초까지 기다린다.
    ...    SC_FTP_YN=Y(행 없음)·NOTI_YN=N(ZONE 이 집지 않음)이면 SKIP.
    [Tags]    cms    db    zone    campus
    ${zone}=    CMS Zone Info    TRAP_CM_ZONE_CAMPUS
    Skip Unless ZONE Picks Row    ${zone}
    ${case}=    CMS Set NTI    TRAP_CM_ZONE_CAMPUS
    ZONE Should Finish CMSWEB Zone Row    ${case}

# ════════════════════════════════════════════════════════════════
# PG.ZONE 일반 존 처리 — ROBOT 시험 코드 세트 (TRAP_ROBOT_ZONE_TEST: ZN999999, RU,
# SC_FTP_YN=N, LM_FTP_YN=Y, NOTI_YN=Y — config/db_seed/dev.sql 이 넣는다)
# 실제 존 코드 ZN100004 는 PG.ZONE 의 BARO-D 경로라 셀 적재·PCF Noti 를 하지 않는다 → 이 세트로 본다.
# NTI 는 TC-019 이 1번 보내고 020~025 는 그 NTI 를 이어서 판정한다(CMS Set NTI).
# 파일은 tests/cms/data/TRAP_ROBOT_ZONE_TEST.dat (RU LTE 3줄) — 기대 셀도 이 파일에서 만든다.
# ════════════════════════════════════════════════════════════════

TC-CMS-019 NTI - CMSWEB 과 연동하여 ANS 가 정상 동작하는지 확인 (ZN999999, SC_FTP_YN=N, LM_FTP_YN=Y, NOTI_YN=Y)
    [Documentation]
    ...    도구(CMSWEB)가 TRAP_ROBOT_ZONE_TEST NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    시작 전 조회한 T_ZONE_LIST 가 ZONE_CODE ZN999999 / SC_FTP_YN=N / LM_FTP_YN=Y / NOTI_YN=Y 가 아니면
    ...    NTI 를 보내지 않고 FAIL(시드 미적용). 이 NTI 가 이 세트(019~025)의 유일한 NTI 다.
    [Tags]    cms    nti    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_TEST    sc_ftp_yn=N    noti_yn=Y    lm_ftp_yn=Y
    Should Be Equal    ${zone}[zone_code]    ZN999999    msg=${zone}[text] — 시드(config/db_seed/dev.sql)의 ZONE_CODE 와 다릅니다
    CMS Set NTI    TRAP_ROBOT_ZONE_TEST

TC-CMS-020 NTI - CMSWEB 과 연동하여 기지국 파일 다운로드가 정상적으로 동작하는지 확인
    [Documentation]
    ...    PG.CMS 가 CMSWEB 에서 기지국 파일(tests/cms/data/TRAP_ROBOT_ZONE_TEST.dat)을 ${CMS_FILE_PROTO} 로 다운로드하고,
    ...    같은 디렉터리에 빈 <serviceCode>_<dateTime>_<GROUP><KEY>_<시각>.FIN 을 올렸는지 본다.
    [Tags]    cms    sftp    zone
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_TEST
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}

TC-CMS-021 NTI - T_CMSWEB_ZONE INSERT 가 정상인지 확인
    [Documentation]
    ...    PG.CMS 가 T_CMSWEB_ZONE 에 INSERT 한 행 — ZONE_CODE ZN999999, FILENAME(크기 자리를 뗀 이름), SERVICE_CODE,
    ...    REASON 'OK', FILESIZE 실제 크기 — 을 보고 SC 로 업로드하지 않았는지 본다(SC_FTP_YN=N).
    ...    STATUS 는 PG.ZONE 이 곧 C → R → E/F 로 바꾸므로 넷 다 허용하고, 처리 결과는 TC-025 가 본다.
    [Tags]    cms    db    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_TEST    sc_ftp_yn=N    noti_yn=Y    lm_ftp_yn=Y
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_TEST
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Record CMSWEB Zone Row    ${case}    ${zone}

TC-CMS-022 NTI - 기지국 파일 데이터 DB 적재 확인 (T_ZONE_CELL)
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 'C' 행을 집어 기지국 파일을 T_ZONE_CELL 에 적재했는지 본다(CZone::zoneDataParsing).
    ...    기대 행은 보낸 파일을 PG 와 같은 규칙(RU, LTE → LOCATION_ID 'ENB:CELL', RAT_TYPE 'L')으로 읽어 만들고,
    ...    LOCATION_ID·CUID·BTS_NAME·RAT_TYPE 과 STATUS 'I'(처음 적재) 또는 'M'(이미 있던 셀 유지)을 본다.
    ...    행의 DATE 는 T_CMSWEB_ZONE.DATE 와 같다. 같은 셀을 2분 안에 다시 적재하면 DATE 가 안 바뀌어 빠져 보인다.
    ...    ZONE 은 30초 주기라 ${CMS_ZONE_WAIT}초까지 기다린다.
    [Tags]    cms    db    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_TEST    sc_ftp_yn=N    noti_yn=Y    lm_ftp_yn=Y
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_TEST
    ZONE Should Load Zone Cells    ${case}    ${zone}

TC-CMS-023 NTI - PCF NOTI 테이블 INSERT 확인 (T_ZONE_PCF_NOTI)
    [Documentation]
    ...    PG.ZONE 이 셀 적재 뒤 T_ZONE_PCF_NOTI 에 넣는 행 1건을 본다(CZoneGDB::InsertPcfNoti) —
    ...    ZONE_CODE ZN999999, RAT_TYPE 'L'(RU), TABLE_INFO 'T_ZONE_CELL', DATE = T_CMSWEB_ZONE.DATE.
    [Tags]    cms    db    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_TEST    sc_ftp_yn=N    noti_yn=Y    lm_ftp_yn=Y
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_TEST
    ZONE Should Insert PCF Noti Row    ${case}    ${zone}

# TC-CMS-024 은 일시 비활성(2026-12-02, 사용자 요청) — 키워드(ZONE Should Log PCF Noti Send)·단위 테스트·
# dev 로그 경로(CMS_ZONE_LOG)는 그대로 두었으므로 아래 주석만 풀면 그대로 판정한다. tests/cms/SPEC.md 참고.
#TC-CMS-024 NTI - PCF NOTI 전송하는지 확인 (ZONE 로그 — 송신 호출까지)
#    [Documentation]
#    ...    PG.ZONE 이 NOTI_YN=Y 존 처리 중 PCF(PCRF)로 Zone Noti('Z')를 보냈는지 ZONE 로그로 본다(CZone::sendNoti).
#    ...    새 Noti "## Z <DATE> / ##Z <DATE>"(V2000/V1000, RBUS)와 옛 Noti "## Z <DATE>"(V3850) 두 줄이 모두 있어야 PASS —
#    ...    DATE 는 이 NTI 의 T_CMSWEB_ZONE.DATE. PCF 가 받았는지는 판정하지 않는다(RBUS, 도구 수신 불가).
#    ...    판정 로직은 단위 테스트(CmsZoneNotiLogTests)로 고정했다. 로그는 ${CMS_ZONE_LOG}
#    ...    (dev: 141 /LOG/RT/SESSION.G_ZONE201.01.*) — 비어 있거나 로그가 DEBUG 레벨이 아니면 SKIP 한다.
#    [Tags]    cms    zone    pcf    log
#    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_TEST    sc_ftp_yn=N    noti_yn=Y    lm_ftp_yn=Y
#    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_TEST
#    ZONE Should Log PCF Noti Send    ${case}

TC-CMS-025 NTI - T_CMSWEB_ZONE 의 STATUS(처리 결과, E: 정상, F: 실패)가 정상인지 확인
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 행을 처리한 결과 STATUS 가 'E'(정상)인지 본다 — 셀 적재, T_ZONE_PCF_NOTI, PCF Noti,
    ...    LM 업로드(LM_FTP_YN=Y)를 마친 뒤 'E'(IN_CNT/DEL_CNT/MAIN_CNT 기록), LM 업로드 실패 등이면 'F'.
    ...    'F' 면 원인 후보(LM 수신 준비 실패 사유 포함)와 함께 FAIL. ${CMS_ZONE_WAIT}초까지 기다린다.
    [Tags]    cms    db    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_TEST    sc_ftp_yn=N    noti_yn=Y    lm_ftp_yn=Y
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_TEST
    ZONE Should Finish CMSWEB Zone Row    ${case}

# ════════════════════════════════════════════════════════════════
# NOTI_YN=N 세트 — ROBOT 시험 코드 TRAP_ROBOT_ZONE_NOTI_N (ZN999997, RU, SC_FTP_YN=N, LM_FTP_YN=N,
# NOTI_YN=N — config/db_seed/dev.sql 이 넣는다). PG.CMS 는 파일을 받고 FIN 을 올린 뒤 T_CMSWEB_ZONE 에
# 'F'/'Err ZoneCode'/0 으로 넣는다 — PG.ZONE 은 'C' 행만 집으므로 셀 적재·PCF Noti·STATUS 변경이 없다.
# NTI 는 TC-026 이 1번 보내고 027~028 는 그 NTI 를 이어서 판정한다(CMS Set NTI).
# ════════════════════════════════════════════════════════════════

TC-CMS-026 NTI - CMSWEB 과 연동하여 ANS 가 정상 동작하는지 확인 (ZN999997, SC_FTP_YN=N, LM_FTP_YN=N, NOTI_YN=N)
    [Documentation]
    ...    도구(CMSWEB)가 TRAP_ROBOT_ZONE_NOTI_N NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    시작 전 조회한 T_ZONE_LIST 가 ZONE_CODE ZN999997 / SC_FTP_YN=N / LM_FTP_YN=N / NOTI_YN=N 이 아니면
    ...    NTI 를 보내지 않고 FAIL(시드 미적용). 이 NTI 가 이 세트(026~028)의 유일한 NTI 다.
    [Tags]    cms    nti    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_NOTI_N    sc_ftp_yn=N    noti_yn=N    lm_ftp_yn=N
    Should Be Equal    ${zone}[zone_code]    ZN999997    msg=${zone}[text] — 시드(config/db_seed/dev.sql)의 ZONE_CODE 와 다릅니다
    CMS Set NTI    TRAP_ROBOT_ZONE_NOTI_N

TC-CMS-027 NTI - CMSWEB 과 연동하여 기지국 파일 다운로드가 정상적으로 동작하는지 확인 (NOTI_YN=N)
    [Documentation]
    ...    NOTI_YN=N 이어도 PG.CMS 는 파일을 ${CMS_FILE_PROTO} 로 다운로드하고 같은 디렉터리에 빈 .FIN 을 올린다
    ...    (CCMSWeb::Run — T_ZONE_LIST 조회는 다운로드 뒤에 한다). 샘플 파일이 없으므로 ${CMS_FILE_BYTES}바이트 시험 데이터를 쓴다.
    ...    NTI 는 다시 보내지 않고 TC-026 의 NTI 를 판정한다(없으면 새로 보낸다).
    [Tags]    cms    sftp    zone
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_NOTI_N
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}

TC-CMS-028 NTI - T_CMSWEB_ZONE INSERT 가 정상인지 확인 (NOTI_YN=N → F / Err ZoneCode)
    [Documentation]
    ...    NOTI_YN=N 이면 PG.CMS 가 T_CMSWEB_ZONE 에 STATUS 'F' / REASON 'Err ZoneCode' / FILESIZE 0 /
    ...    ZONE_CODE ZN999997 로 INSERT 한다(CCMSWeb::setData). SC 로는 올리지 않는다(SC_FTP_YN=N).
    ...    PG.ZONE 은 'F' 행을 집지 않으므로 STATUS 는 'F' 로 남는다.
    ...    NTI 는 다시 보내지 않고 TC-026 의 NTI 를 판정한다(없으면 새로 보낸다).
    [Tags]    cms    db    zone
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_NOTI_N    sc_ftp_yn=N    noti_yn=N    lm_ftp_yn=N
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_NOTI_N
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Record CMSWEB Zone Row    ${case}    ${zone}

# ════════════════════════════════════════════════════════════════
# SC 전달 세트 — ROBOT 시험 코드 TRAP_ROBOT_ZONE_SC (ZN999998, RU, SC_FTP_YN=Y, LM_FTP_YN=N,
# NOTI_YN=Y — config/db_seed/dev.sql 이 넣는다). PG.CMS 는 파일을 받고 CMSWEB 에 FIN 을 올린 뒤
# 받은 파일(이름 바뀐 .dat)과 빈 .FIN 을 SC([SC] SC_PRIIP:SC_PATH)로 올리고 T_CMSWEB_ZONE 에는 기록하지 않는다
# (CCMSWeb::Run → RunSFtpSC/RunFtpSC → return). 행이 없으므로 PG.ZONE 도 처리하지 않는다.
# 샘플 파일이 없어 ${CMS_FILE_BYTES}바이트 시험 데이터를 쓴다. NTI 는 TC-029 이 1번 보내고 030~031 은 이어서 판정한다.
# ════════════════════════════════════════════════════════════════

TC-CMS-029 NTI - CMSWEB 과 연동하여 ANS 가 정상 동작하는지 확인 (ZN999998, SC_FTP_YN=Y, LM_FTP_YN=N, NOTI_YN=Y)
    [Documentation]
    ...    도구(CMSWEB)가 TRAP_ROBOT_ZONE_SC NTI(Report) 를 보내면 PG.CMS 가 같은 messageId 와 data=NTI_OK 로 ANS 를 보낸다.
    ...    시작 전 조회한 T_ZONE_LIST 가 ZONE_CODE ZN999998 / SC_FTP_YN=Y / LM_FTP_YN=N / NOTI_YN=Y 가 아니면
    ...    NTI 를 보내지 않고 FAIL(시드 미적용). 이 NTI 가 이 세트(029~031)의 유일한 NTI 다.
    [Tags]    cms    nti    sc
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_SC    sc_ftp_yn=Y    noti_yn=Y    lm_ftp_yn=N
    Should Be Equal    ${zone}[zone_code]    ZN999998    msg=${zone}[text] — 시드(config/db_seed/dev.sql)의 ZONE_CODE 와 다릅니다
    CMS Set NTI    TRAP_ROBOT_ZONE_SC

TC-CMS-030 NTI - CMSWEB 과 연동하여 기지국 파일 다운로드가 정상적으로 동작하는지 확인 (SC_FTP_YN=Y)
    [Documentation]
    ...    SC_FTP_YN=Y 여도 PG.CMS 는 먼저 파일을 ${CMS_FILE_PROTO} 로 다운로드하고 CMSWEB 디렉터리에 빈 .FIN 을 올린다
    ...    (SC 전달은 RunSFtpCMS 가 성공한 뒤에만 한다). NTI 는 다시 보내지 않고 TC-029 의 NTI 를 판정한다(없으면 새로 보낸다).
    [Tags]    cms    sftp    sc
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_SC
    PG Should Download File From CMSWEB    ${case}
    PG Should Upload FIN To CMSWEB    ${case}

TC-CMS-031 NTI - SC 로 파일·FIN 업로드 확인, T_CMSWEB_ZONE 행 없음 (SC_FTP_YN=Y)
    [Documentation]
    ...    PG.CMS 가 받은 파일(<서비스코드>_<dateTime>.dat, 크기 그대로)과 빈 <서비스코드>_<dateTime>.FIN 을
    ...    SC(${CMS_SC_FILE_PROTO}, [SC] SC_PRIIP 의 SC_PATH)로 올렸는지 본다(CCMSWeb::RunSFtpSC / RunFtpSC).
    ...    SC 쪽을 준비하지 못했으면(${CMS_SC_PROBLEM}) FAIL. 업로드를 확인한 뒤 이 MSG_ID 의 T_CMSWEB_ZONE 행이
    ...    없는지 본다 — SC_FTP_YN=Y 면 PG.CMS 는 setData 없이 끝난다.
    ...    NTI 는 다시 보내지 않고 TC-029 의 NTI 를 판정한다(없으면 새로 보낸다).
    [Tags]    cms    sc    db
    ${zone}=    CMS Zone Info    TRAP_ROBOT_ZONE_SC    sc_ftp_yn=Y    noti_yn=Y    lm_ftp_yn=N
    ${case}=    CMS Set NTI    TRAP_ROBOT_ZONE_SC
    PG Should Upload FIN To CMSWEB    ${case}
    PG Should Upload File And FIN To SC    ${case}
    PG Should Not Record CMSWEB Zone Row    ${case}

# ════════════════════════════════════════════════════════════════
# NTI 파일 연동 — 이상
# ════════════════════════════════════════════════════════════════

TC-CMS-032 NTI - 필수 필드(serviceCode) 누락 → ANS 는 오고 수집 안 함
    [Documentation]    PG 는 필드 검증 전에 ANS 를 보낸다. serviceCode 가 없으면 알람만 남기고 파일을 가져가지 않는다.
    [Tags]    cms    nti    negative
    ${case}=    Send CMS NTI    omit=serviceCode
    PG Should Not Download File From CMSWEB    ${case}

TC-CMS-033 NTI - T_ZONE_LIST 미등록 서비스코드 → Err ZoneCode
    [Documentation]
    ...    등록되지 않은 서비스코드도 PG 는 파일을 가져가고 FIN 을 올린다. 기록은 ZONE_CODE='NO',
    ...    STATUS='F', REASON='Err ZoneCode', FILESIZE=0 이다(dev 실측 행과 같은 형태).
    [Tags]    cms    db    negative
    ${case}=    Send CMS NTI    service_code=${CMS_SERVICE_CODE_UNREG}
    PG Should Upload FIN To CMSWEB    ${case}
    Verify CMSWEB Zone Row In PDB    ${case}    ${CMS_STATUS_FAILED}    ${CMS_REASON_ZONE}
    ...    file_size=${0}    zone_code=NO    service_code=${CMS_SERVICE_CODE_UNREG}

# ════════════════════════════════════════════════════════════════
# 세션 관리
# ════════════════════════════════════════════════════════════════

TC-CMS-034 REG_NOK → PG 재접속 후 REG 재수신
    [Documentation]    REG_NOK 를 받으면 PG 가 연결을 닫고 다시 접속해 REG 를 보낸다(약 10초 주기).
    [Tags]    cms    reg    negative
    Reject PG Registration
    Restore CMS Session
    REG Should Carry PG Session Key
    [Teardown]    Run Keyword If Test Failed    Run Keyword And Ignore Error    Restore CMS Session
