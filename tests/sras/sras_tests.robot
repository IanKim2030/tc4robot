*** Settings ***
Documentation
...    SRAS(Session Detach) 연동 검증 — 도구가 SRAS/NMC 클라이언트로 PG.SRAS(SRAS201)에 접속
...
...    [대상] PG.SRAS (rtSrasMain, SessionDetach.V1.7) — TCP 서버, 클라이언트 1개, PG_V2.cfg [SRAS] SRAS_PORT
...    [규격] PG-NMC-SRAS 연동규격서 V1.2 (2015-03-31) + PG 소스(규격에 없는 SA 처리·WORK_ID·이력)
...
...    [Suite 정책]
...      Suite Setup    : 설정 확정(PG_V2.cfg) → 전제 확인(MODE=SA 등) → PDB 접속 → 시험 MDN 대역 정리
...                       → PG 접속·HR/HA(국사 확인) → keepalive HR
...      Test Setup     : Check SRAS Socket (닫혀 있으면 슈트 중단)
...      Test Teardown  : 이 TC 가 시딩한 MDN 의 세션·NOTI 행 삭제
...
...    [메시지 흐름 — SA 모드]
...      RD(MIN 목록) → PG 가 0000 을 먼저 응답 → MIN→MDN → T_SMF_SESSION_INFO 조회(DNN IN cfg)
...      → (NODE_ID, DNN, SST, SD) 별로 MDN 100개씩 묶어 T_PCF_SESSION_NOTI INSERT(같은 WORK_ID)
...      실제 세션 종료는 NOTI 를 읽는 PCF(PG 밖)가 한다 — 판정은 NOTI 행까지.
...      응답이 처리보다 먼저 오므로 판정 전 HR→HA 장벽으로 처리 완료를 확인한다.
...
...    [TC 번호]
...      001        HR → HA
...      002~005    RD 응답 · GROUP_ID · WORK_ID · 세션 없음
...      006~009    삭제 요청(NOTI) 내용 · MIN→MDN · DNN 필터 · 다중 DNN
...      010~014    그룹핑 · 그룹 분리(NODE/SD) · 100건 경계 · 100건 분할
...      015~019    파싱(요청 내 중복 · COUNT 불일치 · 999건 · 1000건 spec-gap · MIN 길이)
...      020~021    이력(HIST) — PG 로그 판정
...      022~023    연속 요청 · 중복 포함 한도(known-issue)
...      024        DB2 이중 INSERT (현재 비활성 — dev 에 DB2 없음)
...      025~030    NSA 모드 (현재 비활성 — RBus 수신 시뮬레이터 없음, dev PG 는 MODE=SA)
...
...    상세: tests/sras/SPEC.md

Resource    ../../resources/variables.robot
Resource    ../../resources/sras_variables.robot
Resource    ../../resources/common_keywords.robot
Resource    ../../resources/sras_keywords.robot

Suite Setup      Prepare SRAS Suite
Suite Teardown   Close SRAS Suite
Test Setup       Check SRAS Socket
Test Teardown    Cleanup SRAS Test Data


*** Test Cases ***

# ════════════════════════════════════════════════════════════════
# HR / HA (규격 3.3)
# ════════════════════════════════════════════════════════════════

TC-SRAS-001 HR 송신 시 HA 응답
    [Documentation]    헤더만 있는 HR 에 PG 가 HA(BODY_SIZE 0, PG 국사)로 응답한다.
    [Tags]    sras    hr    smoke
    ${ha}=    Sras.Sras Health Check    ${SRAS_CLIENT}    ${SRAS_GROUP_ID}    ${SRAS_TIMEOUT}
    Sras.Sras Response Should Be    ${ha}    HA    body_size=0    group_id=${SRAS_GROUP_ID}

# ════════════════════════════════════════════════════════════════
# RD 응답 · GROUP_ID · WORK_ID (규격 3.2, 소스 CWork::ProcessSessDetach4Sa_Session)
# ════════════════════════════════════════════════════════════════

