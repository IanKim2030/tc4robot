*** Settings ***
Documentation
...    SAD(Session Detach — OAM 명령) 검증 — 도구가 PG 호스트에서 pfmCMD 로 PG.SAD(SAD201)를 실행
...
...    [대상] PG.SAD (SADMain, CSADWork) — `pfmCMD $PKGID 000002 020804 0 <코드> D,<인자>`
...    [근거] PG 소스 CSADMain.cpp(DoCmd) · CSADWork.cpp(DetachMin) · CNotiODBCSender::Send
...
...    [Suite 정책]
...      Suite Setup    : 설정 확정(PG_V2.cfg [COMMON]) → 전제 확인 → PDB 접속 → 시험 MIN 대역 정리
...                       → PCF-ROBOT RBUS 수신 시작(${SAD_RBUS_PORT})
...      Test Setup     : 이 TC 의 MIN 목록 초기화
...      Test Teardown  : 이 TC 가 시딩한 세션 삭제
...
...    [1002 흐름]
...      MIN → min2mdn → T_SESSION_INFO(APN≠ims/sos, MDN) → 세션마다 DESTINATION_HOST 토큰(2개면 두 번째)
...      을 T_PCRF_CONN_LIST 이름으로 RBUS 'A' 노티 → `Single JOB Normal finished - PDB <MIN> [total / succ]`
...      pfmCMD 출력은 항상 "command success!" — 판정은 SAD201 로그와 RBUS 수신으로 한다.
...
...    [TC 번호]
...      001~004    1002 (MIN 1건) — 정상 · 세션 없음 · 없는 HOST · 버전 불일치
...      005~014    1003 (MIN 목록 파일, ims) — 정상 1·3건 · ims 만 · 비 ims · 세션 없음 섞임 · 없는 HOST 섞임
...                 · 없는 파일 · 빈 파일 · 빈 줄(known-issue) · 버전 불일치
...      015~024    1004 (MIN 목록 파일, 비 ims·sos) — 005~014 와 같은 구성, MIN 마다 1002 처리
...      025~034    1005 (MIN 1건, 5G SMF 세션 → T_PCF_SESSION_NOTI) — 설정 DNN · DNN 여러 개 · NODE 여러 개 · 설정 밖 DNN
...                 · 섞임 · 세션 없음 · SD 없음 · S-NSSAI 묶음(known-issue) · 인자 오류 · actType 오류
...      035~046    1006 (MIN 목록 파일, 5G SMF 세션 → NODE·DNN 별 T_PCF_SESSION_NOTI + HIST) — 정상 1·3건 · NODE 여러 개
...                 · 중복 · 세션 없음 섞임 · 설정 밖 DNN · 없는 파일 · 빈 파일 · 빈 줄(known-issue)
...                 · 짧은 줄 · actType 오류 · MDN_LIST 한도(101건)
...
...    상세: tests/sad/SPEC.md

Resource    ../../resources/variables.robot
Resource    ../../resources/sad_variables.robot
Resource    ../../resources/common_keywords.robot
Resource    ../../resources/sad_keywords.robot

Suite Setup      Prepare SAD Suite
Suite Teardown   Close SAD Suite
Test Setup       Start SAD Test
Test Teardown    Cleanup SAD Test Data


*** Test Cases ***

# ════════════════════════════════════════════════════════════════
# 1002 — MIN 1건, LTE 비 ims 세션 → RBUS 노티 (CSADWork::DetachMin)
# ════════════════════════════════════════════════════════════════

TC-SAD-001 1002 - 정상 세션 노티 송신 확인 (target 1, [1 / 1])
    [Documentation]    비 ims 세션 1건(DESTINATION_HOST mp01.PCF-ROBOT) → target 1, [1 / 1],
    ...    PCF-ROBOT 수신 바이트에 MDN·SESSION_ID 가 있다.
    [Tags]    sad    1002    smoke
    ${min}=    SAD TC MIN    1
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    ${sid}=    Seed SAD Session    ${min}
    Run SAD 1002    ${min}
    ${text}=    Wait SAD 1002 Finished    ${min}    1    1
    Log SAD Lines    ${text}    rbus noti to:    RBus Noti Success(A)
    SAD RBUS Should Receive    ${mdn}    ${sid}

TC-SAD-002 1002 - 세션 없음 target empty 확인 (완료 줄 없음)
    [Documentation]    세션 없는 MIN → `PDB MIN[<MIN>] target empty`, 완료 줄 없음, RBUS 수신 없음.
    [Tags]    sad    1002    negative
    ${min}=    SAD TC MIN    2
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    Run SAD 1002    ${min}
    ${text}=    Wait SAD Log Line    PDB MIN[${min}] target empty
    Sad.Sad Log Should Not Contain    ${text}    Single JOB Normal finished - PDB ${min} [
    IF    $SAD_RBUS is not None
        ${got}=    Sad.Sad Rbus Received Since    ${SAD_RBUS}    ${SAD_RBUS_MARK}
        Should Not Contain    ${got}    ${{$mdn.encode()}}    세션이 없는데 PCF-ROBOT 으로 ${mdn} 노티가 왔습니다
    END

TC-SAD-003 1002 - 없는 송신 대상 HOST 노티 미송신 확인 (PCRF Name does Not Exist, [1 / 0])
    [Documentation]    DESTINATION_HOST mp01.${SAD_PCRF_NAME_NONE} → `PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}`,
    ...    target 1, [1 / 0].
    [Tags]    sad    1002    negative
    ${min}=    SAD TC MIN    3
    Seed SAD Session    ${min}    pcrf_name=${SAD_PCRF_NAME_NONE}
    Run SAD 1002    ${min}
    ${text}=    Wait SAD 1002 Finished    ${min}    1    0
    Sad.Sad Log Should Contain    ${text}    PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}

