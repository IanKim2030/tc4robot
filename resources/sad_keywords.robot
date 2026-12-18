*** Settings ***
Documentation
...    SAD(Session Detach — OAM 명령) 키워드. 도구가 PG 호스트에서 pfmCMD 를 실행하고,
...    PCF-ROBOT RBUS 수신기(${TOOL_HOST}:${SAD_RBUS_PORT})로 노티를 받는다.
...
...    [인터페이스]
...      트리거 : SSH ${PG_SSH_USER}@${PG_HOST} → `pfmCMD $PKGID 000002 020804 0 <코드> D,<인자>`
...               출력은 항상 "command success!" — 결과는 보지 않는다
...      PDB    : 시딩 T_SESSION_INFO(LTE 세션)
...      로그   : SAD201 로그 — 대상 건수, 송신 실패 사유, 완료 줄 [total / succ]
...      RBUS   : PCF-ROBOT 수신 — 받은 바이트만 모은다(응답하지 않음)
...
...    [Suite 정책]
...      Suite Setup    : Prepare SAD Suite — 설정 확정 → 전제 확인 → PDB 접속 → 대역 정리 → RBUS 수신 시작
...      Test Setup     : Start SAD Test — 이 TC 의 MIN 목록 초기화
...      Test Teardown  : Cleanup SAD Test Data — 이 TC 가 시딩한 세션 삭제
...      Suite Teardown : Close SAD Suite — RBUS 수신 종료 → 대역 정리 → PDB 종료
...
...    상세: tests/sad/SPEC.md
Library    Collections
Library    ${CURDIR}/../libraries/SadHelper.py    WITH NAME    Sad
Library    ${CURDIR}/../libraries/SrasHelper.py    WITH NAME    SadSmf    # 1005·1006 — SMF 세션 · T_PCF_SESSION_NOTI · WORK_ID
Library    ${CURDIR}/../libraries/PdbHelper.py    WITH NAME    SadDb
Library    ${CURDIR}/../libraries/RuntimeConfig.py    WITH NAME    Runtime
Resource   ${CURDIR}/sad_variables.robot
Resource   ${CURDIR}/ssh_keywords.robot


*** Variables ***
${SAD_DB_CONN}       ${NONE}
${SAD_DB_CONN_2}     ${NONE}    # ${PDB_CONNSTR_2} 가 있을 때 — 1005·1006 노티 정리용(ALTIBASE_USE=Y 면 PG 가 그쪽에도 넣는다)
${SAD_RBUS}          ${NONE}
${SAD_MIN_FIRST}     ${EMPTY}    # config/env/<env>.py
${SAD_MIN_LAST}      ${EMPTY}
${SAD_1003_MIN_FIRST}    ${EMPTY}    # 1003 대역 — config/env/<env>.py
${SAD_1003_MIN_LAST}     ${EMPTY}
${SAD_1004_MIN_FIRST}    ${EMPTY}    # 1004 대역 — config/env/<env>.py
${SAD_1004_MIN_LAST}     ${EMPTY}
${SAD_1005_MIN_FIRST}    ${EMPTY}    # 1005 대역 — config/env/<env>.py
${SAD_1005_MIN_LAST}     ${EMPTY}
${SAD_1006_MIN_FIRST}    ${EMPTY}    # 1006 대역 — config/env/<env>.py
${SAD_1006_MIN_LAST}     ${EMPTY}
@{SAD_DNN_LIST}          # [SAD] DNN 을 콤마로 나눈 목록 — Resolve SAD Settings
${SAD_TELECENTER_ID}     ${EMPTY}    # T_GLOBAL_VAL PACKAGE_ID — ${SAD_PKG_ID} 로 정한다


*** Keywords ***

# ══════════════════════════════════════════════════════════════════
# Suite 수명주기
# ══════════════════════════════════════════════════════════════════

Prepare SAD Suite
    [Documentation]
    ...    SAD 슈트 Suite Setup. 시험 환경이 준비되지 않으면 TC 를 **수행하지 않고 실패**로 끝낸다
    ...    (설정값 없음 / PCRF_SUPPORT=Y / PDB 접속 실패 / 8886 수신 실패 등).
    ${status}    ${error}=    Run Keyword And Ignore Error    Start SAD Session
    IF    $status == 'FAIL'
        Log    [Suite] SAD TC 미수행 — ${error}    level=ERROR
        Fail    SAD TC 미수행 — ${error}
    END

Start SAD Session
    Resolve SAD Settings
    Check SAD Prerequisites
    Wait PG Processes Active    ${SAD_PROCESS}
    Connect SAD DB
    IF    ${SAD_CLEANUP}    Cleanup SAD MIN Range
    IF    ${SAD_RBUS_RECEIVER}
        ${sink}=    Sad.Sad Rbus Start    ${SAD_RBUS_LISTEN_HOST}    ${SAD_RBUS_PORT}
        Set Suite Variable    ${SAD_RBUS}    ${sink}
        Log    [Suite] PCF-ROBOT RBUS 수신 시작 — ${SAD_RBUS_LISTEN_HOST}:${SAD_RBUS_PORT}    console=True
    ELSE
        Log    [Suite] RBUS 수신 안 함 — PCF-ROBOT(${SAD_RBUS_PORT})은 RBUS 브로커가 받는다. 판정은 SAD201 로그로만    console=True
    END