TC-SRAS-002 RD 정상 응답 형식
    [Documentation]    세션 있는 MIN 1건 RD → RD / RESULT 0000 / BODY_SIZE 5 / GROUP_ID=PG 국사.
    [Tags]    sras    rd    smoke
    ${mdns}=    SRAS TC MDNs    2
    Seed SRAS Sessions    @{mdns}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    ${frame}=    Send SRAS RD    @{mins}
    Sras.Sras Response Should Be    ${frame}    RD    result=${SRAS_RESULT_SUCCESS}    body_size=5    group_id=${SRAS_GROUP_ID}
    Wait SRAS Processed

TC-SRAS-003 다른 국사 GROUP_ID 는 1002 이고 처리하지 않음
    [Documentation]    다른 국사 GROUP_ID 로 RD → 1002. 세션이 있어도 NOTI 행이 없고 WORK_ID 도 그대로다.
    ...    (SAD201 이 같은 WORK_ID 카운터를 쓴다 — 그 사이 SAD 처리가 있으면 WORK_ID 판정이 흔들릴 수 있다.)
    [Tags]    sras    rd    negative    db
    ${mdns}=    SRAS TC MDNs    3
    Seed SRAS Sessions    @{mdns}
    ${before}=    Get SRAS Work Id
    ${other}=    Sras.Sras Other Group Id    ${SRAS_GROUP_ID}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    ${frame}=    Send SRAS RD    @{mins}    group_id=${other}
    Sras.Sras Response Should Be    ${frame}    RD    result=${SRAS_RESULT_GROUP_ID}
    Wait SRAS Processed
    SRAS Noti Should Be Empty    @{mdns}
    ${after}=    Get SRAS Work Id
    Should Be Equal As Integers    ${after}    ${before}    GROUP_ID 오류 RD 가 WORK_ID 를 채번했습니다

TC-SRAS-004 RD 마다 WORK_ID 를 채번하고 NOTI 행에 기록
    [Documentation]    NOTI 행의 WORK_ID 는 RD 전 값보다 크고, RD 뒤 T_GLOBAL_VAL 값 이하다(SAD 공유 카운터라 "+1" 로 보지 않는다).
    [Tags]    sras    rd    work-id    db
    ${mdns}=    SRAS TC MDNs    4
    Seed SRAS Sessions    @{mdns}
    ${before}=    Get SRAS Work Id
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    ${work_id}=    Sras.Sras Noti Should Share Work Id    ${rows}    ${before}
    ${after}=    Get SRAS Work Id
    Should Be True    ${work_id} <= ${after}    NOTI WORK_ID ${work_id} 가 T_GLOBAL_VAL 현재 값 ${after} 보다 큽니다

TC-SRAS-005 세션 없는 MIN 은 0000 이지만 NOTI 없음
    [Documentation]    세션이 없어도 응답은 0000(처리 전에 응답). WORK_ID 는 채번되고 NOTI 행은 없다.
    [Tags]    sras    rd    work-id    db
    ${mdns}=    SRAS TC MDNs    5
    ${before}=    Get SRAS Work Id
    SRAS RD For MDNs Should Succeed    @{mdns}
    SRAS Noti Should Be Empty    @{mdns}
    ${after}=    Get SRAS Work Id
    Should Be True    ${after} > ${before}    세션이 없는 RD 도 WORK_ID 를 채번해야 합니다 (전 ${before}, 후 ${after})

# ════════════════════════════════════════════════════════════════
# 삭제 요청(NOTI) 내용 · MIN→MDN · DNN 필터
# ════════════════════════════════════════════════════════════════

TC-SRAS-006 단건 세션 삭제 요청 행 내용
    [Documentation]    세션 1건 → NOTI 1행: PCF_NAME=NODE_ID, DNN/SST/SD=세션 값, MDN_LIST_CNT 1,
    ...    MDN_LIST=MDN, PACKAGE_ID=PKG_ID, OPEN_DATE 17자리.
    [Tags]    sras    rd    db
    ${mdns}=    SRAS TC MDNs    6
    Seed SRAS Sessions    @{mdns}
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${mdns}    pcf_name=${SRAS_NODE_ID}    dnn=${SRAS_DNN_5G}
    ...    sst=${SRAS_SST}    sd=${SRAS_SD}    package_id=${SRAS_PKG_ID}

