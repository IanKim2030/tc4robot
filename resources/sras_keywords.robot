*** Settings ***
Documentation
...    SRAS(Session Detach) 키워드 — 도구가 SRAS/NMC 클라이언트 역할로 PG.SRAS(SRAS201)에 접속한다.
...
...    [인터페이스]
...      제어 채널 : 도구 → PG ${SRAS_PG_HOST}:${SRAS_PORT} (PG 가 서버, 클라이언트 1개만 처리)
...                  17B 헤더(GROUP_ID 3 / MSG_TYPE 3 / BODY_SIZE 11, NUL 종료) + 바디
...      PDB       : 시딩 T_SMF_SESSION_INFO(SA)·T_SESSION_INFO(NSA)(DB1), 판정 T_GLOBAL_VAL·T_PCF_SESSION_NOTI(DB1)
...      PG 로그   : 이력 값(HIST) — T_SRAS_HIST 는 통계 DB 로 가서 PDB 로 볼 수 없다
...                  NSA(LTE) 모드의 RBus 노티는 도구가 받지 않는다 — SRAS201 로그(HIST 노티 건수)로 판정
...
...    [모드] PG_V2.cfg [SRAS] MODE 로 TC 를 고른다 — Test Setup 이 맞지 않는 TC 를 SKIP 한다.
...      태그 sa  : MODE=SA 에서만 / 태그 nsa : MODE≠SA(NSA·LTE)에서만 / 둘 다 없음 : 두 모드 공통
...
...    [Suite 정책]
...      Suite Setup    : Prepare SRAS Suite — 설정 확정(PG_V2.cfg) → 전제 확인 → PDB 접속
...                       → 시험 MDN 대역 정리 → PG 접속·HR/HA(국사 확인) → keepalive 시작
...      Test Setup     : Check SRAS Socket (모드가 맞지 않으면 SKIP, 연결이 닫혀 있으면 슈트 중단)
...      TC 판정        : RD 응답 → HR/HA 장벽(처리 완료) → PDB 행 / 로그
...      Test Teardown  : Cleanup SRAS Test Data — 이 TC 가 시딩한 MDN 의 세션·NOTI 행 삭제
...      Suite Teardown : Close SRAS Suite — keepalive 중지 → 연결 종료 → 대역 정리 → PDB 종료
...
...    상세: tests/sras/SPEC.md
Library    Collections
Library    ${CURDIR}/../libraries/SrasHelper.py    WITH NAME    Sras
Library    ${CURDIR}/../libraries/PdbHelper.py    WITH NAME    SrasDb
Library    ${CURDIR}/../libraries/RuntimeConfig.py    WITH NAME    Runtime
Resource   ${CURDIR}/sras_variables.robot
Resource   ${CURDIR}/ssh_keywords.robot


*** Variables ***
${SRAS_CLIENT}           ${NONE}
${SRAS_DB_CONN}          ${NONE}
${SRAS_DB_CONN_2}        ${NONE}
${SRAS_TELECENTER_ID}    ${EMPTY}    # T_GLOBAL_VAL PACKAGE_ID — ${SRAS_PKG_ID} 로 정한다(01/11/51/61)
${SRAS_IS_SA}            ${TRUE}     # Resolve SRAS Settings 가 [SRAS] MODE 로 정한다
${SRAS_NSA_APNS}         ${NONE}     # NSA 모드에서 OPTION 별 시험 APN(selected/excluded/dual)


*** Keywords ***

# ══════════════════════════════════════════════════════════════════
# Suite 수명주기
# ══════════════════════════════════════════════════════════════════