Resolve SAD Settings
    [Documentation]    CLI > 환경 파일 > PG_V2.cfg [COMMON] > 기본값 순으로 확정한 값을 슈트 변수로 둔다.
    ${values}=    Runtime.Resolve Settings    sad    SAD_PCRF_SUPPORT    SAD_FILE_PATH    SAD_DNN    SAD_ALTIBASE_USE
    FOR    ${name}    ${value}    IN    &{values}
        Set Suite Variable    \${${name}}    ${value}
    END
    ${dnns}=    Sad.Sad Dnn List    ${SAD_DNN}
    Set Suite Variable    @{SAD_DNN_LIST}    @{dnns}
    ${tele}=    SadSmf.Sras Telecenter Id    ${SAD_PKG_ID}
    Set Suite Variable    ${SAD_TELECENTER_ID}    ${tele}
    Log    [Suite] SAD PCRF_SUPPORT=${SAD_PCRF_SUPPORT} FILE_PATH=${SAD_FILE_PATH} MIN ${SAD_MIN_FIRST}~${SAD_MIN_LAST} · ${SAD_1003_MIN_FIRST}~${SAD_1003_MIN_LAST} · ${SAD_1004_MIN_FIRST}~${SAD_1004_MIN_LAST} · ${SAD_1005_MIN_FIRST}~${SAD_1005_MIN_LAST} · ${SAD_1006_MIN_FIRST}~${SAD_1006_MIN_LAST} LOG=${SAD_LOG}    console=True
    Log    [Suite] SAD DNN=${SAD_DNN_LIST} ALTIBASE_USE=${SAD_ALTIBASE_USE} PKG_ID=${SAD_PKG_ID}(WORK_ID PACKAGE_ID ${SAD_TELECENTER_ID})    console=True

Check SAD Prerequisites
    [Documentation]
    ...    PG cfg 는 고치지 않는다 — 맞지 않는 항목을 모두 모아 실패한다.
    ...    - [COMMON] PCRF_SUPPORT 가 Y 가 아님 (Y 면 알티베이스 조회 — 시딩 DB 와 달라지고 노티가 V1000)
    ...    - 시험 MIN 대역(${SAD_MIN_FIRST}~${SAD_MIN_LAST}) · PG_SSH_USER · SAD_LOG 가 있음
    ${problems}=    Create List
    IF    str($SAD_PCRF_SUPPORT).strip().upper().startswith('Y')
        Append To List    ${problems}    [COMMON] PCRF_SUPPORT=${SAD_PCRF_SUPPORT} — PG 가 알티베이스에서 세션을 찾습니다
    END
    IF    not $SAD_MIN_FIRST or not $SAD_MIN_LAST
        Append To List    ${problems}    SAD_MIN_FIRST/SAD_MIN_LAST 가 비어 있습니다 — config/env/<env>.py
    END
    IF    not $SAD_1003_MIN_FIRST or not $SAD_1003_MIN_LAST
        Append To List    ${problems}    SAD_1003_MIN_FIRST/SAD_1003_MIN_LAST(1003 대역)가 비어 있습니다 — config/env/<env>.py
    END
    IF    not $SAD_1004_MIN_FIRST or not $SAD_1004_MIN_LAST
        Append To List    ${problems}    SAD_1004_MIN_FIRST/SAD_1004_MIN_LAST(1004 대역)가 비어 있습니다 — config/env/<env>.py
    END
    IF    not $SAD_1005_MIN_FIRST or not $SAD_1005_MIN_LAST
        Append To List    ${problems}    SAD_1005_MIN_FIRST/SAD_1005_MIN_LAST(1005 대역)가 비어 있습니다 — config/env/<env>.py
    END
    IF    not $SAD_1006_MIN_FIRST or not $SAD_1006_MIN_LAST
        Append To List    ${problems}    SAD_1006_MIN_FIRST/SAD_1006_MIN_LAST(1006 대역)가 비어 있습니다 — config/env/<env>.py
    END
    IF    not $SAD_DNN_LIST
        Append To List    ${problems}    [SAD] DNN 이 비어 있습니다 — 1005·1006 은 설정 DNN 세션만 조회합니다
    END
    IF    $SAD_DNN_OUT in $SAD_DNN_LIST
        Append To List    ${problems}    SAD_DNN_OUT=${SAD_DNN_OUT} 이 [SAD] DNN(${SAD_DNN}) 에 있습니다 — 설정 밖 DNN 으로 쓸 수 없습니다
    END
    IF    not $PG_SSH_USER
        Append To List    ${problems}    PG_SSH_USER 가 비어 있습니다 — pfmCMD 를 실행할 수 없습니다
    END
    IF    not $SAD_LOG
        Append To List    ${problems}    SAD_LOG 가 비어 있습니다 — 결과를 판정할 수 없습니다
    END
    IF    $problems
        ${detail}=    Evaluate    ' / '.join($problems)
        Fail    SAD 전제 불일치 — ${detail}
    END