TC-SRAS-007 MIN 을 MDN 으로 바꿔 세션을 찾음
    [Documentation]    기본 규칙('0'+MIN) MIN 과 '0' 으로 시작하는 MIN 을 한 RD 로 보낸다 → 두 MDN 이 한 행(같은 그룹)에 기록된다.
    ...    '0' 시작 MIN 은 PG.SRAS 가 바꾸지 않고 그대로 MDN 으로 조회한다(141 실측 2026-12-08 —
    ...    소스의 '앞 3자리+0+뒤 7자리' 규칙과 다름). 그래서 그 MIN 과 같은 10자리 MDN 으로 세션을 넣는다.
    [Tags]    sras    rd    db
    ${mdns}=    SRAS TC MDNs    7
    ${zero_mdn}=    Sras.Sras Min To Mdn    ${SRAS_MIN_ZERO_LEAD}
    Seed SRAS Session    ${mdns}[0]
    Seed SRAS Session    ${zero_mdn}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    SRAS RD Should Succeed    @{mins}    ${SRAS_MIN_ZERO_LEAD}
    ${rows}=    SRAS Noti Rows Should Be    1    ${mdns}[0]    ${zero_mdn}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${{[$mdns[0], $zero_mdn]}}

TC-SRAS-008 cfg DNN 에 없는 세션은 대상 아님
    [Documentation]    [SRAS] DNN 에 없는 DNN(${SRAS_DNN_OUT}) 세션만 있는 MIN → NOTI 행 없음.
    [Tags]    sras    rd    negative    db
    ${mdns}=    SRAS TC MDNs    8
    Seed SRAS Session    ${mdns}[0]    dnn=${SRAS_DNN_OUT}
    SRAS RD For MDNs Should Succeed    @{mdns}
    SRAS Noti Should Be Empty    @{mdns}

TC-SRAS-009 한 MDN 의 DNN 별 세션은 행이 나뉨
    [Documentation]    한 MDN 에 ims·5g 세션 → DNN 별로 1행씩 2행, 같은 WORK_ID.
    [Tags]    sras    rd    grouping    db
    ${mdns}=    SRAS TC MDNs    9
    Seed SRAS Session    ${mdns}[0]    dnn=${SRAS_DNN_IMS}    pdu_session_id=1
    Seed SRAS Session    ${mdns}[0]    dnn=${SRAS_DNN_5G}    pdu_session_id=2
    ${before}=    Get SRAS Work Id
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    2    @{mdns}
    Sras.Sras Noti Should Share Work Id    ${rows}    ${before}
    ${dnns}=    Evaluate    sorted(r['DNN'] for r in $rows)
    ${expected}=    Evaluate    sorted([$SRAS_DNN_IMS, $SRAS_DNN_5G])
    Lists Should Be Equal    ${dnns}    ${expected}
    FOR    ${row}    IN    @{rows}
        Sras.Sras Noti Row Should Match    ${row}    ${mdns}
    END

# ════════════════════════════════════════════════════════════════
# 그룹핑 · 분할 (NODE_ID, DNN, SST, SD 별 / 행당 MDN 100개)
# ════════════════════════════════════════════════════════════════

TC-SRAS-010 같은 그룹 MDN 은 한 행
    [Documentation]    NODE_ID·DNN·SST·SD 가 같은 MDN 2건 → 1행, MDN_LIST_CNT 2.
    [Tags]    sras    rd    grouping    db
    ${mdns}=    SRAS TC MDNs    10    2
    Seed SRAS Sessions    @{mdns}
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${mdns}    pcf_name=${SRAS_NODE_ID}