Prepare SRAS Suite
    [Documentation]
    ...    SRAS 슈트 Suite Setup. 시험 환경이 준비되지 않으면 TC 를 **수행하지 않고 실패**로 끝낸다
    ...    (설정값 없음 / 모드별 전제 불일치 / PDB 접속 실패 / PG 미응답 등). 각 TC 는
    ...    "Parent suite setup failed: SRAS TC 미수행 — <이유>" 로 FAIL 된다.
    ${status}    ${error}=    Run Keyword And Ignore Error    Start SRAS Session
    IF    $status == 'FAIL'
        Log    [Suite] SRAS TC 미수행 — ${error}    level=ERROR
        Fail    SRAS TC 미수행 — ${error}
    END

Start SRAS Session
    [Documentation]    설정 확정 → 전제 확인 → PDB 접속 → 대역 정리 → PG 접속(HR/HA) → keepalive.
    Resolve SRAS Settings
    Check SRAS Prerequisites
    Wait PG Processes Active    ${SRAS_PROCESS}
    Connect SRAS DB
    IF    ${SRAS_CLEANUP}    Cleanup SRAS MDN Range
    Log    [Suite] PG.SRAS 접속 → ${SRAS_PG_HOST}:${SRAS_PORT}    console=True
    ${client}=    Sras.Sras Connect    ${SRAS_PG_HOST}    ${SRAS_PORT}    ${SRAS_TIMEOUT}
    Set Suite Variable    ${SRAS_CLIENT}    ${client}
    ${probe}=    Set Variable If    $SRAS_GROUP_ID    ${SRAS_GROUP_ID}    SS
    ${status}    ${ha}=    Run Keyword And Ignore Error
    ...    Sras.Sras Health Check    ${SRAS_CLIENT}    ${probe}    ${SRAS_TIMEOUT}
    IF    $status == 'FAIL'
        Fail    접속 후 HR 에 HA 가 오지 않습니다 — ${ha}. PG.SRAS 는 클라이언트 1개만 처리하므로 다른 SRAS/NMC 클라이언트가 이미 붙어 있을 수 있습니다.
    END
    IF    not $SRAS_GROUP_ID
        Set Suite Variable    ${SRAS_GROUP_ID}    ${ha}[group_id]
    ELSE IF    $SRAS_GROUP_ID != $ha['group_id']
        Fail    SRAS_GROUP_ID=${SRAS_GROUP_ID} 인데 PG 국사는 ${ha}[group_id] 입니다 — RD 가 모두 1002 가 됩니다. SRAS_GROUP_ID 를 비우거나 ${ha}[group_id] 로 주십시오.
    END
    Sras.Sras Keepalive Start    ${SRAS_CLIENT}    ${SRAS_GROUP_ID}    ${SRAS_KEEPALIVE_INTERVAL}
    Log    [Suite] PG.SRAS 접속 완료 — 국사 ${SRAS_GROUP_ID}, keepalive HR ${SRAS_KEEPALIVE_INTERVAL}s (PG 무수신 종료 ${SRAS_HEALTH_CHECK_TIME}s)    console=True

Resolve SRAS Settings
    [Documentation]    CLI > 환경 파일 > PG_V2.cfg [SRAS]/[COMMON] > 기본값 순으로 확정한 값을 슈트 변수로 둔다.
    ${values}=    Runtime.Resolve Settings    sras
    ...    SRAS_PORT    SRAS_HEALTH_CHECK_TIME    SRAS_MODE    SRAS_OPTION    SRAS_DNN_CFG
    ...    SRAS_PCRF_SUPPORT    SRAS_ALTIBASE_USE    SRAS_HIST_PATH
    FOR    ${name}    ${value}    IN    &{values}
        Set Suite Variable    \${${name}}    ${value}
    END
    ${tele}=    Sras.Sras Telecenter Id    ${SRAS_PKG_ID}
    Set Suite Variable    ${SRAS_TELECENTER_ID}    ${tele}
    # PG 는 MODE 가 정확히 'SA' 일 때만 SA 경로다(CWork::Processing) — 'LTE'·'NSA'·값 없음은 모두 NSA 경로.
    ${is_sa}=    Evaluate    str($SRAS_MODE) == 'SA'
    Set Suite Variable    ${SRAS_IS_SA}    ${is_sa}
    IF    ${is_sa}
        Log    [Suite] SRAS MODE=${SRAS_MODE}(SA 경로) DNN=${SRAS_DNN_CFG} PCRF_SUPPORT=${SRAS_PCRF_SUPPORT} ALTIBASE_USE=${SRAS_ALTIBASE_USE} PKG_ID=${SRAS_PKG_ID}(WORK_ID PACKAGE_ID ${tele}) — nsa 태그 TC 는 SKIP    console=True
    ELSE
        Log    [Suite] SRAS MODE=${SRAS_MODE}(NSA 경로) OPTION=${SRAS_OPTION} PCRF_SUPPORT=${SRAS_PCRF_SUPPORT} PKG_ID=${SRAS_PKG_ID} — sa 태그 TC 는 SKIP    console=True
    END