TC-SAD-004 1002 - 송신 대상 버전 불일치 노티 미송신 확인 (Version mismatch, [1 / 0])
    [Documentation]    DESTINATION_HOST mp01.${SAD_PCRF_NAME_BAD_VER}(T_PCRF_CONN_LIST PRI_VER ${SAD_BAD_VER})
    ...    → `Noti Data Version mismatch [A : ${SAD_BAD_VER}]`, target 1, [1 / 0].
    ...    전제: dev.sql 의 ${SAD_PCRF_NAME_BAD_VER} 행이 SAD201 기동 전에 있어야 한다(연결 목록은 기동 때만 읽는다).
    [Tags]    sad    1002    negative
    ${min}=    SAD TC MIN    4
    Seed SAD Session    ${min}    pcrf_name=${SAD_PCRF_NAME_BAD_VER}
    Run SAD 1002    ${min}
    ${text}=    Wait SAD 1002 Finished    ${min}    1    0
    IF    'PCRF Name does Not Exist - ' + $SAD_PCRF_NAME_BAD_VER in $text
        Fail    SAD201 이 ${SAD_PCRF_NAME_BAD_VER} 를 모릅니다 — dev.sql 시드 뒤 SAD201 을 재기동하십시오
    END
    Sad.Sad Log Should Contain    ${text}    Noti Data Version mismatch [A : ${SAD_BAD_VER}]

# ════════════════════════════════════════════════════════════════
# 1003 — [SAD] FILE_PATH 의 MIN 목록, LTE ims 세션 → RBUS 노티 + HIST (CSADWork::DoWorkLocalMinList)
# ════════════════════════════════════════════════════════════════

TC-SAD-005 1003 - 정상 MIN 1건 노티 송신·HIST 확인 (Normal Finished, Total 1 / Success 1)
    [Documentation]    목록 MIN 1건, ims 세션 1건(mp01.PCF-ROBOT) → `LTE IMS Detach MIN[..] target 1 sessions`, [1 / 1],
    ...    `DoWorkMinList Normal Finished! PDB [Total : 1 / Success : 1]`, HIST `…,D,<파일>,1,1`.
    [Tags]    sad    1003    smoke    hist
    ${min}=    SAD 1003 MIN    5
    Seed SAD Session    ${min}    apn=${SAD_APN_IMS}
    ${file}=    Write SAD List File    5    ${min}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    1
    SAD 1003 MIN Should Be Sent    ${text}    ${min}    1    1
    Log SAD Lines    ${text}    rbus noti to:    RBus Noti Success(A)

TC-SAD-006 1003 - 정상 MIN 3건 노티 송신 확인 (Total 3 / Success 3)
    [Documentation]    목록 MIN 3건, 각 ims 세션 1건 → MIN 마다 [1 / 1], [Total : 3 / Success : 3], HIST 3,3.
    [Tags]    sad    1003    hist
    @{mins}=    Create List
    FOR    ${idx}    IN RANGE    3
        ${min}=    SAD 1003 MIN    6    ${idx}
        Seed SAD Session    ${min}    apn=${SAD_APN_IMS}
        Append To List    ${mins}    ${min}
    END
    ${file}=    Write SAD List File    6    @{mins}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    3    3
    FOR    ${min}    IN    @{mins}
        SAD 1003 MIN Should Be Sent    ${text}    ${min}    1    1
    END

TC-SAD-007 1003 - ims 세션만 대상 확인 (ims·lte·sos 중 target 1)
    [Documentation]    한 MIN 에 ims · lte · sos 세션 → `target 1 sessions`(ims 만), [1 / 1], [Total : 1 / Success : 1].
    [Tags]    sad    1003
    ${min}=    SAD 1003 MIN    7
    Seed SAD Session    ${min}    apn=${SAD_APN_IMS}    seq=1
    Seed SAD Session    ${min}    apn=${SAD_APN_LTE}    seq=2
    Seed SAD Session    ${min}    apn=${SAD_APN_SOS}    seq=3
    ${file}=    Write SAD List File    7    ${min}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    1
    SAD 1003 MIN Should Be Sent    ${text}    ${min}    1    1

TC-SAD-008 1003 - ims 세션 없음 target empty·Fail·HIST 확인 (Total 1 / Success 0)
    [Documentation]    lte · sos 세션만 있는 MIN → `PDB(<MIN>) DB MIN target empty`,
    ...    `DoWorkMinList Fail! PDB [Total : 1 / Success : 0]`, HIST 1,0.
    [Tags]    sad    1003    negative    hist
    ${min}=    SAD 1003 MIN    8
    Seed SAD Session    ${min}    apn=${SAD_APN_LTE}    seq=1
    Seed SAD Session    ${min}    apn=${SAD_APN_SOS}    seq=2
    ${file}=    Write SAD List File    8    ${min}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    0
    SAD 1003 MIN Should Be Empty    ${text}    ${min}

TC-SAD-009 1003 - 세션 없는 MIN 섞임 처리 확인 (Total 3 / Success 2)
    [Documentation]    목록 MIN 3건, 가운데 MIN 은 세션 없음 → 그 MIN 은 target empty,
    ...    `DoWorkMinList Normal Finished! PDB [Total : 3 / Success : 2]`.
    [Tags]    sad    1003    negative
    ${min0}=    SAD 1003 MIN    9    0
    ${min1}=    SAD 1003 MIN    9    1
    ${min2}=    SAD 1003 MIN    9    2
    Seed SAD Session    ${min0}    apn=${SAD_APN_IMS}
    Seed SAD Session    ${min2}    apn=${SAD_APN_IMS}
    ${file}=    Write SAD List File    9    ${min0}    ${min1}    ${min2}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    3    2
    SAD 1003 MIN Should Be Sent    ${text}    ${min0}    1    1
    SAD 1003 MIN Should Be Empty    ${text}    ${min1}
    SAD 1003 MIN Should Be Sent    ${text}    ${min2}    1    1

TC-SAD-010 1003 - 없는 송신 대상 HOST 섞임 처리 확인 (Total 2 / Success 1)
    [Documentation]    MIN 2건 — mp01.PCF-ROBOT 1건, mp01.${SAD_PCRF_NAME_NONE} 1건 →
    ...    `PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}`, 두 번째 MIN [1 / 0], [Total : 2 / Success : 1].
    [Tags]    sad    1003    negative
    ${min0}=    SAD 1003 MIN    10    0
    ${min1}=    SAD 1003 MIN    10    1
    Seed SAD Session    ${min0}    apn=${SAD_APN_IMS}
    Seed SAD Session    ${min1}    apn=${SAD_APN_IMS}    pcrf_name=${SAD_PCRF_NAME_NONE}
    ${file}=    Write SAD List File    10    ${min0}    ${min1}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    2    1
    SAD 1003 MIN Should Be Sent    ${text}    ${min0}    1    1
    SAD 1003 MIN Should Be Sent    ${text}    ${min1}    1    0
    Sad.Sad Log Should Contain    ${text}    PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}