Connect SAD DB
    [Documentation]    PDB 접속(슈트당 1회). 접속 문자열은 인자로 넘기지 않는다(비밀번호 — docs/shared/PDB.md).
    ${shown}=    SadDb.Masked Conn Str
    Log    [Suite] PDB 접속 — ${shown}    console=True
    ${conn}=    SadDb.Db Connect    timeout=${PDB_TIMEOUT}    autocommit=${PDB_AUTOCOMMIT}
    Set Suite Variable    ${SAD_DB_CONN}    ${conn}
    ${has_2nd}=    SadDb.Has Second Db
    IF    ${has_2nd}
        ${shown_2}=    SadDb.Masked Conn Str    which=2
        Log    [Suite] 두 번째 PDB 접속 — ${shown_2} (1005·1006 노티 정리용)    console=True
        ${conn_2}=    SadDb.Db Connect    timeout=${PDB_TIMEOUT}    autocommit=${PDB_AUTOCOMMIT}    which=2
        Set Suite Variable    ${SAD_DB_CONN_2}    ${conn_2}
    ELSE IF    str($SAD_ALTIBASE_USE).strip().upper().startswith('Y')
        Log    [Suite] ALTIBASE_USE=Y 인데 두 번째 PDB(PDB_CONNSTR_2) 가 없습니다 — 1005·1006 이 알티베이스에 넣은 노티 행은 지우지 못합니다    level=WARN    console=True
    END

Cleanup SAD MIN Range
    [Documentation]    시험 MIN 대역(1002 · 1003 · 1004)의 T_SESSION_INFO 행과 1005 · 1006 대역의 SMF 세션 · 노티 행을 지운다 — 이전 실행 잔여물 정리.
    FOR    ${first}    ${last}    IN
    ...    ${SAD_MIN_FIRST}         ${SAD_MIN_LAST}
    ...    ${SAD_1003_MIN_FIRST}    ${SAD_1003_MIN_LAST}
    ...    ${SAD_1004_MIN_FIRST}    ${SAD_1004_MIN_LAST}
        ${n}=    Sad.Sad Delete Range    ${SAD_DB_CONN}    ${first}    ${last}
        Log    [Suite] 시험 대역 정리 — MIN ${first}~${last} 세션 ${n}행    console=True
    END
    FOR    ${first}    ${last}    IN
    ...    ${SAD_1005_MIN_FIRST}    ${SAD_1005_MIN_LAST}
    ...    ${SAD_1006_MIN_FIRST}    ${SAD_1006_MIN_LAST}
        ${done}=    Sad.Sad Delete Smf Range    ${SAD_DB_CONN}    ${first}    ${last}
        Log    [Suite] 시험 대역 정리 — MIN ${first}~${last} SMF 세션 ${done}[sessions]행 · 노티 ${done}[noti]행    console=True
        IF    $SAD_DB_CONN_2 is not None
            ${done_2}=    Sad.Sad Delete Smf Range    ${SAD_DB_CONN_2}    ${first}    ${last}    sessions=${FALSE}
            Log    [Suite] 시험 대역 정리(DB2) — MIN ${first}~${last} 노티 ${done_2}[noti]행    console=True
        END
    END

Close SAD Suite
    [Documentation]    RBUS 수신 종료 → 시험 대역 정리 → PDB 종료. 실패해도 나머지 단계는 계속한다.
    Run Keyword And Ignore Error    Sad.Sad Rbus Stop    ${SAD_RBUS}
    IF    ${SAD_CLEANUP} and $SAD_DB_CONN is not None
        Run Keyword And Ignore Error    Cleanup SAD MIN Range
    END
    IF    $SAD_DB_CONN is not None
        Run Keyword And Ignore Error    SadDb.Db Close    ${SAD_DB_CONN}
    END
    IF    $SAD_DB_CONN_2 is not None
        Run Keyword And Ignore Error    SadDb.Db Close    ${SAD_DB_CONN_2}
    END

Start SAD Test
    [Documentation]    이 TC 가 시딩할 MDN 목록과 1003 목록 파일 이름을 비운다.
    @{empty}=    Create List
    Set Test Variable    @{SAD_TC_MDNS}    @{empty}
    @{empty_smf}=    Create List
    Set Test Variable    @{SAD_TC_SMF_MDNS}    @{empty_smf}
    Set Test Variable    ${SAD_TC_FILE}    ${NONE}