Check SRAS Prerequisites
    [Documentation]
    ...    PG cfg 는 고치지 않는다 — 맞지 않는 항목을 모두 모아 실패한다.
    ...    공통:
    ...    - [COMMON] PCRF_SUPPORT 가 Y 가 아님 (Y 면 PG 가 알티베이스를 조회 — 시딩 DB(DB1)와 달라진다)
    ...    - keepalive 주기 < HEALTH_CHECK_TIME
    ...    SA (MODE=SA):
    ...    - [SRAS] DNN 에 ${SRAS_DNN_5G}·${SRAS_DNN_IMS} 가 있고 ${SRAS_DNN_OUT} 은 없음
    ...    NSA (MODE≠SA, LTE):
    ...    - [SRAS] OPTION 이 1/2/3/A (그 밖이면 PG 가 세션을 하나도 조회하지 않는다)
    ...    - SRAS_LOG·PG_SSH_USER 가 있음 (RBus 노티는 도구가 받지 않아 SRAS201 로그로만 판정한다)
    ${problems}=    Create List
    IF    str($SRAS_PCRF_SUPPORT).strip().upper().startswith('Y')
        Append To List    ${problems}    [COMMON] PCRF_SUPPORT=${SRAS_PCRF_SUPPORT} — PG 가 알티베이스에서 세션을 찾습니다. 시딩 DB(PDB_CONNSTR)를 그 DB 로 맞춘 뒤 이 확인을 조정하십시오
    END
    IF    ${SRAS_IS_SA}
        @{dnns}=    Evaluate    [d.strip() for d in str($SRAS_DNN_CFG).split(',') if d.strip()]
        FOR    ${dnn}    IN    ${SRAS_DNN_5G}    ${SRAS_DNN_IMS}
            IF    $dnn not in $dnns
                Append To List    ${problems}    [SRAS] DNN=${SRAS_DNN_CFG} 에 ${dnn} 이 없습니다(시딩 세션 DNN)
            END
        END
        IF    $SRAS_DNN_OUT in $dnns
            Append To List    ${problems}    [SRAS] DNN=${SRAS_DNN_CFG} 에 SRAS_DNN_OUT=${SRAS_DNN_OUT} 이 있습니다 — 다른 DNN 을 SRAS_DNN_OUT 으로 주십시오
        END
    ELSE
        ${status}    ${apns}=    Run Keyword And Ignore Error    Sras.Sras Nsa Apns    ${SRAS_OPTION}
        IF    $status == 'PASS'
            Set Suite Variable    ${SRAS_NSA_APNS}    ${apns}
            Log    [Suite] NSA 시험 APN — 대상 ${apns}[selected] / 제외 ${apns}[excluded] / DUAL ${apns}[dual]    console=True
        ELSE
            Append To List    ${problems}    [SRAS] OPTION=${SRAS_OPTION} — NSA 경로는 OPTION 1/2/3/A 중 하나여야 세션을 조회합니다
        END
        IF    not $SRAS_LOG or not $PG_SSH_USER
            Append To List    ${problems}    SRAS_LOG 또는 PG_SSH_USER 가 비어 있습니다 — NSA TC 는 SRAS201 로그로 판정합니다
        END
    END
    IF    float($SRAS_KEEPALIVE_INTERVAL) >= float($SRAS_HEALTH_CHECK_TIME)
        Append To List    ${problems}    SRAS_KEEPALIVE_INTERVAL=${SRAS_KEEPALIVE_INTERVAL} 이 HEALTH_CHECK_TIME=${SRAS_HEALTH_CHECK_TIME} 보다 작아야 합니다
    END
    IF    $problems
        ${detail}=    Evaluate    ' / '.join($problems)
        Fail    SRAS 전제 불일치 — ${detail}
    END