TC-SAD-011 1003 - 목록 파일 없음 Can't open File 확인 (완료 줄·HIST 없음)
    [Documentation]    없는 파일 → `Can't open File [<FILE_PATH>/<파일>]`, 완료 줄 · HIST 없음.
    [Tags]    sad    1003    negative    hist
    ${file}=    Remove SAD List File    11
    Run SAD 1003    ${file}
    ${text}=    Wait SAD Log Line    Can't open File [${SAD_FILE_PATH.rstrip('/')}/${file}]
    Sad.Sad Log Should Not Contain    ${text}    DoWorkMinList    ,D,${file},

TC-SAD-012 1003 - 빈 목록 파일 Fail·HIST 확인 (Total 0 / Success 0)
    [Documentation]    0줄 파일 → `DoWorkMinList Fail! PDB [Total : 0 / Success : 0]`, HIST 0,0.
    [Tags]    sad    1003    negative    hist
    ${file}=    Write SAD List File    12
    Run SAD 1003    ${file}
    Wait SAD List Finished    ${file}    0    0

TC-SAD-013 1003 - 빈 줄 Total 포함 확인 (known-issue, Total 2 / Success 1)
    [Documentation]    [known-issue] MIN 1건 + 빈 줄 1줄 → 빈 줄은 MIN '' 으로 조회되어 `PDB() DB MIN target empty`,
    ...    `[Total : 2 / Success : 1]`. 소스는 줄 길이 · 빈 줄을 검사하지 않는다(CSADWork::DoWorkLocalMinList).
    [Tags]    sad    1003    negative    known-issue
    ${min}=    SAD 1003 MIN    13
    Seed SAD Session    ${min}    apn=${SAD_APN_IMS}
    ${file}=    Write SAD List File    13    ${min}    ${EMPTY}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    2    1
    SAD 1003 MIN Should Be Sent    ${text}    ${min}    1    1
    Sad.Sad Log Should Contain    ${text}    PDB() DB MIN target empty

TC-SAD-014 1003 - 송신 대상 버전 불일치 Fail 확인 (Version mismatch, Total 1 / Success 0)
    [Documentation]    ims 세션 mp01.${SAD_PCRF_NAME_BAD_VER}(PRI_VER ${SAD_BAD_VER}) →
    ...    `Noti Data Version mismatch [A : ${SAD_BAD_VER}]`, [1 / 0], `Fail! PDB [Total : 1 / Success : 0]`, HIST 1,0.
    ...    전제: TC-SAD-004 와 같다(dev.sql 의 ${SAD_PCRF_NAME_BAD_VER} 행 + SAD201 재기동).
    [Tags]    sad    1003    negative    hist
    ${min}=    SAD 1003 MIN    14
    Seed SAD Session    ${min}    apn=${SAD_APN_IMS}    pcrf_name=${SAD_PCRF_NAME_BAD_VER}
    ${file}=    Write SAD List File    14    ${min}
    Run SAD 1003    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    0
    IF    'PCRF Name does Not Exist - ' + $SAD_PCRF_NAME_BAD_VER in $text
        Fail    SAD201 이 ${SAD_PCRF_NAME_BAD_VER} 를 모릅니다 — dev.sql 시드 뒤 SAD201 을 재기동하십시오
    END
    SAD 1003 MIN Should Be Sent    ${text}    ${min}    1    0
    Sad.Sad Log Should Contain    ${text}    Noti Data Version mismatch [A : ${SAD_BAD_VER}]

# ════════════════════════════════════════════════════════════════
# 1004 — [SAD] FILE_PATH 의 MIN 목록, LTE 비 ims·sos 세션 → RBUS 노티 + HIST (CSADWork::DoWorkMinList)
#        MIN 마다 1002 와 같은 DetachMin — 로그 문구도 1002 와 같다
# ════════════════════════════════════════════════════════════════

TC-SAD-015 1004 - 정상 MIN 1건 노티 송신·HIST 확인 (Normal Finished, Total 1 / Success 1)
    [Documentation]    목록 MIN 1건, lte 세션 1건(mp01.PCF-ROBOT) → `Do-Work-D PDB MIN[..] target 1 sessions`, [1 / 1],
    ...    `DoWorkMinList Normal Finished! PDB [Total : 1 / Success : 1]`, HIST `…,D,<파일>,1,1`.
    [Tags]    sad    1004    smoke    hist
    ${min}=    SAD 1004 MIN    15
    Seed SAD Session    ${min}
    ${file}=    Write SAD List File    15    ${min}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    1
    SAD 1004 MIN Should Be Sent    ${text}    ${min}    1    1
    Log SAD Lines    ${text}    rbus noti to:    RBus Noti Success(A)

TC-SAD-016 1004 - 정상 MIN 3건 노티 송신 확인 (Total 3 / Success 3)
    [Documentation]    목록 MIN 3건, 각 lte 세션 1건 → MIN 마다 [1 / 1], [Total : 3 / Success : 3], HIST 3,3.
    [Tags]    sad    1004    hist
    @{mins}=    Create List
    FOR    ${idx}    IN RANGE    3
        ${min}=    SAD 1004 MIN    16    ${idx}
        Seed SAD Session    ${min}
        Append To List    ${mins}    ${min}
    END
    ${file}=    Write SAD List File    16    @{mins}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    3    3
    FOR    ${min}    IN    @{mins}
        SAD 1004 MIN Should Be Sent    ${text}    ${min}    1    1
    END

