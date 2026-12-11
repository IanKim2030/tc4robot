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

TC-SAD-001 1002 정상 세션이면 PCF-ROBOT 으로 노티 1건이 나간다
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

TC-SAD-002 1002 세션이 없으면 target empty 로 끝나고 노티가 없다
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

TC-SAD-003 1002 송신 대상 HOST 가 T_PCRF_CONN_LIST 에 없으면 노티하지 않는다
    [Documentation]    DESTINATION_HOST mp01.${SAD_PCRF_NAME_NONE} → `PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}`,
    ...    target 1, [1 / 0].
    [Tags]    sad    1002    negative
    ${min}=    SAD TC MIN    3
    Seed SAD Session    ${min}    pcrf_name=${SAD_PCRF_NAME_NONE}
    Run SAD 1002    ${min}
    ${text}=    Wait SAD 1002 Finished    ${min}    1    0
    Sad.Sad Log Should Contain    ${text}    PCRF Name does Not Exist - ${SAD_PCRF_NAME_NONE}

TC-SAD-004 1002 송신 대상 버전이 V2000·V1000 이 아니면 노티하지 않는다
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