Connect SRAS DB
    [Documentation]
    ...    PDB 접속(슈트당 1회). 접속 문자열은 인자로 넘기지 않는다(비밀번호 — docs/shared/PDB.md).
    ...    ${PDB_CONNSTR_2} 가 있으면 두 번째 DB 에도 붙는다 — 그쪽 NOTI 정리용(DB2 이중 INSERT TC 는 뺐다).
    ${shown}=    SrasDb.Masked Conn Str
    Log    [Suite] PDB 접속 — ${shown}    console=True
    ${conn}=    SrasDb.Db Connect    timeout=${PDB_TIMEOUT}    autocommit=${PDB_AUTOCOMMIT}
    Set Suite Variable    ${SRAS_DB_CONN}    ${conn}
    ${has_2nd}=    SrasDb.Has Second Db
    IF    ${has_2nd}
        ${shown_2}=    SrasDb.Masked Conn Str    which=2
        Log    [Suite] 두 번째 PDB 접속 — ${shown_2}    console=True
        ${conn_2}=    SrasDb.Db Connect    timeout=${PDB_TIMEOUT}    autocommit=${PDB_AUTOCOMMIT}    which=2
        Set Suite Variable    ${SRAS_DB_CONN_2}    ${conn_2}
    END

Cleanup SRAS MDN Range
    [Documentation]    시험 MDN 대역(${SRAS_MDN_BASE}*)과 '0' 시작 MIN 의 MDN(MIN 그대로) 행을 지운다 — 이전 실행 잔여물 정리.
    ${zero_mdn}=    Sras.Sras Min To Mdn    ${SRAS_MIN_ZERO_LEAD}
    ${done}=    Sras.Sras Delete By Prefix    ${SRAS_DB_CONN}    ${SRAS_MDN_BASE}
    ${lte}=    Sras.Sras Delete Lte By Prefix    ${SRAS_DB_CONN}    ${SRAS_MDN_BASE}
    Sras.Sras Delete Sessions    ${SRAS_DB_CONN}    ${{[$zero_mdn]}}
    Sras.Sras Delete Noti    ${SRAS_DB_CONN}    ${{[$zero_mdn]}}
    Log    [Suite] 시험 대역 정리(DB1) — ${SRAS_MDN_BASE}* SMF 세션 ${done}[sessions]행, LTE 세션 ${lte}행, NOTI ${done}[noti]행    console=True
    IF    $SRAS_DB_CONN_2 is not None
        ${done_2}=    Sras.Sras Delete By Prefix    ${SRAS_DB_CONN_2}    ${SRAS_MDN_BASE}    sessions=${FALSE}
        Sras.Sras Delete Noti    ${SRAS_DB_CONN_2}    ${{[$zero_mdn]}}
        Log    [Suite] 시험 대역 정리(DB2) — NOTI ${done_2}[noti]행    console=True
    END