TC-SRAS-011 NODE_ID 가 다르면 행이 나뉨
    [Documentation]    NODE_ID 가 다른 MDN 2건 → 2행, PCF_NAME 이 각 세션의 NODE_ID.
    [Tags]    sras    rd    grouping    db
    ${mdns}=    SRAS TC MDNs    11    2
    Seed SRAS Session    ${mdns}[0]    node_id=${SRAS_NODE_ID}
    Seed SRAS Session    ${mdns}[1]    node_id=${SRAS_NODE_ID_2}
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    2    @{mdns}
    FOR    ${row}    IN    @{rows}
        ${mdn}=    Set Variable If    $row['PCF_NAME'] == $SRAS_NODE_ID    ${mdns}[0]    ${mdns}[1]
        Sras.Sras Noti Row Should Match    ${row}    ${{[$mdn]}}
    END
    ${names}=    Evaluate    sorted(r['PCF_NAME'] for r in $rows)
    ${expected}=    Evaluate    sorted([$SRAS_NODE_ID, $SRAS_NODE_ID_2])
    Lists Should Be Equal    ${names}    ${expected}

TC-SRAS-012 SD 가 다르면 행이 나뉨
    [Documentation]    NODE_ID 는 같고 SD 가 다른 MDN 2건(${SRAS_SD} / ${SRAS_SD_2}) → 2행.
    [Tags]    sras    rd    grouping    db
    ${mdns}=    SRAS TC MDNs    12    2
    Seed SRAS Session    ${mdns}[0]    sd=${SRAS_SD}
    Seed SRAS Session    ${mdns}[1]    sd=${SRAS_SD_2}
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    2    @{mdns}
    ${sds}=    Evaluate    sorted(r['S_NSSAI_SD'] for r in $rows)
    ${expected}=    Evaluate    sorted([$SRAS_SD, $SRAS_SD_2])
    Lists Should Be Equal    ${sds}    ${expected}

TC-SRAS-013 같은 그룹 100건은 한 행
    [Documentation]    같은 그룹 MDN 100건 → 1행, MDN_LIST_CNT 100 (행당 한도 경계).
    [Tags]    sras    rd    grouping    db
    ${mdns}=    SRAS MDN Block    1000    100
    Seed SRAS Sessions    @{mdns}
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${mdns}

TC-SRAS-014 같은 그룹 101건은 100 + 1 행으로 분할
    [Documentation]    같은 그룹 MDN 101건 → 2행(100, 1), MDN 합계 101, 중복 없음, 같은 WORK_ID.
    [Tags]    sras    rd    grouping    db
    ${mdns}=    SRAS MDN Block    1100    101
    Seed SRAS Sessions    @{mdns}
    ${before}=    Get SRAS Work Id
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    2    @{mdns}
    Sras.Sras Noti Should Share Work Id    ${rows}    ${before}
    ${counts}=    Evaluate    sorted(r['MDN_LIST_CNT'] for r in $rows)
    Should Be Equal    ${counts}    ${{[1, 100]}}
    ${all}=    Sras.Sras Noti Mdns    ${rows}
    ${sorted_all}=    Evaluate    sorted($all)
    ${sorted_mdns}=    Evaluate    sorted($mdns)
    Lists Should Be Equal    ${sorted_all}    ${sorted_mdns}    MDN 이 빠지거나 두 번 기록됐습니다

# ════════════════════════════════════════════════════════════════
# 파싱 (CWork::Parser) — 중복 · COUNT · 999건 한도 · MIN 길이
# ════════════════════════════════════════════════════════════════

TC-SRAS-015 요청 안의 중복 MIN 은 한 번만 처리
    [Documentation]    같은 MIN 을 두 번 넣은 RD → MDN 이 한 번만 기록된다(MDN_LIST_CNT 1).
    [Tags]    sras    rd    parser    db
    ${mdns}=    SRAS TC MDNs    15
    Seed SRAS Sessions    @{mdns}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    SRAS RD Should Succeed    ${mins}[0]    ${mins}[0]
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${mdns}