TC-SAD-017 1004 - 비 ims·sos 세션만 대상 확인 (ims·lte·sos 중 target 1)
    [Documentation]    한 MIN 에 ims · lte · sos 세션 → `target 1 sessions`(lte 만), [1 / 1], [Total : 1 / Success : 1].
    [Tags]    sad    1004
    ${min}=    SAD 1004 MIN    17
    Seed SAD Session    ${min}    apn=${SAD_APN_IMS}    seq=1
    Seed SAD Session    ${min}    apn=${SAD_APN_LTE}    seq=2
    Seed SAD Session    ${min}    apn=${SAD_APN_SOS}    seq=3
    ${file}=    Write SAD List File    17    ${min}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    1
    SAD 1004 MIN Should Be Sent    ${text}    ${min}    1    1

TC-SAD-018 1004 - 비 ims·sos 세션 없음 target empty·Fail·HIST 확인 (Total 1 / Success 0)
    [Documentation]    ims · sos 세션만 있는 MIN → `PDB MIN[<MIN>] target empty`,
    ...    `DoWorkMinList Fail! PDB [Total : 1 / Success : 0]`, HIST 1,0.
    [Tags]    sad    1004    negative    hist
    ${min}=    SAD 1004 MIN    18
    Seed SAD Session    ${min}    apn=${SAD_APN_IMS}    seq=1
    Seed SAD Session    ${min}    apn=${SAD_APN_SOS}    seq=2
    ${file}=    Write SAD List File    18    ${min}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    0
    SAD 1004 MIN Should Be Empty    ${text}    ${min}

TC-SAD-019 1004 - 세션 없는 MIN 섞임 처리 확인 (Total 3 / Success 2)
    [Documentation]    목록 MIN 3건, 가운데 MIN 은 세션 없음 → 그 MIN 은 target empty,
    ...    `DoWorkMinList Normal Finished! PDB [Total : 3 / Success : 2]`.
    [Tags]    sad    1004    negative
    ${min0}=    SAD 1004 MIN    19    0
    ${min1}=    SAD 1004 MIN    19    1
    ${min2}=    SAD 1004 MIN    19    2
    Seed SAD Session    ${min0}
    Seed SAD Session    ${min2}
    ${file}=    Write SAD List File    19    ${min0}    ${min1}    ${min2}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    3    2
    SAD 1004 MIN Should Be Sent    ${text}    ${min0}    1    1
    SAD 1004 MIN Should Be Empty    ${text}    ${min1}
    SAD 1004 MIN Should Be Sent    ${text}    ${min2}    1    1

TC-SAD-020 1004 - 없는 송신 대상 HOST 섞임 처리 확인 (Total 2 / Success 1)
    [Documentation]    MIN 2건 — mp01.PCF-ROBOT 1건, mp01.${SAD_PCRF_NAME_NONE} 1건 →
    ...    `PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}`, 두 번째 MIN [1 / 0], [Total : 2 / Success : 1].
    [Tags]    sad    1004    negative
    ${min0}=    SAD 1004 MIN    20    0
    ${min1}=    SAD 1004 MIN    20    1
    Seed SAD Session    ${min0}
    Seed SAD Session    ${min1}    pcrf_name=${SAD_PCRF_NAME_NONE}
    ${file}=    Write SAD List File    20    ${min0}    ${min1}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    2    1
    SAD 1004 MIN Should Be Sent    ${text}    ${min0}    1    1
    SAD 1004 MIN Should Be Sent    ${text}    ${min1}    1    0
    Sad.Sad Log Should Contain    ${text}    PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}