Close SRAS Suite
    [Documentation]    keepalive 중지 → 연결 종료 → 시험 대역 정리 → PDB 종료. 실패해도 나머지 단계는 계속한다.
    Run Keyword And Ignore Error    Sras.Sras Close    ${SRAS_CLIENT}
    IF    ${SRAS_CLEANUP} and $SRAS_DB_CONN is not None
        Run Keyword And Ignore Error    Cleanup SRAS MDN Range
    END
    IF    $SRAS_DB_CONN is not None
        Run Keyword And Ignore Error    SrasDb.Db Close    ${SRAS_DB_CONN}
    END
    IF    $SRAS_DB_CONN_2 is not None
        Run Keyword And Ignore Error    SrasDb.Db Close    ${SRAS_DB_CONN_2}
    END

Check SRAS Socket
    [Documentation]    모드가 맞지 않는 TC 는 SKIP 한다(태그 sa/nsa). PG 가 연결을 닫았으면 슈트를 중단한다(Fatal Error).
    ...    이 TC 가 시딩할 MDN 목록을 비운다.
    Skip If    'nsa' in $TEST_TAGS and ${SRAS_IS_SA}    NSA(LTE) 전용 TC — PG [SRAS] MODE=${SRAS_MODE}
    Skip If    'sa' in $TEST_TAGS and not ${SRAS_IS_SA}    SA 전용 TC — PG [SRAS] MODE=${SRAS_MODE}(NSA 경로)
    ${alive}=    Sras.Sras Is Connected    ${SRAS_CLIENT}
    IF    not ${alive}
        ${why}=    Sras.Sras Close Reason    ${SRAS_CLIENT}
        Fatal Error    PG.SRAS 연결이 닫혀 있습니다 — ${why}
    END
    @{empty}=    Create List
    Set Test Variable    @{SRAS_TC_MDNS}    @{empty}

Cleanup SRAS Test Data
    [Documentation]    이 TC 가 시딩한 MDN 의 세션(DB1 SMF·LTE)과 NOTI 행(DB1, DB2)을 지운다.
    ${mdns}=    Get Variable Value    \${SRAS_TC_MDNS}    ${{[]}}
    IF    not $mdns or $SRAS_DB_CONN is None    RETURN
    Sras.Sras Delete Sessions    ${SRAS_DB_CONN}    ${mdns}
    Sras.Sras Delete Lte Sessions    ${SRAS_DB_CONN}    ${mdns}
    Sras.Sras Delete Noti    ${SRAS_DB_CONN}    ${mdns}
    IF    $SRAS_DB_CONN_2 is not None
        Sras.Sras Delete Noti    ${SRAS_DB_CONN_2}    ${mdns}
    END

# ══════════════════════════════════════════════════════════════════
# 시험 번호 · 세션 시딩
# ══════════════════════════════════════════════════════════════════

SRAS TC MDNs
    [Documentation]    TC 번호별 소수 건 MDN 구간 — 시작 번호 = TC 번호 × ${SRAS_IDX_SMALL_STEP}.
    [Arguments]    ${tc_no}    ${count}=1
    ${start}=    Evaluate    int($tc_no) * int($SRAS_IDX_SMALL_STEP)
    ${mdns}=    Sras.Sras Test Mdns    ${SRAS_MDN_BASE}    ${start}    ${count}
    RETURN    ${mdns}

SRAS MDN Block
    [Documentation]    큰 구간 MDN — ${SRAS_MDN_BASE} + 4자리 번호 ${start}부터 ${count}개.
    [Arguments]    ${start}    ${count}
    ${mdns}=    Sras.Sras Test Mdns    ${SRAS_MDN_BASE}    ${start}    ${count}
    RETURN    ${mdns}