TC-SRAS-016 COUNT 필드와 실제 MIN 수가 달라도 실제 MIN 을 처리
    [Documentation]    COUNT=5 에 MIN 3건 → 3건 모두 처리된다(PG 는 COUNT 를 이력에만 쓴다).
    [Tags]    sras    rd    parser    db
    ${mdns}=    SRAS TC MDNs    16    3
    Seed SRAS Sessions    @{mdns}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    SRAS RD Should Succeed    @{mins}    count=5
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${mdns}

TC-SRAS-017 MIN 999건은 모두 처리
    [Documentation]    MIN 999건(첫·마지막만 세션 있음) → 두 MDN 모두 NOTI 에 있다.
    ...    바디 약 11KB — PG 가 바디를 recv 한 번으로 읽어 분할 도착 시 끊을 수 있다(SPEC "PG receive quirks").
    [Tags]    sras    rd    parser    limit    db
    ${mdns}=    SRAS MDN Block    2000    999
    ${edge}=    Create List    ${mdns}[0]    ${mdns}[-1]
    Seed SRAS Sessions    @{edge}
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    1    @{edge}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${edge}

TC-SRAS-018 MIN 1000건 중 1000번째는 처리 안 됨
    [Documentation]    규격(최대 1000건 처리)과 다르다 — PG 는 999건만 처리한다(CWork.cpp:104-105,
    ...    nIdentCnt 를 먼저 올리고 >= 1000 에서 중단). 999·1000번째에만 세션 → 999번째만 NOTI.
    ...    이 TC 는 현재 코드 동작을 고정한다. PG 가 규격대로 고쳐지면 기대값을 바꾼다.
    [Tags]    sras    rd    parser    limit    db    spec-gap
    ${mdns}=    SRAS MDN Block    3000    1000
    Seed SRAS Session    ${mdns}[998]
    Seed SRAS Session    ${mdns}[999]
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${rows}=    SRAS Noti Rows Should Be    1    ${mdns}[998]    ${mdns}[999]
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${{[$mdns[998]]}}

TC-SRAS-019 10자리가 아닌 MIN 이 섞여도 나머지는 처리
    [Documentation]    ${SRAS_MIN_BAD_LENGTH}(9자리) + 정상 MIN → PG 는 에러 로그만 남기고 정상 MIN 을 처리한다.
    [Tags]    sras    rd    parser    db
    ${mdns}=    SRAS TC MDNs    19
    Seed SRAS Sessions    @{mdns}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    SRAS RD Should Succeed    ${SRAS_MIN_BAD_LENGTH}    @{mins}
    ${rows}=    SRAS Noti Rows Should Be    1    @{mdns}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${mdns}

# ════════════════════════════════════════════════════════════════
# 이력 (T_SRAS_HIST 는 통계 DB — PG 로그 HIST 줄로 판정)
# ════════════════════════════════════════════════════════════════

TC-SRAS-020 이력 기록 요청과 MIN 목록 파일 이름
    [Documentation]    RD 1건 → 로그에 SRAS MIN_LIST NAME [${SRAS_HIST_PATH}/SRAS_MIN_<시각>] 과 HIST 줄 1건,
    ...    HIST 의 BODY_FILE_PATH 가 그 이름과 같다. (파일은 통계 데몬이 쓴다 — 파일 존재는 판정하지 않는다.)
    [Tags]    sras    rd    hist    log
    Skip Unless SRAS Log
    ${mdns}=    SRAS TC MDNs    20
    Seed SRAS Sessions    @{mdns}
    Mark SRAS Log
    SRAS RD For MDNs Should Succeed    @{mdns}
    ${result}=    Get SRAS Hist Since Mark    1
    ${hist}    ${text}=    Set Variable    ${result}[0]    ${result}[1]
    ${names}=    Sras.Sras Parse Min List Names    ${text}
    Length Should Be    ${names}    1    SRAS MIN_LIST NAME 줄 수
    Should Start With    ${names}[0]    ${SRAS_HIST_PATH}/SRAS_MIN_
    Sras.Sras Hist Should Match    ${hist}[0]    body_file_path=${names}[0]    msg_type=RD    station=${SRAS_GROUP_ID}