TC-SAD-021 1004 - 목록 파일 없음 Can't open File 확인 (완료 줄·HIST 없음)
    [Documentation]    없는 파일 → 시작 줄 `DoWorkMinList` 뒤 `Can't open File [<FILE_PATH>/<파일>]`, 완료 줄 · HIST 없음.
    [Tags]    sad    1004    negative    hist
    ${file}=    Remove SAD List File    21
    Run SAD 1004    ${file}
    ${text}=    Wait SAD Log Line    Can't open File [${SAD_FILE_PATH.rstrip('/')}/${file}]
    Sad.Sad Log Should Not Contain    ${text}    PDB [Total :    ,D,${file},

TC-SAD-022 1004 - 빈 목록 파일 Fail·HIST 확인 (Total 0 / Success 0)
    [Documentation]    0줄 파일 → `DoWorkMinList Fail! PDB [Total : 0 / Success : 0]`, HIST 0,0.
    [Tags]    sad    1004    negative    hist
    ${file}=    Write SAD List File    22
    Run SAD 1004    ${file}
    Wait SAD List Finished    ${file}    0    0

TC-SAD-023 1004 - 빈 줄 Total 포함 확인 (known-issue, Total 2 / Success 1)
    [Documentation]    [known-issue] MIN 1건 + 빈 줄 1줄 → 빈 줄은 MIN '' 으로 조회되어 `PDB MIN[] target empty`,
    ...    `[Total : 2 / Success : 1]`. 소스는 빈 줄 · MIN 길이를 검사하지 않는다(CSADWork::DoWorkMinList).
    [Tags]    sad    1004    negative    known-issue
    ${min}=    SAD 1004 MIN    23
    Seed SAD Session    ${min}
    ${file}=    Write SAD List File    23    ${min}    ${EMPTY}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    2    1
    SAD 1004 MIN Should Be Sent    ${text}    ${min}    1    1
    Sad.Sad Log Should Contain    ${text}    PDB MIN[] target empty

TC-SAD-024 1004 - 송신 대상 버전 불일치 Fail 확인 (Version mismatch, Total 1 / Success 0)
    [Documentation]    lte 세션 mp01.${SAD_PCRF_NAME_BAD_VER}(PRI_VER ${SAD_BAD_VER}) →
    ...    `Noti Data Version mismatch [A : ${SAD_BAD_VER}]`, [1 / 0], `Fail! PDB [Total : 1 / Success : 0]`, HIST 1,0.
    ...    전제: TC-SAD-004 와 같다(dev.sql 의 ${SAD_PCRF_NAME_BAD_VER} 행 + SAD201 재기동).
    [Tags]    sad    1004    negative    hist
    ${min}=    SAD 1004 MIN    24
    Seed SAD Session    ${min}    pcrf_name=${SAD_PCRF_NAME_BAD_VER}
    ${file}=    Write SAD List File    24    ${min}
    Run SAD 1004    ${file}
    ${text}=    Wait SAD List Finished    ${file}    1    0
    IF    'PCRF Name does Not Exist - ' + $SAD_PCRF_NAME_BAD_VER in $text
        Fail    SAD201 이 ${SAD_PCRF_NAME_BAD_VER} 를 모릅니다 — dev.sql 시드 뒤 SAD201 을 재기동하십시오
    END
    SAD 1004 MIN Should Be Sent    ${text}    ${min}    1    0
    Sad.Sad Log Should Contain    ${text}    Noti Data Version mismatch [A : ${SAD_BAD_VER}]

# ════════════════════════════════════════════════════════════════
# 1005 — MIN 1건, 5G SMF 세션(설정 DNN) → T_PCF_SESSION_NOTI INSERT (CSADWork::DoWorkMinSessionSa)
#        [SAD] DNN 에 있는 DNN 의 세션만 조회한다. RBUS 노티 · HIST 없음. 실행마다 SESS_DETACH_WORK_ID +1
# ════════════════════════════════════════════════════════════════

TC-SAD-025 1005 - 설정 DNN 세션 PCF 세션 노티 INSERT 확인 (Success 1, Goldilocks 1)
    [Documentation]    [SAD] DNN 첫 값의 SMF 세션 1건 → `Fetch Data`, 완료 줄 [Total : 1 / Success : 1 / Fail : 0 / … Goldilocks: 1],
    ...    노티 1행: PCF_NAME=NODE_ID, DNN, SST, SD, MDN_LIST_CNT 1, MDN_LIST=MDN, WORK_ID=실행 전 SESS_DETACH_WORK_ID + 1.
    [Tags]    sad    1005    smoke    db
    ${min}=    SAD 1005 MIN    25
    Seed SAD SMF Session    ${min}
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    ${text}=    Wait SAD 1005 Finished    1    0    1
    Log SAD Lines    ${text}    Fetch Data
    ${rows}=    SAD 1005 Noti Should Be    ${min}    1    ${before}
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-026 1005 - 설정 DNN 여러 개 세션 노티 행 분리 확인 (Goldilocks 2)
    [Documentation]    같은 NODE_ID 에 [SAD] DNN 첫 값 · 마지막 값 세션 → DNN 별 노티 2행, 완료 줄 Goldilocks: 2.
    [Tags]    sad    1005    db
    IF    len($SAD_DNN_LIST) < 2    Fail    [SAD] DNN 이 1개(${SAD_DNN}) — DNN 여러 개를 확인할 수 없습니다
    ${dnn_1}=    Set Variable    ${SAD_DNN_LIST}[0]
    ${dnn_2}=    Set Variable    ${SAD_DNN_LIST}[-1]
    ${min}=    SAD 1005 MIN    26
    Seed SAD SMF Session    ${min}    dnn=${dnn_1}    seq=1
    Seed SAD SMF Session    ${min}    dnn=${dnn_2}    seq=2
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    Wait SAD 1005 Finished    1    0    2
    ${rows}=    SAD 1005 Noti Should Be    ${min}    2    ${before}
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID}    ${dnn_1}
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID}    ${dnn_2}

TC-SAD-027 1005 - NODE_ID 별 노티 행 분리 확인 (Goldilocks 2)
    [Documentation]    같은 DNN 에 NODE_ID 2개 세션 → NODE_ID(PCF_NAME) 별 노티 2행, 완료 줄 Goldilocks: 2.
    [Tags]    sad    1005    db
    ${min}=    SAD 1005 MIN    27
    Seed SAD SMF Session    ${min}    node_id=${SAD_SMF_NODE_ID}    seq=1
    Seed SAD SMF Session    ${min}    node_id=${SAD_SMF_NODE_ID_2}    seq=2
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    Wait SAD 1005 Finished    1    0    2
    ${rows}=    SAD 1005 Noti Should Be    ${min}    2    ${before}
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID_2}    ${SAD_DNN_LIST}[0]

TC-SAD-028 1005 - 설정 밖 DNN 세션 제외 확인 (Fail 1, INSERT 0)
    [Documentation]    [SAD] DNN 에 없는 ${SAD_DNN_OUT} 세션만 → `Select SMF Seseeion Not Found … MIN[..] MDN[..]`,
    ...    완료 줄 [Total : 1 / Success : 0 / Fail : 1 / … Goldilocks: 0], 노티 없음.
    [Tags]    sad    1005    negative    db
    ${min}=    SAD 1005 MIN    28
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    Seed SAD SMF Session    ${min}    dnn=${SAD_DNN_OUT}
    Run SAD 1005    ${min}
    ${text}=    Wait SAD 1005 Finished    0    1    0
    Sad.Sad Log Should Contain    ${text}    Not Found Min SMF Session MIN[${min}] MDN[${mdn}]
    ${rows}=    SAD 1005 Noti Rows    ${min}
    SadSmf.Sras Noti Should Be Empty    ${rows}    설정 밖 DNN ${SAD_DNN_OUT}

TC-SAD-029 1005 - 설정 DNN·설정 밖 DNN 섞임 처리 확인 (Goldilocks 1)
    [Documentation]    같은 NODE_ID 에 [SAD] DNN 첫 값 세션 + ${SAD_DNN_OUT} 세션 → 설정 DNN 노티 1행만, 완료 줄 Goldilocks: 1.
    [Tags]    sad    1005    db
    ${min}=    SAD 1005 MIN    29
    Seed SAD SMF Session    ${min}    seq=1
    Seed SAD SMF Session    ${min}    dnn=${SAD_DNN_OUT}    seq=2
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    Wait SAD 1005 Finished    1    0    1
    ${rows}=    SAD 1005 Noti Should Be    ${min}    1    ${before}
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-030 1005 - SMF 세션 없음 Not Found 확인 (Fail 1, WORK_ID 증가)
    [Documentation]    세션 없는 MIN → `Not Found`, 완료 줄 [Total : 1 / Success : 0 / Fail : 1 / … Goldilocks: 0], 노티 없음.
    ...    WORK_ID 는 세션 조회 전에 받으므로 SESS_DETACH_WORK_ID 는 1 오른다.
    [Tags]    sad    1005    negative    db
    ${min}=    SAD 1005 MIN    30
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    ${text}=    Wait SAD 1005 Finished    0    1    0
    Sad.Sad Log Should Contain    ${text}    Not Found Min SMF Session MIN[${min}] MDN[${mdn}]
    ${rows}=    SAD 1005 Noti Rows    ${min}
    SadSmf.Sras Noti Should Be Empty    ${rows}    세션 없음
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${{int($before) + 1}}    세션이 없어도 SESS_DETACH_WORK_ID 가 1 올라야 합니다