Seed SRAS Session
    [Documentation]
    ...    T_SMF_SESSION_INFO(DB1)에 세션 1건을 넣는다. 이 TC 에서 처음 쓰는 MDN 이면 먼저 그 MDN 의
    ...    세션·NOTI 행을 지워 시작 상태를 고정한다. Test Teardown 이 지우도록 목록에 남긴다.
    [Arguments]    ${mdn}    ${dnn}=${SRAS_DNN_5G}    ${sst}=${SRAS_SST}    ${sd}=${SRAS_SD}
    ...            ${node_id}=${SRAS_NODE_ID}    ${pdu_session_id}=2
    Reset SRAS MDN    ${mdn}
    ${policy}=    Sras.Sras Seed Session    ${SRAS_DB_CONN}    ${mdn}    ${dnn}    ${sst}    ${sd}    ${node_id}
    ...    pdu_session_id=${pdu_session_id}
    Log    세션 시딩 — MDN=${mdn} DNN=${dnn} SST=${sst} SD=${sd} NODE_ID=${node_id} (SM_POLICY_ID=${policy})

Reset SRAS MDN
    [Documentation]    (내부) 이 TC 에서 처음 쓰는 MDN 이면 그 MDN 의 세션(SMF·LTE)·NOTI 행을 지우고 정리 목록에 넣는다.
    [Arguments]    ${mdn}
    IF    $mdn in $SRAS_TC_MDNS    RETURN
    Sras.Sras Delete Sessions    ${SRAS_DB_CONN}    ${{[$mdn]}}
    Sras.Sras Delete Lte Sessions    ${SRAS_DB_CONN}    ${{[$mdn]}}
    Sras.Sras Delete Noti    ${SRAS_DB_CONN}    ${{[$mdn]}}
    Append To List    ${SRAS_TC_MDNS}    ${mdn}

Seed SRAS LTE Session
    [Documentation]
    ...    NSA(LTE) 모드용 — T_SESSION_INFO(DB1)에 세션 1건. DESTINATION_HOST 기본값은 ${SRAS_NSA_HOST_PREFIX}${SRAS_NSA_PCRF_NAME}.
    ...    한 MDN 에 세션을 더 넣을 때는 ${seq} 를 바꾼다(SESSION_ID <MIN>_SRAS<seq>).
    [Arguments]    ${mdn}    ${apn}    ${host}=${SRAS_NSA_HOST_PREFIX}${SRAS_NSA_PCRF_NAME}
    ...            ${service_id}=${SRAS_NSA_SERVICE_ID}    ${seq}=1
    Reset SRAS MDN    ${mdn}
    ${sid}=    Sras.Sras Seed Lte Session    ${SRAS_DB_CONN}    ${mdn}    ${apn}    ${host}    ${service_id}    seq=${seq}
    Log    LTE 세션 시딩 — MDN=${mdn} APN=${apn} DESTINATION_HOST=${host} SERVICE_ID=${service_id} (SESSION_ID=${sid})
    RETURN    ${sid}

Seed SRAS Sessions
    [Documentation]    기본 속성(DNN ${SRAS_DNN_5G}, SST ${SRAS_SST}, SD ${SRAS_SD}, NODE_ID ${SRAS_NODE_ID})으로 MDN 마다 세션 1건.
    [Arguments]    @{mdns}
    FOR    ${mdn}    IN    @{mdns}
        Seed SRAS Session    ${mdn}
    END

# ══════════════════════════════════════════════════════════════════
# 전문 송수신
# ══════════════════════════════════════════════════════════════════

Send SRAS RD
    [Documentation]    RD 1건(헤더+바디 한 번에 송신)을 보내고 RD 응답 프레임을 돌려준다. 판정은 하지 않는다.
    [Arguments]    @{mins}    ${count}=${NONE}    ${group_id}=${SRAS_GROUP_ID}
    ${frame}=    Sras.Sras Send Rd    ${SRAS_CLIENT}    ${group_id}    ${mins}    ${count}    ${SRAS_TIMEOUT}
    Log    RD 송신 MIN ${frame}[request_body_size]B → ${frame}[msg_type] RESULT=${frame}[result] (건너뛴 HA ${frame}[skipped_ha])
    RETURN    ${frame}