Cleanup SAD Test Data
    [Documentation]    이 TC 가 만든 목록 파일, 시딩한 MDN 의 T_SESSION_INFO 행, SMF 세션과 그 MDN 이 든 노티 행을 지운다.
    ${file}=    Get Variable Value    \${SAD_TC_FILE}    ${NONE}
    IF    $file is not None
        Run Keyword And Ignore Error    Sad.Sad Remove List File    ${PG_HOST}    ${PG_SSH_USER}
        ...    ${SAD_FILE_PATH}    ${file}    ${PG_SSH_KEY_FILE}
    END
    IF    $SAD_DB_CONN is None    RETURN
    ${smf}=    Get Variable Value    \${SAD_TC_SMF_MDNS}    ${{[]}}
    IF    $smf    Sad.Sad Delete Smf    ${SAD_DB_CONN}    ${smf}
    IF    $smf and $SAD_DB_CONN_2 is not None    SadSmf.Sras Delete Noti    ${SAD_DB_CONN_2}    ${smf}
    ${mdns}=    Get Variable Value    \${SAD_TC_MDNS}    ${{[]}}
    IF    $mdns    Sad.Sad Delete Sessions    ${SAD_DB_CONN}    ${mdns}

# ══════════════════════════════════════════════════════════════════
# 시험 번호 · 세션 시딩
# ══════════════════════════════════════════════════════════════════

SAD TC MIN
    [Documentation]    TC 번호별 MIN — ${SAD_MIN_FIRST} + TC 번호 × ${SAD_MIN_STEP}.
    [Arguments]    ${tc_no}
    ${min}=    Sad.Sad Test Min    ${SAD_MIN_FIRST}    ${SAD_MIN_LAST}    ${{int($tc_no) * int($SAD_MIN_STEP)}}
    RETURN    ${min}

SAD 1003 MIN
    [Documentation]    1003 TC 의 MIN — ${SAD_1003_MIN_FIRST} + TC 번호 × ${SAD_MIN_STEP} + 순번(0~9).
    [Arguments]    ${tc_no}    ${idx}=0
    ${min}=    SAD Range MIN    ${SAD_1003_MIN_FIRST}    ${SAD_1003_MIN_LAST}    ${tc_no}    ${idx}
    RETURN    ${min}

SAD 1004 MIN
    [Documentation]    1004 TC 의 MIN — ${SAD_1004_MIN_FIRST} + TC 번호 × ${SAD_MIN_STEP} + 순번(0~9).
    [Arguments]    ${tc_no}    ${idx}=0
    ${min}=    SAD Range MIN    ${SAD_1004_MIN_FIRST}    ${SAD_1004_MIN_LAST}    ${tc_no}    ${idx}
    RETURN    ${min}

SAD 1005 MIN
    [Documentation]    1005 TC 의 MIN — ${SAD_1005_MIN_FIRST} + TC 번호 × ${SAD_MIN_STEP} + 순번(0~9).
    [Arguments]    ${tc_no}    ${idx}=0
    ${min}=    SAD Range MIN    ${SAD_1005_MIN_FIRST}    ${SAD_1005_MIN_LAST}    ${tc_no}    ${idx}
    RETURN    ${min}

SAD 1006 MIN
    [Documentation]    1006 TC 의 MIN — ${SAD_1006_MIN_FIRST} + TC 번호 × ${SAD_MIN_STEP} + 순번(0~9).
    [Arguments]    ${tc_no}    ${idx}=0
    ${min}=    SAD Range MIN    ${SAD_1006_MIN_FIRST}    ${SAD_1006_MIN_LAST}    ${tc_no}    ${idx}
    RETURN    ${min}

SAD 1006 Bulk MINs
    [Documentation]    1006 MDN_LIST 한도 TC 의 MIN ${SAD_1006_BULK_COUNT}개 — ${SAD_1006_MIN_FIRST} + ${SAD_1006_BULK_OFFSET} 부터 연속.
    ${mins}=    Sad.Sad Test Mins    ${SAD_1006_MIN_FIRST}    ${SAD_1006_MIN_LAST}    ${SAD_1006_BULK_OFFSET}    ${SAD_1006_BULK_COUNT}
    RETURN    ${mins}

SAD Range MIN
    [Documentation]    (내부) 대역 시작 + TC 번호 × ${SAD_MIN_STEP} + 순번. 대역을 벗어나면 실패.
    [Arguments]    ${first}    ${last}    ${tc_no}    ${idx}
    IF    not 0 <= int($idx) < int($SAD_MIN_STEP)    Fail    MIN 순번은 0~${SAD_MIN_STEP} 미만: ${idx}
    ${min}=    Sad.Sad Test Min    ${first}    ${last}    ${{int($tc_no) * int($SAD_MIN_STEP) + int($idx)}}
    RETURN    ${min}

Seed SAD Session
    [Documentation]
    ...    T_SESSION_INFO 에 LTE 세션 1건을 넣는다. 이 TC 에서 처음 쓰는 MDN 이면 먼저 그 MDN 의 세션을 지운다.
    ...    DESTINATION_HOST 는 ${SAD_HOST_PREFIX}<송신 대상 이름> 이다.
    [Arguments]    ${min}    ${pcrf_name}=${SAD_PCRF_NAME}    ${apn}=${SAD_APN_LTE}
    ...            ${service_id}=${SAD_SERVICE_ID}    ${seq}=1
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    IF    $mdn not in $SAD_TC_MDNS
        Sad.Sad Delete Sessions    ${SAD_DB_CONN}    ${{[$mdn]}}
        Append To List    ${SAD_TC_MDNS}    ${mdn}
    END
    ${host}=    Set Variable    ${SAD_HOST_PREFIX}${pcrf_name}
    ${sid}=    Sad.Sad Seed Session    ${SAD_DB_CONN}    ${min}    ${apn}    ${host}    ${service_id}    seq=${seq}
    Log    세션 시딩 — MIN=${min} MDN=${mdn} APN=${apn} DESTINATION_HOST=${host} SERVICE_ID=${service_id} (SESSION_ID=${sid})
    RETURN    ${sid}