TC-SAD-031 1005 - S_NSSAI_SD 없음 NODATA 처리 확인 (노티 SD 빈 값)
    [Documentation]    S_NSSAI_SD 가 NULL 인 세션 → 조회 NVL 'NODATA' → 노티 S_NSSAI_SD 빈 값, Goldilocks: 1.
    [Tags]    sad    1005    db
    ${min}=    SAD 1005 MIN    31
    Seed SAD SMF Session    ${min}    sd=${NONE}
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    ${text}=    Wait SAD 1005 Finished    1    0    1
    Log SAD Lines    ${text}    Fetch Data
    ${rows}=    SAD 1005 Noti Should Be    ${min}    1    ${before}
    SAD 1005 Noti Row Should Be    ${rows}    ${min}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]    sd=${EMPTY}

TC-SAD-032 1005 - 같은 NODE·DNN 다른 S-NSSAI 묶음 확인 (known-issue, MDN_LIST 중복)
    [Documentation]    [known-issue] 같은 NODE_ID · DNN 에 S-NSSAI(SST/SD) 가 다른 세션 2건 → 묶음을 NODE_ID · DNN 으로만 나눠
    ...    노티 1행, MDN_LIST_CNT 2, MDN_LIST `<MDN>,<MDN>`, Goldilocks: 2. 행의 SST/SD 는 두 세션 중 하나다.
    [Tags]    sad    1005    db    known-issue
    ${min}=    SAD 1005 MIN    32
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    Seed SAD SMF Session    ${min}    sst=${SAD_SMF_SST}    sd=${SAD_SMF_SD}    seq=1
    Seed SAD SMF Session    ${min}    sst=${SAD_SMF_SST_2}    sd=${SAD_SMF_SD_2}    seq=2
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}
    Wait SAD 1005 Finished    1    0    2
    ${rows}=    SAD 1005 Noti Should Be    ${min}    1    ${before}
    SadSmf.Sras Noti Row Should Match    ${rows}[0]    ${{[$mdn, $mdn]}}    pcf_name=${SAD_SMF_NODE_ID}
    ...    dnn=${SAD_DNN_LIST}[0]    package_id=${SAD_PKG_ID}
    Should Contain    ${{[str($SAD_SMF_SST), str($SAD_SMF_SST_2)]}}    ${{str($rows[0]['S_NSSAI_SST'])}}

TC-SAD-033 1005 - 11자리 인자 Invalid Argument 확인 (완료 줄 없음, WORK_ID 변화 없음)
    [Documentation]    11자리 인자 → `>>>> Invalid Argument[<인자>]`, 완료 줄 없음, SESS_DETACH_WORK_ID 그대로.
    [Tags]    sad    1005    negative
    ${min}=    SAD 1005 MIN    33
    ${arg}=    Set Variable    ${min}0
    ${before}=    SAD Work Id
    Run SAD 1005    ${arg}
    ${text}=    Wait SAD Log Line    Invalid Argument[${arg}]
    Sad.Sad Log Should Not Contain    ${text}    Min Session Normal Finished!
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${before}    인자 오류인데 SESS_DETACH_WORK_ID 가 바뀌었습니다

TC-SAD-034 1005 - actType 오류 unknow Action Type 확인 (완료 줄 없음)
    [Documentation]    actType X → `>>>> DoWorkMinSessionSa unknow Action Type [X]`, 완료 줄 없음, SESS_DETACH_WORK_ID 그대로.
    [Tags]    sad    1005    negative
    ${min}=    SAD 1005 MIN    34
    ${before}=    SAD Work Id
    Run SAD 1005    ${min}    act_type=X
    ${text}=    Wait SAD Log Line    DoWorkMinSessionSa unknow Action Type [X]
    Sad.Sad Log Should Not Contain    ${text}    Min Session Normal Finished!
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${before}    actType 오류인데 SESS_DETACH_WORK_ID 가 바뀌었습니다

# ════════════════════════════════════════════════════════════════
# 1006 — MIN 목록 파일, 5G SMF 세션(설정 DNN) → NODE_ID·DNN 별 T_PCF_SESSION_NOTI INSERT + HIST
#        (CSADWork::DoWorkMinSessionListSa). 파일 하나에 WORK_ID 하나(파일을 열기 전에 +1), RBUS 노티 없음.
#        Fail = 중복 줄 수 + 세션 없는 MIN 수, Success = Total − Fail
# ════════════════════════════════════════════════════════════════