Wait SRAS Processed
    [Documentation]    HR→HA 장벽 — 앞서 보낸 RD 의 처리(조회·NOTI INSERT·이력)가 끝났음을 보장한다.
    Sras.Sras Wait Processed    ${SRAS_CLIENT}    ${SRAS_GROUP_ID}    ${SRAS_PROCESS_WAIT}

SRAS RD Should Succeed
    [Documentation]    RD 응답이 RD/0000/BODY_SIZE 5/PG 국사인지 보고 처리 완료까지 기다린다.
    [Arguments]    @{mins}    ${count}=${NONE}
    ${frame}=    Send SRAS RD    @{mins}    count=${count}
    Sras.Sras Response Should Be    ${frame}    RD    result=${SRAS_RESULT_SUCCESS}    body_size=5    group_id=${SRAS_GROUP_ID}
    Wait SRAS Processed
    RETURN    ${frame}

SRAS RD For MDNs Should Succeed
    [Documentation]    MDN 목록을 기본 규칙(MIN = MDN 앞 '0' 제거)으로 MIN 으로 바꿔 RD 를 보낸다.
    [Arguments]    @{mdns}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    ${frame}=    SRAS RD Should Succeed    @{mins}
    RETURN    ${frame}

# ══════════════════════════════════════════════════════════════════
# PDB 판정
# ══════════════════════════════════════════════════════════════════

Get SRAS Work Id
    [Documentation]    T_GLOBAL_VAL SESS_DETACH_WORK_ID 현재 값(DB1, PACKAGE_ID ${SRAS_TELECENTER_ID}).
    ${value}=    Sras.Sras Work Id    ${SRAS_DB_CONN}    ${SRAS_TELECENTER_ID}
    RETURN    ${value}

Get SRAS Noti Rows
    [Documentation]    MDN_LIST 에 주어진 MDN 이 든 T_PCF_SESSION_NOTI 행.
    [Arguments]    @{mdns}    ${conn}=${SRAS_DB_CONN}
    ${rows}=    Sras.Sras Noti Rows    ${conn}    ${mdns}
    RETURN    ${rows}

SRAS Noti Rows Should Be
    [Documentation]    처리 완료(장벽) 뒤 NOTI 행이 ${count} 건이 될 때까지 ${SRAS_DB_WAIT} 안에서 다시 본다. 행 목록을 돌려준다.
    [Arguments]    ${count}    @{mdns}
    ${rows}=    Wait Until Keyword Succeeds    ${SRAS_DB_WAIT}    ${SRAS_DB_WAIT_INTERVAL}
    ...    SRAS Noti Row Count    ${count}    @{mdns}
    RETURN    ${rows}

SRAS Noti Row Count
    [Documentation]    (내부) 행 수를 한 번 확인한다.
    [Arguments]    ${count}    @{mdns}
    ${rows}=    Get SRAS Noti Rows    @{mdns}
    Sras.Sras Noti Row Count Should Be    ${rows}    ${count}
    RETURN    ${rows}

SRAS Noti Should Be Empty
    [Documentation]    처리 완료(장벽) 뒤 MDN 이 든 NOTI 행이 없어야 한다.
    [Arguments]    @{mdns}
    ${rows}=    Get SRAS Noti Rows    @{mdns}
    Sras.Sras Noti Should Be Empty    ${rows}    MDN ${mdns}

# ══════════════════════════════════════════════════════════════════
# PG 로그 판정 (이력 값)
# ══════════════════════════════════════════════════════════════════

Skip Unless SRAS Log
    [Documentation]    로그 판정 TC 는 ${SRAS_LOG} 와 ${PG_SSH_USER}(비밀번호 PG_PWD_SSH 또는 키)가 있어야 돈다.
    Skip If    not $SRAS_LOG or not $PG_SSH_USER    SRAS 로그 판정 생략 — SRAS_LOG 또는 PG_SSH_USER 가 비어 있음