TC-SRAS-021 이력 값 — 요청·발견·중복 건수
    [Documentation]    MIN 4개(세션 있음 2, 없음 1, 앞 MIN 중복 1) → HIST: RESULT 0000, REQ 4, FOUND 2, DUP 1,
    ...    IMS/LTE/DUAL 0(SA 모드는 노티 건수를 세지 않는다).
    [Tags]    sras    rd    hist    log
    Skip Unless SRAS Log
    ${mdns}=    SRAS TC MDNs    21    3
    Seed SRAS Session    ${mdns}[0]
    Seed SRAS Session    ${mdns}[1]
    ${mins}=    Sras.Sras Mins For    ${mdns}
    Mark SRAS Log
    SRAS RD Should Succeed    @{mins}    ${mins}[0]
    ${result}=    Get SRAS Hist Since Mark    1
    Sras.Sras Hist Should Match    ${result}[0][0]    result=${SRAS_RESULT_SUCCESS}    msg_type=RD
    ...    station=${SRAS_GROUP_ID}    req_min_list_cnt=4    found_min_cnt=2    duplicate_cnt=1
    ...    ims_noti_cnt=0    lte_noti_cnt=0    dual_noti_cnt=0

# ════════════════════════════════════════════════════════════════
# 연속 요청 · 중복 포함 한도 · DB2 이중 INSERT — TC-024 (현재 비활성)
# ════════════════════════════════════════════════════════════════

TC-SRAS-022 연속 RD 는 서로 다른 WORK_ID
    [Documentation]    RD 2건을 차례로 → 각 MDN 은 자기 RD 의 WORK_ID 행에만 있고, 나중 WORK_ID 가 더 크다.
    [Tags]    sras    rd    work-id    db
    ${mdns}=    SRAS TC MDNs    22    2
    Seed SRAS Sessions    @{mdns}
    ${before}=    Get SRAS Work Id
    SRAS RD For MDNs Should Succeed    ${mdns}[0]
    SRAS RD For MDNs Should Succeed    ${mdns}[1]
    ${rows_1}=    SRAS Noti Rows Should Be    1    ${mdns}[0]
    ${rows_2}=    SRAS Noti Rows Should Be    1    ${mdns}[1]
    Sras.Sras Noti Row Should Match    ${rows_1}[0]    ${{[$mdns[0]]}}
    Sras.Sras Noti Row Should Match    ${rows_2}[0]    ${{[$mdns[1]]}}
    ${work_1}=    Sras.Sras Noti Should Share Work Id    ${rows_1}    ${before}
    Sras.Sras Noti Should Share Work Id    ${rows_2}    ${work_1}

TC-SRAS-023 중복 MIN 도 999건 한도에 포함
    [Documentation]    서로 다른 MIN 998건 + 첫 MIN 중복 1건 + 새 MIN 1건(1000번째) → 새 MIN 은 처리되지 않는다.
    ...    PG 가 중복 검사보다 먼저 카운터를 올리기 때문이다(CWork.cpp:104). 998번째에만 세션을 함께 넣어 대조한다.
    [Tags]    sras    rd    parser    limit    db    known-issue
    ${mdns}=    SRAS MDN Block    4000    999
    ${distinct}=    Get Slice From List    ${mdns}    0    998
    ${last}=    Set Variable    ${mdns}[998]
    Seed SRAS Session    ${distinct}[-1]
    Seed SRAS Session    ${last}
    ${mins}=    Sras.Sras Mins For    ${distinct}
    ${last_min}=    Sras.Sras Mdn To Min    ${last}
    SRAS RD Should Succeed    @{mins}    ${mins}[0]    ${last_min}
    ${rows}=    SRAS Noti Rows Should Be    1    ${distinct}[-1]    ${last}
    Sras.Sras Noti Row Should Match    ${rows}[0]    ${{[$distinct[-1]]}}