TC-SAD-035 1006 - 정상 MIN 1건 노티 INSERT·HIST 확인 (Success 1, Goldilocks 1)
    [Documentation]    목록 MIN 1건, [SAD] DNN 첫 값 SMF 세션 → `Duplication Count[0]`,
    ...    완료 줄 [Total : 1 / Success : 1 / Fail : 0 / … Goldilocks : 1], HIST `…,D,<파일>,1,1`,
    ...    노티 1행(MDN_LIST=MDN, CNT 1), WORK_ID = 실행 전 SESS_DETACH_WORK_ID + 1.
    [Tags]    sad    1006    smoke    db    hist
    ${min}=    SAD 1006 MIN    35
    Seed SAD SMF Session    ${min}
    ${file}=    Write SAD List File    35    ${min}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    1    1    0    1
    Sad.Sad Log Should Contain    ${text}    MIN LIST Total List Count[1] Duplication Count[0]
    ${rows}=    SAD 1006 Noti Should Be    ${{[$min]}}    1    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min]}}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-036 1006 - 같은 NODE·DNN MIN 3건 MDN_LIST 묶음 확인 (노티 1행, CNT 3)
    [Documentation]    MIN 3건이 모두 같은 NODE_ID · DNN → 노티 1행, MDN_LIST 에 MDN 3개(CNT 3), Goldilocks : 3, HIST 3,3.
    [Tags]    sad    1006    db    hist
    ${mins}=    Create List
    FOR    ${i}    IN RANGE    3
        ${min}=    SAD 1006 MIN    36    ${i}
        Seed SAD SMF Session    ${min}
        Append To List    ${mins}    ${min}
    END
    ${file}=    Write SAD List File    36    @{mins}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    Wait SAD 1006 Finished    ${file}    3    3    0    3
    ${rows}=    SAD 1006 Noti Should Be    ${mins}    1    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${mins}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-037 1006 - NODE_ID 별 노티 행 분리 확인 (노티 2행, 같은 WORK_ID)
    [Documentation]    MIN 2건의 세션 NODE_ID 가 다름 → NODE_ID(PCF_NAME) 별 노티 2행, 같은 WORK_ID, Goldilocks : 2.
    [Tags]    sad    1006    db
    ${min_1}=    SAD 1006 MIN    37    0
    ${min_2}=    SAD 1006 MIN    37    1
    Seed SAD SMF Session    ${min_1}    node_id=${SAD_SMF_NODE_ID}
    Seed SAD SMF Session    ${min_2}    node_id=${SAD_SMF_NODE_ID_2}
    ${file}=    Write SAD List File    37    ${min_1}    ${min_2}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    Wait SAD 1006 Finished    ${file}    2    2    0    2
    ${rows}=    SAD 1006 Noti Should Be    ${{[$min_1, $min_2]}}    2    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min_1]}}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min_2]}}    ${SAD_SMF_NODE_ID_2}    ${SAD_DNN_LIST}[0]

TC-SAD-038 1006 - 중복 MIN 줄 제거 확인 (Duplication 1, Total 3 / Success 2)
    [Documentation]    목록 A, A, B → 정렬·중복 제거 `Duplication Count[1]`, 중복은 Fail 로 센다
    ...    → [Total : 3 / Success : 2 / Fail : 1 / … Goldilocks : 2], HIST 3,2, 노티 1행 MDN_LIST A,B.
    [Tags]    sad    1006    db    hist
    ${min_a}=    SAD 1006 MIN    38    0
    ${min_b}=    SAD 1006 MIN    38    1
    Seed SAD SMF Session    ${min_a}
    Seed SAD SMF Session    ${min_b}
    ${file}=    Write SAD List File    38    ${min_a}    ${min_a}    ${min_b}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    3    2    1    2
    Sad.Sad Log Should Contain    ${text}    MIN LIST Total List Count[3] Duplication Count[1]
    ${rows}=    SAD 1006 Noti Should Be    ${{[$min_a, $min_b]}}    1    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min_a, $min_b]}}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-039 1006 - 세션 없는 MIN 섞임 처리 확인 (Total 3 / Success 2, MDN_LIST 2개)
    [Documentation]    목록 A, B(세션 없음), C → B 는 `Not Found Min SMF Session MIN[B] MDN[..]`,
    ...    [Total : 3 / Success : 2 / Fail : 1 / … Goldilocks : 2], HIST 3,2, 노티 1행 MDN_LIST A,C.
    [Tags]    sad    1006    db    hist
    ${min_a}=    SAD 1006 MIN    39    0
    ${min_b}=    SAD 1006 MIN    39    1
    ${min_c}=    SAD 1006 MIN    39    2
    ${mdn_b}=    Sad.Sad Min To Mdn    ${min_b}
    Seed SAD SMF Session    ${min_a}
    Seed SAD SMF Session    ${min_c}
    ${file}=    Write SAD List File    39    ${min_a}    ${min_b}    ${min_c}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    3    2    1    2
    Sad.Sad Log Should Contain    ${text}    Not Found Min SMF Session MIN[${min_b}] MDN[${mdn_b}]
    ${rows}=    SAD 1006 Noti Should Be    ${{[$min_a, $min_b, $min_c]}}    1    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min_a, $min_c]}}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-040 1006 - 설정 밖 DNN 세션만 Not Found Min List 확인 (Success 0, INSERT 0)
    [Documentation]    목록 MIN 1건, 세션은 [SAD] DNN 에 없는 ${SAD_DNN_OUT} 뿐 → `Not Found Min SMF Session MIN[..]`,
    ...    `SMF Seseeion Not Found Min List SMF Session`, [Total : 1 / Success : 0 / Fail : 1 / … Goldilocks : 0], HIST 1,0, 노티 없음.
    [Tags]    sad    1006    negative    db    hist
    ${min}=    SAD 1006 MIN    40
    ${mdn}=    Sad.Sad Min To Mdn    ${min}
    Seed SAD SMF Session    ${min}    dnn=${SAD_DNN_OUT}
    ${file}=    Write SAD List File    40    ${min}
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    1    0    1    0
    Sad.Sad Log Should Contain    ${text}    Not Found Min SMF Session MIN[${min}] MDN[${mdn}]
    ...    SMF Seseeion Not Found Min List SMF Session
    ${rows}=    SAD 1006 Noti Rows    ${min}
    SadSmf.Sras Noti Should Be Empty    ${rows}    설정 밖 DNN ${SAD_DNN_OUT}

TC-SAD-041 1006 - 목록 파일 없음 Can't open File 확인 (완료 줄·HIST 없음, WORK_ID 증가)
    [Documentation]    없는 파일 → `>>>> Can't open File [<FILE_PATH>/<파일>]`, 완료 줄 · HIST 없음.
    ...    WORK_ID 는 파일을 열기 전에 받으므로 SESS_DETACH_WORK_ID 는 1 오른다.
    [Tags]    sad    1006    negative
    ${file}=    Remove SAD List File    41
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    ${text}=    Wait SAD Log Line    Can't open File [${SAD_FILE_PATH}/${file}]
    Sad.Sad Log Should Not Contain    ${text}    Min List Session Normal Finished!    ,D,${file},
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${{int($before) + 1}}    파일이 없어도 SESS_DETACH_WORK_ID 가 1 올라야 합니다