Seed SAD SMF Session
    [Documentation]
    ...    T_SMF_SESSION_INFO 에 5G 세션 1건을 넣는다(SRAS 슈트와 같은 행). 이 TC 에서 처음 쓰는 MDN 이면
    ...    먼저 그 MDN 의 SMF 세션과 노티 행을 지운다. ${sd}=${NONE} 이면 S_NSSAI_SD 는 NULL.
    ...    DNN 기본값은 [SAD] DNN 의 첫 값이다. 같은 MDN 에 여러 건이면 ${seq} 를 달리한다(PDU_SESSION_ID = seq + 1).
    [Arguments]    ${min}    ${dnn}=${NONE}    ${sst}=${SAD_SMF_SST}    ${sd}=${SAD_SMF_SD}
    ...            ${node_id}=${SAD_SMF_NODE_ID}    ${seq}=1
    ${dnn}=    Set Variable If    $dnn is None    ${SAD_DNN_LIST}[0]    ${dnn}
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    IF    $mdn not in $SAD_TC_SMF_MDNS
        Sad.Sad Delete Smf    ${SAD_DB_CONN}    ${{[$mdn]}}
        Append To List    ${SAD_TC_SMF_MDNS}    ${mdn}
    END
    ${policy}=    Sad.Sad Seed Smf Session    ${SAD_DB_CONN}    ${min}    ${dnn}    ${sst}    ${sd}    ${node_id}    seq=${seq}
    Log    SMF 세션 시딩 — MIN=${min} MDN=${mdn} DNN=${dnn} SST=${sst} SD=${sd} NODE_ID=${node_id} (SM_POLICY_ID=${policy})
    RETURN    ${policy}

# ══════════════════════════════════════════════════════════════════
# 트리거 · 판정
# ══════════════════════════════════════════════════════════════════

Run SAD Command
    [Documentation]
    ...    로그 끝과 RBUS 수신 위치를 기억하고 pfmCMD 를 실행한다. pfmCMD 의 출력은 판정하지 않는다
    ...    (DoCmd 가 항상 0 을 돌려 "command success!" 만 나온다).
    [Arguments]    ${code}    ${arg}    ${act_type}=D
    ${mark}=    Sad.Sad Log Mark    ${PG_HOST}    ${PG_SSH_USER}    ${SAD_LOG}    ${PG_SSH_KEY_FILE}
    Set Test Variable    ${SAD_LOG_MARK}    ${mark}
    IF    $SAD_RBUS is not None
        ${rmark}=    Sad.Sad Rbus Mark    ${SAD_RBUS}
        Set Test Variable    ${SAD_RBUS_MARK}    ${rmark}
    END
    ${out}=    Sad.Sad Run Command    ${PG_HOST}    ${PG_SSH_USER}    ${SAD_CMD_PREFIX}    ${code}    ${arg}
    ...    act_type=${act_type}    key_file=${PG_SSH_KEY_FILE}
    Log    pfmCMD ${code} ${act_type},${arg} → ${out}

Run SAD 1002
    [Arguments]    ${min}
    Run SAD Command    ${SAD_CODE_MIN}    ${min}

Wait SAD Log Line
    [Documentation]    기억한 위치 뒤에 ${needle} 이 든 줄이 찍힐 때까지 기다려 그 뒤 로그 전체를 돌려준다.
    [Arguments]    ${needle}
    ${text}=    Wait Until Keyword Succeeds    ${SAD_LOG_WAIT}    ${SAD_LOG_WAIT_INTERVAL}
    ...    SAD Log Has Line    ${needle}
    RETURN    ${text}

SAD Log Has Line
    [Documentation]    (내부) 기억한 위치 뒤 로그에 ${needle} 이 있는지 한 번 확인한다.
    [Arguments]    ${needle}
    ${text}=    Sad.Sad Log Since    ${PG_HOST}    ${PG_SSH_USER}    ${SAD_LOG_MARK}    ${PG_SSH_KEY_FILE}
    Sad.Sad Log Should Contain    ${text}    ${needle}
    RETURN    ${text}