Mark SRAS Log
    [Documentation]    RD 전에 SRAS 로그의 현재 끝 위치를 기억한다.
    ${mark}=    Sras.Sras Log Mark    ${PG_HOST}    ${PG_SSH_USER}    ${SRAS_LOG}    ${PG_SSH_KEY_FILE}
    Set Test Variable    ${SRAS_LOG_MARK}    ${mark}

Get SRAS Hist Since Mark
    [Documentation]    기억한 위치 뒤에 찍힌 HIST 줄이 ${expected} 건이 될 때까지 기다려 [이력 목록, 로그 본문] 을 돌려준다.
    [Arguments]    ${expected}=1
    ${result}=    Wait Until Keyword Succeeds    ${SRAS_LOG_WAIT}    1s    SRAS Hist Count    ${expected}
    RETURN    ${result}

SRAS Hist Count
    [Documentation]    (내부) 기억한 위치 뒤 HIST 줄 수를 한 번 확인한다.
    [Arguments]    ${expected}
    ${text}=    Sras.Sras Log Since    ${PG_HOST}    ${PG_SSH_USER}    ${SRAS_LOG_MARK}    ${PG_SSH_KEY_FILE}
    ${hist}=    Sras.Sras Parse Hist Lines    ${text}
    Length Should Be    ${hist}    ${expected}    RD 뒤 SRAS 로그의 HIST INSERT SUCCESS 줄 수
    RETURN    ${{[$hist, $text]}}

# ══════════════════════════════════════════════════════════════════
# NSA(LTE) 모드 판정 — SRAS201 로그
# ══════════════════════════════════════════════════════════════════

SRAS NSA RD
    [Documentation]
    ...    로그 위치 기억 → RD(0000) → 처리 완료(장벽) → HIST 줄 1건을 기다려 [HIST, 로그 본문] 을 돌려준다.
    ...    DEBUG 줄(Send Noti / ##RBus Noti Success)은 LOG_LEVEL 에 따라 없을 수 있어 참고로만 남긴다.
    [Arguments]    @{mins}
    Mark SRAS Log
    SRAS RD Should Succeed    @{mins}
    ${result}=    Get SRAS Hist Since Mark    1
    ${hist}    ${text}=    Set Variable    ${result}[0][0]    ${result}[1]
    FOR    ${needle}    IN    FOUND SESSION CNT    NOT FOUND SESSION    Send Noti [    RBus Noti Success    SendNew Failed    does Not Exist
        ${lines}=    Sras.Sras Log Lines With    ${text}    ${needle}
        IF    $lines    Log    [참고] ${needle}: ${lines}
    END
    RETURN    ${hist}    ${text}

SRAS NSA RD For MDNs
    [Documentation]    MDN 목록을 MIN 으로 바꿔 SRAS NSA RD 를 보낸다.
    [Arguments]    @{mdns}
    ${mins}=    Sras.Sras Mins For    ${mdns}
    ${hist}    ${text}=    SRAS NSA RD    @{mins}
    RETURN    ${hist}    ${text}

SRAS NSA Hist Should Be
    [Documentation]
    ...    HIST 의 요청·중복 건수와, 찾은 세션 목록 ${sessions}([(MDN, APN, 송신 성공 여부)])에서 PG 규칙대로
    ...    계산한 발견·IMS·LTE·DUAL 건수를 비교한다(Sras Nsa Expected Hist — CWork::Processing).
    [Arguments]    ${hist}    ${req}    ${sessions}    ${dup}=0
    ${expected}=    Sras.Sras Nsa Expected Hist    ${sessions}
    Log    NSA HIST 기대값 — ${expected} (세션 ${sessions})
    Sras.Sras Hist Should Match    ${hist}    result=${SRAS_RESULT_SUCCESS}    msg_type=RD    station=${SRAS_GROUP_ID}
    ...    req_min_list_cnt=${req}    duplicate_cnt=${dup}    &{expected}