#TC-SRAS-024 ALTIBASE_USE=Y 면 NOTI 를 두 DB 에 같게 INSERT
#    [Documentation]    [COMMON] ALTIBASE_USE=Y → 골디락스(DB1)와 알티베이스(DB2)에 같은 NOTI 행.
#    ...    ${PDB_CONNSTR_2}(환경변수 PG_PDB_CONNSTR_2)가 없거나 ALTIBASE_USE 가 Y 가 아니면 건너뛴다.
#    ...    비활성: dev 에 DB2(알티베이스, PG_PDB_CONNSTR_2)가 없어 늘 SKIP 이다 — DB2 를 붙이고 ALTIBASE_USE=Y 이면 주석을 푼다.
#    [Tags]    sras    rd    db
#    Skip If    $SRAS_DB_CONN_2 is None    DB2(${PDB_CONNSTR_2}) 미설정 — 알티베이스 NOTI 확인 생략
#    Skip If    not str($SRAS_ALTIBASE_USE).strip().upper().startswith('Y')    [COMMON] ALTIBASE_USE=${SRAS_ALTIBASE_USE} — PG 가 DB2 에 넣지 않는다
#    ${mdns}=    SRAS TC MDNs    24
#    Seed SRAS Sessions    @{mdns}
#    SRAS RD For MDNs Should Succeed    @{mdns}
#    ${rows_1}=    SRAS Noti Rows Should Be    1    @{mdns}
#    ${rows_2}=    Get SRAS Noti Rows    @{mdns}    conn=${SRAS_DB_CONN_2}
#    Sras.Sras Noti Rows Should Be Equal    ${rows_1}    ${rows_2}

# ════════════════════════════════════════════════════════════════
# NSA 모드 — TC-025 ~ 030 (현재 비활성)
#   MODE 가 'SA' 가 아니면 T_SESSION_INFO(OPTION 별 APN)를 조회해 세션마다 RBus 'D' 노티를 보낸다.
#   비활성 사유: 이 도구에 RBus 수신(PCRF 역할) 시뮬레이터가 없고, dev PG(141)는 MODE=SA 다.
#   켜려면 NSA 환경(MODE≠SA, 재기동)과 RBus 수신 판정 수단이 먼저 있어야 한다 — SPEC "NSA mode".
# ════════════════════════════════════════════════════════════════

#TC-SRAS-025 NSA 기본 노티
#    [Documentation]    T_SESSION_INFO APN=ims 세션 1건(OPTION=1) → RBus 'D' 노티 1건, MDN·SESSION_ID·APN·HOST 일치, V2000.
#    ...    비활성: RBus 수신 시뮬레이터 없음, dev PG MODE=SA.
#    [Tags]    sras    nsa

#TC-SRAS-026 NSA OPTION 필터
#    [Documentation]    같은 MDN 에 ims·lte 세션(OPTION=1) → ims 세션 1건만 노티. 비활성: 위와 같음.
#    [Tags]    sras    nsa

#TC-SRAS-027 NSA 세션 없음
#    [Documentation]    세션 없는 MIN → 0000, 노티 없음. 비활성: 위와 같음.
#    [Tags]    sras    nsa

#TC-SRAS-028 NSA DESTINATION_HOST 토큰
#    [Documentation]    DESTINATION_HOST 토큰 2개 → 두 번째 토큰 대상으로 송신. 비활성: 위와 같음.
#    [Tags]    sras    nsa

#TC-SRAS-029 NSA 는 WORK_ID·NOTI 행을 만들지 않음
#    [Documentation]    RD 1건 → WORK_ID 그대로, T_PCF_SESSION_NOTI 행 없음. 비활성: 위와 같음.
#    [Tags]    sras    nsa

#TC-SRAS-030 NSA 이력 값
#    [Documentation]    ims 세션 2건 + 없음 1건 → HIST FOUND 2, IMS 2, LTE 0, DUAL 0. 비활성: 위와 같음.
#    [Tags]    sras    nsa