Wait SAD 1002 Finished
    [Documentation]    1002 완료 줄 `Single JOB Normal finished - PDB <MIN> [total / succ]` 을 기다려 로그를 돌려준다.
    [Arguments]    ${min}    ${total}    ${succ}
    ${text}=    Wait SAD Log Line    Single JOB Normal finished - PDB ${min} [
    Sad.Sad Log Should Contain    ${text}    PDB MIN[${min}] target ${total} sessions
    ...    Single JOB Normal finished - PDB ${min} [${total} / ${succ}]
    RETURN    ${text}

# ── 1003 · 1004 — 파일 목록 (CSADWork::DoWorkLocalMinList · DoWorkMinList) ──

SAD List File Name
    [Documentation]    1003 · 1004 목록 파일 이름 — ${SAD_LIST_FILE_PREFIX}<TC 번호 3자리>${SAD_LIST_FILE_SUFFIX}.
    [Arguments]    ${tc_no}
    RETURN    ${SAD_LIST_FILE_PREFIX}${{'%03d' % int($tc_no)}}${SAD_LIST_FILE_SUFFIX}

Write SAD List File
    [Documentation]
    ...    PG 호스트의 [SAD] FILE_PATH 에 1003 · 1004 목록 파일을 만든다 — 한 줄에 하나, ${EMPTY} 는 빈 줄,
    ...    줄이 없으면 빈 파일. Test Teardown 이 지운다. 파일 이름을 돌려준다.
    [Arguments]    ${tc_no}    @{lines}
    IF    not $SAD_FILE_PATH    Fail    [SAD] FILE_PATH 를 알 수 없습니다 — PG_V2.cfg [SAD] FILE_PATH 또는 SAD_FILE_PATH
    ${name}=    SAD List File Name    ${tc_no}
    Set Test Variable    ${SAD_TC_FILE}    ${name}
    ${path}=    Sad.Sad Write List File    ${PG_HOST}    ${PG_SSH_USER}    ${SAD_FILE_PATH}    ${name}    ${lines}
    ...    ${PG_SSH_KEY_FILE}
    Log    목록 파일 ${path} — ${lines}
    RETURN    ${name}

Remove SAD List File
    [Documentation]    목록 파일을 지운다(없어도 된다) — 없는 파일 TC 의 전제.
    [Arguments]    ${tc_no}
    IF    not $SAD_FILE_PATH    Fail    [SAD] FILE_PATH 를 알 수 없습니다 — PG_V2.cfg [SAD] FILE_PATH 또는 SAD_FILE_PATH
    ${name}=    SAD List File Name    ${tc_no}
    Sad.Sad Remove List File    ${PG_HOST}    ${PG_SSH_USER}    ${SAD_FILE_PATH}    ${name}    ${PG_SSH_KEY_FILE}
    RETURN    ${name}

Run SAD 1003
    [Arguments]    ${file}
    Run SAD Command    ${SAD_CODE_LOCAL_LIST}    ${file}

Run SAD 1004
    [Arguments]    ${file}
    Run SAD Command    ${SAD_CODE_MIN_LIST}    ${file}

Wait SAD List Finished
    [Documentation]
    ...    1003 · 1004 완료 줄 `DoWorkMinList Normal Finished! | Fail! PDB [Total : T / Success : S]` 과
    ...    HIST 줄 `HIST UPDATE SQL[<PKG>,<PROC>,<날짜>,<시각>,D,<파일>,T,S]`(DEBUG)을 기다려 로그를 돌려준다.
    ...    Total 0 또는 Success 0 이면 Fail!, 아니면 Normal Finished! 다.
    ...    1004 는 시작할 때 `DoWorkMinList` 한 줄을 먼저 찍으므로 `PDB [Total : ` 으로 기다린다.
    [Arguments]    ${file}    ${total}    ${succ}
    ${result}=    Set Variable If    int($total) > 0 and int($succ) > 0    Normal Finished!    Fail!
    ${text}=    Wait SAD Log Line    PDB [Total :${SPACE}
    Sad.Sad Log Should Contain    ${text}    DoWorkMinList ${result} PDB [Total : ${total} / Success : ${succ}]
    ${text}=    Wait SAD Log Line    HIST UPDATE SQL[
    ${hist}=    Sad.Sad Lines With    ${text}    HIST UPDATE SQL[
    Sad.Sad Log Should Contain    ${hist}[-1]    ,D,${file},${total},${succ}]
    RETURN    ${text}

SAD 1003 MIN Should Be Sent
    [Documentation]    MIN 의 ims 세션 ${total}건 중 ${succ}건 송신 — `LTE IMS Detach MIN[..] target N sessions`, `[N / succ]`.
    [Arguments]    ${text}    ${min}    ${total}    ${succ}
    Sad.Sad Log Should Contain    ${text}    LTE IMS Detach MIN[${min}] target ${total} sessions
    ...    Single JOB Normal finished - PDB ${min} [${total} / ${succ}]

SAD 1003 MIN Should Be Empty
    [Documentation]    ims 세션이 없는 MIN — `PDB(<MIN>) DB MIN target empty`(소스의 인자 순서대로), 완료 줄 없음.
    [Arguments]    ${text}    ${min}
    Sad.Sad Log Should Contain    ${text}    PDB(${min}) DB MIN target empty
    Sad.Sad Log Should Not Contain    ${text}    LTE IMS Detach MIN[${min}]    Single JOB Normal finished - PDB ${min} [

SAD 1004 MIN Should Be Sent
    [Documentation]    MIN 의 비 ims·sos 세션 ${total}건 중 ${succ}건 송신 — 1002 와 같은 `Do-Work-D PDB MIN[..] target N sessions`, `[N / succ]`.
    [Arguments]    ${text}    ${min}    ${total}    ${succ}
    Sad.Sad Log Should Contain    ${text}    Do-Work-D PDB MIN[${min}] target ${total} sessions
    ...    Single JOB Normal finished - PDB ${min} [${total} / ${succ}]

SAD 1004 MIN Should Be Empty
    [Documentation]    비 ims·sos 세션이 없는 MIN — 1002 와 같은 `PDB MIN[<MIN>] target empty`, 완료 줄 없음.
    [Arguments]    ${text}    ${min}
    Sad.Sad Log Should Contain    ${text}    PDB MIN[${min}] target empty
    Sad.Sad Log Should Not Contain    ${text}    Do-Work-D PDB MIN[${min}] target    Single JOB Normal finished - PDB ${min} [

# ── 1005 — MIN 1건, SMF 세션 → T_PCF_SESSION_NOTI (CSADWork::DoWorkMinSessionSa) ──

Run SAD 1005
    [Arguments]    ${arg}    ${act_type}=D
    Run SAD Command    ${SAD_CODE_SMF}    ${arg}    act_type=${act_type}

SAD Work Id
    [Documentation]    T_GLOBAL_VAL SESS_DETACH_WORK_ID 현재 값(PACKAGE_ID ${SAD_TELECENTER_ID}).
    ${value}=    SadSmf.Sras Work Id    ${SAD_DB_CONN}    ${SAD_TELECENTER_ID}
    RETURN    ${value}

Wait SAD 1005 Finished
    [Documentation]
    ...    1005 완료 줄 `Min Session Normal Finished! PDB [Total : 1 / Success : S / Fail : F /
    ...    MDN INSERT(Altibase) : A / MDN INSERT(Goldilocks): G]` 를 기다려 로그를 돌려준다.
    ...    A 는 [COMMON] ALTIBASE_USE=Y 면 G, 아니면 0 이다. 완료 줄에 MIN 이 없으므로 명령 직전 위치 뒤만 본다.
    [Arguments]    ${succ}    ${fail}    ${goldilocks}
    ${alti}=    Set Variable If    str($SAD_ALTIBASE_USE).strip().upper().startswith('Y')    ${goldilocks}    0
    ${body}=    Sad.Sad 1005 Finished Line    ${succ}    ${fail}    ${goldilocks}    ${alti}
    ${text}=    Wait SAD Log Line    Min Session Normal Finished! PDB [
    Sad.Sad Log Should Contain    ${text}    Min Session Normal Finished! PDB ${body}
    RETURN    ${text}

SAD 1005 Noti Rows
    [Documentation]    MDN_LIST 에 이 MIN 의 MDN 이 든 T_PCF_SESSION_NOTI 행.
    [Arguments]    ${min}
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    ${rows}=    SadSmf.Sras Noti Rows    ${SAD_DB_CONN}    ${{[$mdn]}}
    RETURN    ${rows}

SAD 1005 Noti Should Be
    [Documentation]
    ...    이 MIN 의 노티가 ${count}행이고 모두 이번 WORK_ID(${before} + 1)·PACKAGE_ID ${SAD_PKG_ID} 인지 확인해 행을 돌려준다.
    [Arguments]    ${min}    ${count}    ${before}
    ${rows}=    SAD 1005 Noti Rows    ${min}
    SadSmf.Sras Noti Row Count Should Be    ${rows}    ${count}
    ${work_id}=    SadSmf.Sras Noti Should Share Work Id    ${rows}    ${before}
    Should Be Equal As Integers    ${work_id}    ${{int($before) + 1}}    노티 WORK_ID 가 실행 전 SESS_DETACH_WORK_ID + 1 이 아닙니다
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${work_id}    T_GLOBAL_VAL SESS_DETACH_WORK_ID 가 노티 WORK_ID 와 다릅니다
    RETURN    ${rows}

SAD 1005 Noti Row Should Be
    [Documentation]    노티 행 하나 — MDN_LIST(=이 MIN 의 MDN ${mdn_count}개), PCF_NAME, DNN, SST, SD, PACKAGE_ID.
    [Arguments]    ${rows}    ${min}    ${pcf_name}    ${dnn}    ${sst}=${SAD_SMF_SST}    ${sd}=${SAD_SMF_SD}    ${mdn_count}=1
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    ${row}=    Sad.Sad Noti Row For    ${rows}    ${pcf_name}    ${dnn}
    SadSmf.Sras Noti Row Should Match    ${row}    ${{[$mdn] * int($mdn_count)}}    pcf_name=${pcf_name}    dnn=${dnn}
    ...    sst=${sst}    sd=${sd}    package_id=${SAD_PKG_ID}

# ── 1006 — MIN 목록 파일, SMF 세션 → T_PCF_SESSION_NOTI + HIST (CSADWork::DoWorkMinSessionListSa) ──

Run SAD 1006
    [Arguments]    ${file}    ${act_type}=D
    Run SAD Command    ${SAD_CODE_SMF_LIST}    ${file}    act_type=${act_type}

Wait SAD 1006 Finished
    [Documentation]
    ...    1006 완료 줄 `Min List Session Normal Finished! PDB [Total : T / Success : S / Fail : F /
    ...    MDN INSERT(Altibase) : A / MDN INSERT(Goldilocks) : G]` 과 HIST 줄 `…,D,<파일>,T,S]`(DEBUG)을 기다려 로그를 돌려준다.
    ...    A 는 [COMMON] ALTIBASE_USE=Y 면 G, 아니면 0 이다. Fail 은 중복 건수 + 세션 없는 MIN 수, Success 는 T − F 다.
    [Arguments]    ${file}    ${total}    ${succ}    ${fail}    ${goldilocks}
    ${alti}=    Set Variable If    str($SAD_ALTIBASE_USE).strip().upper().startswith('Y')    ${goldilocks}    0
    ${body}=    Sad.Sad 1006 Finished Line    ${total}    ${succ}    ${fail}    ${goldilocks}    ${alti}
    ${text}=    Wait SAD Log Line    Min List Session Normal Finished! PDB [
    Sad.Sad Log Should Contain    ${text}    Min List Session Normal Finished! PDB ${body}
    ${text}=    Wait SAD Log Line    HIST UPDATE SQL[
    ${hist}=    Sad.Sad Lines With    ${text}    HIST UPDATE SQL[
    Sad.Sad Log Should Contain    ${hist}[-1]    ,D,${file},${total},${succ}]
    RETURN    ${text}

SAD 1006 Noti Rows
    [Documentation]    MDN_LIST 에 이 MIN 들의 MDN 중 하나라도 든 T_PCF_SESSION_NOTI 행.
    [Arguments]    @{mins}
    ${mdns}=    Sad.Sad Mins To Mdns    ${mins}
    ${rows}=    SadSmf.Sras Noti Rows    ${SAD_DB_CONN}    ${mdns}
    RETURN    ${rows}

SAD 1006 Noti Should Be
    [Documentation]
    ...    이 MIN 들의 노티가 ${count}행이고 모두 이번 WORK_ID(${before} + 1)·PACKAGE_ID ${SAD_PKG_ID} 인지 확인해 행을 돌려준다.
    ...    1006 은 파일 하나에 WORK_ID 하나다.
    [Arguments]    ${mins}    ${count}    ${before}
    ${rows}=    SAD 1006 Noti Rows    @{mins}
    SadSmf.Sras Noti Row Count Should Be    ${rows}    ${count}
    ${work_id}=    SadSmf.Sras Noti Should Share Work Id    ${rows}    ${before}
    Should Be Equal As Integers    ${work_id}    ${{int($before) + 1}}    노티 WORK_ID 가 실행 전 SESS_DETACH_WORK_ID + 1 이 아닙니다
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${work_id}    T_GLOBAL_VAL SESS_DETACH_WORK_ID 가 노티 WORK_ID 와 다릅니다
    RETURN    ${rows}

SAD 1006 Noti Row Should Be
    [Documentation]    노티 행 하나 — PCF_NAME·DNN 으로 고른 행의 MDN_LIST 가 이 MIN 들의 MDN 이고 SST, SD, PACKAGE_ID 가 맞는지.
    [Arguments]    ${rows}    ${mins}    ${pcf_name}    ${dnn}    ${sst}=${SAD_SMF_SST}    ${sd}=${SAD_SMF_SD}
    ${mdns}=    Sad.Sad Mins To Mdns    ${mins}
    ${row}=    Sad.Sad Noti Row For    ${rows}    ${pcf_name}    ${dnn}
    SadSmf.Sras Noti Row Should Match    ${row}    ${mdns}    pcf_name=${pcf_name}    dnn=${dnn}
    ...    sst=${sst}    sd=${sd}    package_id=${SAD_PKG_ID}

Log SAD Lines
    [Documentation]    판정에 쓰지 않는 DEBUG 줄(rbus noti / RBus Noti Success)을 참고로 남긴다 — LOG_LEVEL 에 따라 없을 수 있다.
    [Arguments]    ${text}    @{needles}
    FOR    ${needle}    IN    @{needles}
        ${lines}=    Sad.Sad Lines With    ${text}    ${needle}
        Log    [참고] '${needle}' 줄 ${lines}
    END

SAD RBUS Should Receive
    [Documentation]    기억한 위치 뒤 PCF-ROBOT 수신 바이트에 ${needles} 가 모두 들어올 때까지 기다린다.
    ...    수신기를 끈 경우(${SAD_RBUS_RECEIVER}=False)는 확인하지 않는다.
    [Arguments]    @{needles}
    IF    $SAD_RBUS is None
        Log    RBUS 수신 확인 생략 — 수신기 꺼짐(SAD_RBUS_RECEIVER)
        RETURN    ${EMPTY}
    END
    ${got}=    Wait Until Keyword Succeeds    ${SAD_RBUS_WAIT}    0.5s
    ...    Sad.Sad Rbus Should Contain    ${SAD_RBUS}    ${SAD_RBUS_MARK}    @{needles}
    RETURN    ${got}