TC-SAD-042 1006 - 빈 목록 파일 처리 확인 (Total 0, HIST 0,0)
    [Documentation]    0줄 파일 → `MIN LIST Total List Count[0] Duplication Count[0]`, `SMF Seseeion Not Found Min List SMF Session`,
    ...    [Total : 0 / Success : 0 / Fail : 0 / … Goldilocks : 0], HIST 0,0.
    [Tags]    sad    1006    negative    hist
    ${file}=    Write SAD List File    42
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    0    0    0    0
    Sad.Sad Log Should Contain    ${text}    MIN LIST Total List Count[0] Duplication Count[0]
    ...    SMF Seseeion Not Found Min List SMF Session

TC-SAD-043 1006 - 빈 줄 Total 포함 확인 (known-issue, Total 2 / Success 1)
    [Documentation]    [known-issue] 목록 MIN 1건 + 빈 줄 → 빈 줄도 한 건으로 세고 조회에 실패해 Fail 로 센다
    ...    → [Total : 2 / Success : 1 / Fail : 1 / … Goldilocks : 1], HIST 2,1, 노티 1행.
    [Tags]    sad    1006    db    hist    known-issue
    ${min}=    SAD 1006 MIN    43
    Seed SAD SMF Session    ${min}
    ${file}=    Write SAD List File    43    ${min}    ${EMPTY}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    2    1    1    1
    Sad.Sad Log Should Contain    ${text}    MIN LIST Total List Count[2] Duplication Count[0]
    ${rows}=    SAD 1006 Noti Should Be    ${{[$min]}}    1    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min]}}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-044 1006 - 앞 줄보다 짧은 줄 MIN 처리 확인 (Total 2 / Success 1, 짧은 줄 노티 INSERT)
    [Documentation]    11자리 줄 다음에 10자리 MIN B(세션 있음) → B 가 정상 조회되어 노티 1행, 11자리 줄은
    ...    `Not Found Min SMF Session MIN[<11자리>]` → [Total : 2 / Success : 1 / Fail : 1 / … Goldilocks : 1], HIST 2,1.
    ...    참고 소스(DoWorkMinSessionListSa)는 MIN 끝 위치(nindex)를 줄마다 되돌리지 않아 B 를 줄바꿈까지 읽을 것으로
    ...    보였으나, 141 의 SAD201 은 B 를 정상 처리한다(2026-12-12 실행) — 이 동작이 유지되는지 본다.
    [Tags]    sad    1006    db    hist
    ${long}=    SAD 1006 MIN    44    0
    ${long}=    Set Variable    ${long}0
    ${min}=    SAD 1006 MIN    44    1
    Seed SAD SMF Session    ${min}
    ${file}=    Write SAD List File    44    ${long}    ${min}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    ${text}=    Wait SAD 1006 Finished    ${file}    2    1    1    1
    Sad.Sad Log Should Contain    ${text}    Not Found Min SMF Session MIN[${long}] MDN[
    ${rows}=    SAD 1006 Noti Should Be    ${{[$min]}}    1    ${before}
    SAD 1006 Noti Row Should Be    ${rows}    ${{[$min]}}    ${SAD_SMF_NODE_ID}    ${SAD_DNN_LIST}[0]

TC-SAD-045 1006 - actType 오류 unknow Action Type 확인 (완료 줄·HIST 없음, WORK_ID 변화 없음)
    [Documentation]    actType X → `>>>> DoWorkMinSessionListSa unknow Action Type [X]`, 완료 줄 · HIST 없음, SESS_DETACH_WORK_ID 그대로.
    [Tags]    sad    1006    negative
    ${min}=    SAD 1006 MIN    45
    ${file}=    Write SAD List File    45    ${min}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}    act_type=X
    ${text}=    Wait SAD Log Line    DoWorkMinSessionListSa unknow Action Type [X]
    Sad.Sad Log Should Not Contain    ${text}    Min List Session Normal Finished!    ,D,${file},
    ${after}=    SAD Work Id
    Should Be Equal As Integers    ${after}    ${before}    actType 오류인데 SESS_DETACH_WORK_ID 가 바뀌었습니다

TC-SAD-046 1006 - MDN_LIST 길이 한도 행 분리 확인 (MIN 101건 → 노티 2행, CNT 100 + 1)
    [Documentation]    같은 NODE_ID · DNN 의 MIN ${SAD_1006_BULK_COUNT}건 → MDN_LIST(1200자)에 `<MDN>,` 12자씩 100개까지 들어가고
    ...    나머지 1개는 다음 행 → 노티 2행(CNT 100, 1), 같은 WORK_ID, 두 행의 MDN 합이 목록 전체, Goldilocks : 101.
    [Tags]    sad    1006    db    hist
    ${mins}=    SAD 1006 Bulk MINs
    FOR    ${min}    IN    @{mins}
        Seed SAD SMF Session    ${min}
    END
    ${n}=    Get Length    ${mins}
    ${file}=    Write SAD List File    46    @{mins}
    ${before}=    SAD Work Id
    Run SAD 1006    ${file}
    Wait SAD 1006 Finished    ${file}    ${n}    ${n}    0    ${n}
    ${rows}=    SAD 1006 Noti Should Be    ${mins}    2    ${before}
    ${counts}=    Sad.Sad Noti Rows By Count    ${rows}
    Should Be Equal    ${counts}    ${{[1, 100]}}    노티 행 MDN_LIST_CNT 가 100 + 1 이 아닙니다
    ${got}=    Evaluate    sorted(m for r in $rows for m in r['MDNS'])
    ${want}=    Sad.Sad Mins To Mdns    ${mins}
    Lists Should Be Equal    ${got}    ${{sorted($want)}}    노티 두 행의 MDN 이 목록 전체와 다릅니다
    FOR    ${row}    IN    @{rows}
        SadSmf.Sras Noti Row Should Match    ${row}    ${row}[MDNS]    pcf_name=${SAD_SMF_NODE_ID}
        ...    dnn=${SAD_DNN_LIST}[0]    sst=${SAD_SMF_SST}    sd=${SAD_SMF_SD}    package_id=${SAD_PKG_ID}
    END
