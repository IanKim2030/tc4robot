*** Settings ***
Documentation
...    CMSWEB 시뮬레이터 키워드 — 도구가 CMSWEB(SKT 통합 구성관리 시스템) 서버 역할
...
...    [인터페이스]
...      제어 채널 : PG.CMS → 도구 ${CMS_LISTEN_PORT} (도구 Listen, 13B 헤더 + EUC-KR JSON)
...      파일 채널 : [CMS] CMSWEB_SFTP 로 고른다(PG 와 같이 'N' 이면 FTP, 그 밖은 SFTP)
...                  SFTP → 도구 SFTP ${CMS_SFTP_PORT}([CMS] CMS_SFTP_PORT) / FTP → 도구 FTP ${CMS_FTP_PORT}(PG 고정 21)
...      FIN       : SFTP → 도구 호스트 실제 sshd ${CMS_FIN_SSH_PORT} (PUT .FIN, ${CMS_FIN_MODE}=sshd)
...                  FTP  → GET 과 같은 FTP 세션으로 도구 FTP 에 PUT (기동 시 simulator 로 바뀐다)
...      SC 전달   : [CMS] NWDAF_SFTP 로 고른다 — SFTP ${CMS_SC_SFTP_PORT}(NWDAF_SFTP_PORT) /
...                  FTP ${CMS_SC_FTP_PORT}(NWDAF_FTP_PORT). SC_FTP_YN=Y — 받은 파일 + .FIN PUT,
...                  가상 경로 ${CMS_SC_PATH} → 실제 ${CMS_SC_UPLOAD_DIR}. SC 시험에서만 띄운다.
...      PDB       : PG 가 처리 결과를 T_CMSWEB_ZONE 에 넣는다
...
...    [Suite 정책]
...      Suite Setup    : Prepare CMSWEB — 설정 확정(PG_V2.cfg) → 전제 확인 → FIN 디렉터리 확인
...                       → 다운로드 서버·업로드(SC 수신) 서버 기동 → CMS201 .RUN touch → Listen
...                       → PG 접속·REG 수신 → REG_OK
...      TC 판정        : NTI → ANS 수신 뒤 다운로드 서버에서 가져갔는지, 업로드 서버로 올라왔는지 본다
...                       (PDB 는 첫 DB 판정 때 접속한다 — db 태그를 빼면 PDB 없이 돈다)
...      Test Setup     : Check CMS Session (닫혀 있으면 슈트 중단)
...      Suite Teardown : Close CMSWEB — T_CMSWEB_ZONE 행은 남김(FIN·SC 파일도 기본으로 남김) → 연결·서버 종료
...
...    상세: tests/cms/SPEC.md
Library    Collections
Library    ${CURDIR}/../libraries/TcpHelper.py    WITH NAME    Tcp
Library    ${CURDIR}/../libraries/CmsHelper.py    WITH NAME    Cms
Library    ${CURDIR}/../libraries/PdbHelper.py    WITH NAME    CmsDb
Library    ${CURDIR}/../libraries/RuntimeConfig.py    WITH NAME    Runtime
Resource   ${CURDIR}/ssh_keywords.robot
Resource   ${CURDIR}/cms_variables.robot


*** Variables ***
${CMS_SRV_SOCK}       ${NONE}
${CMS_CONN}           ${NONE}
${CMS_REG_MSG}        ${NONE}
${CMS_SFTP_SERVER}    ${NONE}    # 파일 서버 핸들 — SFTP 든 FTP 든 같은 인터페이스(files/downloads/clear)
${CMS_FILE_PROTO}     SFTP       # Resolve CMS Settings 가 [CMS] CMSWEB_SFTP 로 정한다
${CMS_SC_FILE_PROTO}  SFTP       # Resolve CMS Settings 가 [CMS] NWDAF_SFTP 로 정한다
${CMS_DB_CONN}        ${NONE}
${CMS_DB_CONN_2}      ${NONE}
&{CMS_ZONES}         # 시작 전 T_ZONE_LIST 조회 결과(DB1) — 서비스코드 → Cms Zone Summary (조회 오류면 Cms Zone Lookup Failed)
${CMS_ZONE_LOOKUP_NOTE}    ${EMPTY}    # 시작 전 조회를 못 한 이유(조회 생략·PDB 접속 실패) — 서비스코드 상태 'unknown' 사유
&{CMS_DL_PLAN}       problems=@{EMPTY}    # Cms Transfer Plan download ([CMS] CMSWEB_SFTP)
&{CMS_SC_PLAN}       problems=@{EMPTY}    # Cms Transfer Plan upload   ([CMS] NWDAF_SFTP)
&{CMS_LM_PLAN}       problems=@{EMPTY}    # Cms Transfer Plan lm       ([ZONE] SFTP_YN)
&{CMS_SET_CASES}     # NTI 세트(LTE/5G)가 함께 쓰는 NTI — 서비스코드 → Send CMS NTI 결과(세트당 1번 송신)
@{CMS_MSG_IDS}         # 이번 실행에서 보낸 NTI 의 messageId — 판정·로그용. T_CMSWEB_ZONE 행은 지우지 않는다
@{CMS_FIN_PREFIXES}    # 이번 실행에서 보낸 NTI 의 FIN 접두사 — Suite Teardown 이 이것과 맞는 FIN 만 지운다
${CMS_SC_SERVER}      ${NONE}
${CMS_SC_REAL_DIR}    ${EMPTY}
${CMS_SC_MODE}        local      # local: 도구가 SC 수신 서버를 띄운다 / remote: [SC] SC_PRIIP 서버에 접속해 확인한다
${CMS_SC_PORT}        ${EMPTY}   # PG 가 SC 로 올리는 포트 (NWDAF_SFTP_PORT 또는 NWDAF_FTP_PORT)
@{CMS_SC_FILES}       # 이번 실행의 SC 시험이 기대한 파일 이름 — Suite Teardown 이 이것만 지운다
${CMS_TARGET_NOTE}    ${EMPTY}   # CMSWEB_ADDR 가 이 도구 IP 가 아닐 때의 경고 — PG 미접속 실패 메시지에 붙인다
${CMS_SC_PROBLEM}     ${EMPTY}   # SC 쪽 준비 실패 사유 — 슈트는 멈추지 않고 SC 판정만 이 사유로 FAIL/생략
${CMS_SC_VERIFY_MODE}    file    # Resolve CMS Settings 가 ${CMS_SC_VERIFY} 로 정한다 — file / log
${CMS_SC_VERIFY_PROBLEM}    ${EMPTY}    # CMS_SC_VERIFY 값이 잘못됐을 때의 사유 — Prepare CMS SC Receiver 가 SC 문제로 올린다
${CMS_LM_SERVER}      ${NONE}
${CMS_LM_MODE}        none       # none: LM 업로드 대상 없음 / local: 도구가 LM 수신 / remote: LM 서버에 접속해 확인
${CMS_LM_PROBLEM}     ${EMPTY}   # LM 준비 실패 사유 — 슈트는 멈추지 않는다. ZONE 이 'F' 로 끝나면 그 FAIL 메시지에 붙인다
${CMS_LM_REAL_DIR}    ${EMPTY}


*** Keywords ***

# ══════════════════════════════════════════════════════════════════
# Suite 수명주기
# ══════════════════════════════════════════════════════════════════

Prepare CMSWEB
    [Documentation]
    ...    CMS 슈트 Suite Setup. 시험 환경이 준비되지 않으면 TC 를 **수행하지 않고 실패**로 끝낸다:
    ...    TC 에 필요한 설정값이 없음 / 파일 서버(SFTP·FTP)·업로드 서버 기동 실패 / PG.CMS 미접속 등.
    ...    이유는 콘솔에 ERROR 한 줄로 남기고, 각 TC 는 "Parent suite setup failed: CMS TC 미수행 — <이유>"
    ...    로 FAIL 된다(본문은 한 줄도 돌지 않는다). 종료 코드도 실패다.
    ${status}    ${error}=    Run Keyword And Ignore Error    Start CMSWEB Session
    IF    $status == 'FAIL'
        Log    [Suite] CMS TC 미수행 — ${error}    level=ERROR
        Fail    CMS TC 미수행 — ${error}
    END

Start CMSWEB Session
    [Documentation]    시험 환경 준비 — 설정 확정 → 전제 확인 → 서버 기동 → Listen → PG.CMS 접속·REG. 어느 단계든 실패하면 실패.
    Resolve CMS Settings
    Check CMS Settings Present
    Show CMS Zone List
    Check CMS Prerequisites
    Check CMS FIN Target
    Start CMS File Server
    Start CMS Upload Server
    Start CMS LM Server
    Ensure PG Process Running    ${CMS_PROCESS}    ${CMS_ZONE_PROCESS}
    Log    [Suite] CMSWEB 제어 채널 Listen → ${CMS_LISTEN_HOST}:${CMS_LISTEN_PORT} (허용 IP: ${CMS_ALLOWED_PEER_IPS})    console=True
    ${srv}=    Tcp.Server Start    ${CMS_LISTEN_PORT}    ${CMS_LISTEN_HOST}
    Set Suite Variable    ${CMS_SRV_SOCK}    ${srv}
    Accept CMS Session

Resolve CMS Settings
    [Documentation]
    ...    CLI > 환경 파일 > PG_V2.cfg [CMS] > 기본값 순으로 확정한 값을 슈트 변수로 둔다.
    ...    그 값으로 방향별 FTP/SFTP·포트를 Cms Transfer Plan 으로 정한다 — download([CMS] CMSWEB_SFTP,
    ...    SFTP 는 CMS_SFTP_PORT / FTP 는 21 고정), upload([CMS] NWDAF_SFTP, NWDAF_SFTP_PORT / NWDAF_FTP_PORT),
    ...    lm([ZONE] SFTP_YN, Resolve CMS LM Target). 값이 'Y'(공백·대소문자 무시)면 SFTP, 그 밖은 FTP.
    ${values}=    Runtime.Resolve Settings    cms
    ...    CMS_LISTEN_PORT    CMS_SFTP_PORT    CMS_PG_TARGET_ADDR    CMS_PG_GROUP
    ...    CMS_PG_KEY    CMS_PG_TIMEOUT    CMS_PG_USE_SFTP
    ...    CMS_SC_SFTP_PORT    CMS_SC_FTP_PORT    CMS_SC_USE_SFTP    CMS_SC_PATH    CMS_SC_PG_ADDR
    ...    CMS_LM_USE_SFTP    CMS_LM_SFTP_ADDR    CMS_LM_SFTP_PORT    CMS_LM_SFTP_PATH
    ...    CMS_LM_FTP_ADDR    CMS_LM_FTP_PORT    CMS_LM_FTP_PATH
    FOR    ${name}    ${value}    IN    &{values}
        Set Suite Variable    \${${name}}    ${value}
    END
    # 방향별 프로토콜·포트는 Cms Transfer Plan 한 곳에서 정한다. 방향마다 자기 섹션 키만 넘긴다.
    ${dl}=    Cms.Cms Transfer Plan    download
    ...    CMSWEB_SFTP=${CMS_PG_USE_SFTP}    CMS_SFTP_PORT=${CMS_SFTP_PORT}
    ${up}=    Cms.Cms Transfer Plan    upload
    ...    NWDAF_SFTP=${CMS_SC_USE_SFTP}    NWDAF_SFTP_PORT=${CMS_SC_SFTP_PORT}    NWDAF_FTP_PORT=${CMS_SC_FTP_PORT}
    Log CMS Transfer Plan    ${dl}
    Log CMS Transfer Plan    ${up}
    Set Suite Variable    ${CMS_DL_PLAN}    ${dl}
    Set Suite Variable    ${CMS_SC_PLAN}    ${up}
    Set Suite Variable    ${CMS_FILE_PROTO}    ${dl}[protocol]
    Set Suite Variable    ${CMS_SC_FILE_PROTO}    ${up}[protocol]
    # 도구 SFTP 다운로드 서버는 PG 가 붙는 포트에서 받는다. FTP 는 PG 가 21 고정이고, 도구는
    # ${CMS_FTP_PORT}(리다이렉트할 때만 21 이 아님)에서 받는다.
    IF    $dl['protocol'] == 'SFTP'
        Set Suite Variable    ${CMS_SFTP_PORT}    ${dl}[port]
    END
    Set Suite Variable    ${CMS_SC_PORT}    ${up}[port]
    Set Suite Variable    ${CMS_SC_PORT_KEY}    ${up}[port_key]
    IF    $up['protocol'] == 'SFTP'
        Set Suite Variable    ${CMS_SC_SFTP_PORT}    ${up}[port]
    ELSE
        Set Suite Variable    ${CMS_SC_FTP_PORT}    ${up}[port]
    END
    Resolve CMS LM Target
    IF    $CMS_FILE_PROTO == 'FTP' and $CMS_FIN_MODE == 'sshd'
        Log    [Suite] CMSWEB_SFTP=${CMS_PG_USE_SFTP} → FTP 모드 — FIN 은 같은 FTP 세션으로 오므로 FIN 확인을 simulator 로 바꾼다    console=True
        Set Suite Variable    ${CMS_FIN_MODE}    simulator
    END
    ${file_port}=    Set Variable If    $CMS_FILE_PROTO == 'SFTP'    ${CMS_SFTP_PORT}    ${CMS_FTP_PORT}
    Log    [Suite] 파일 채널 ${CMS_FILE_PROTO} (CMSWEB_SFTP=${CMS_PG_USE_SFTP}) 도구 포트 ${file_port} / SC 전달 ${CMS_SC_FILE_PROTO} (NWDAF_SFTP=${CMS_SC_USE_SFTP}) 포트 ${CMS_SC_PORT}    console=True
    ${verify}=    Cms.Cms Sc Verify Mode    ${CMS_SC_VERIFY}
    Set Suite Variable    ${CMS_SC_VERIFY_MODE}    ${verify}[mode]
    Set Suite Variable    ${CMS_SC_VERIFY_PROBLEM}    ${verify}[problem]
    IF    $verify['problem']
        Log    [Suite] ${verify}[problem]    level=WARN
    ELSE IF    $verify['mode'] == 'log'
        Log    [Suite] SC 업로드 판정=log — PG 호스트 ${PG_HOST} 의 ${CMS_LOG} 에서 Put 줄을 본다(SC 서버 파일·크기는 보지 않음)    console=True
    ELSE
        Log    [Suite] SC 업로드 판정=file — SC 수신 쪽 SC_PATH 의 파일을 본다    console=True
    END

Log CMS Transfer Plan
    [Documentation]    Cms Transfer Plan 결과를 남긴다 — 결정은 콘솔, 메운 값·공백 등(notes)과 PG 불일치(problems)는 WARN.
    [Arguments]    ${plan}
    Log    [Suite] ${plan}[text]    console=True
    FOR    ${note}    IN    @{plan}[notes]
        Log    [Suite] ${plan}[label] 설정 참고 — ${note}    level=WARN
    END
    FOR    ${problem}    IN    @{plan}[problems]
        Log    [Suite] ${plan}[label] 설정 문제 — ${problem}    level=WARN
    END

Resolve CMS LM Target
    [Documentation]
    ...    PG.ZONE 의 UPM(LM) 업로드 대상을 [ZONE] 섹션 값만으로 정한다(Cms Transfer Plan lm) — SFTP_YN 이
    ...    Y 면 SFTP(SFTP_ADDR/SFTP_PORT/SFTP_PATH, 계정 ${CMS_LM_SFTP_USER}), 아니면 FTP(ODALM_ACT_ADDR/
    ...    ODALM_PORT/ODALM_PATH_01, 계정 ${CMS_LM_FTP_USER}). 주소·경로 누락, 형식 오류, 포트 누락(PG 는 atoi →
    ...    0 으로 붙는다)은 ${CMS_LM_PLAN}[problems] 에 남고, LM 업로드가 필요할 때 Prepare CMS LM Receiver 가 쓴다.
    ${lm}=    Cms.Cms Transfer Plan    lm
    ...    SFTP_YN=${CMS_LM_USE_SFTP}
    ...    SFTP_ADDR=${CMS_LM_SFTP_ADDR}    SFTP_PORT=${CMS_LM_SFTP_PORT}    SFTP_PATH=${CMS_LM_SFTP_PATH}
    ...    ODALM_ACT_ADDR=${CMS_LM_FTP_ADDR}    ODALM_PORT=${CMS_LM_FTP_PORT}    ODALM_PATH_01=${CMS_LM_FTP_PATH}
    ${user}=    Set Variable If    $lm['protocol'] == 'SFTP'    ${CMS_LM_SFTP_USER}    ${CMS_LM_FTP_USER}
    Set Suite Variable    ${CMS_LM_PLAN}    ${lm}
    Set Suite Variable    ${CMS_LM_FILE_PROTO}    ${lm}[protocol]
    Set Suite Variable    ${CMS_LM_ADDR}    ${lm}[addr]
    Set Suite Variable    ${CMS_LM_PORT}    ${lm}[port]
    Set Suite Variable    ${CMS_LM_PATH}    ${lm}[path]
    Set Suite Variable    ${CMS_LM_USER}    ${user}
    Set Suite Variable    ${CMS_LM_KEYS}    ${lm}[keys]
    Set Suite Variable    ${CMS_LM_PORT_KEY}    ${lm}[port_key]
    Log CMS Transfer Plan    ${lm}
    Log    [Suite] LM 업로드(ZONE) 계정 ${user}    console=True

Check CMS Settings Present
    [Documentation]    TC 수행에 필요한 설정값이 모두 있는지 본다 — 비어 있으면 그 이름을 모두 모아 실패한다.
    ${missing}=    Create List
    # CMSWEB_SFTP/NWDAF_SFTP 와 포트는 비어도 Cms Transfer Plan 이 규칙대로 정하고 문제를 알린다 — 여기서 보지 않는다
    FOR    ${name}    IN    CMS_LISTEN_PORT    CMS_PG_GROUP    CMS_PG_KEY
    ...    CMS_SC_PATH    CMS_SFTP_USER    CMS_SC_SFTP_USER
    ...    CMS_REMOTE_DIR    CMS_PROCESS
        ${value}=    Get Variable Value    \${${name}}    ${EMPTY}
        IF    $value is None or str($value).strip() == ''
            Append To List    ${missing}    ${name}
        END
    END
    IF    $missing
        ${names}=    Evaluate    ', '.join($missing)
        Fail    TC 에 필요한 설정값이 없습니다 — ${names} (PG_V2.cfg [CMS]/[SC] 또는 환경 파일 config/env/<env>.py 확인)
    END

Check CMS Prerequisites
    [Documentation]
    ...    PG 설정이 이 도구를 가리키는지 확인한다. PG cfg 는 고치지 않는다 — 틀린 항목을 모두 모아
    ...    무엇을 바꿔야 하는지 알려 주고 슈트를 세운다(서버를 띄우기 전에 부른다).
    ...    다운로드(GET)·FIN·제어 채널은 모두 [CMS] CMSWEB_ADDR 로 간다(CCMSWeb.cpp, 별도 주소 키 없음).
    ...    다운로드 서버는 이 주소와 상관없이 **항상** 띄운다(NAT·VIP 로 다른 주소가 이 도구로 올 수 있다).
    ...    주소가 이 도구(${TOOL_HOST} 또는 이 호스트의 IP)가 아니면 경고만 남기고, PG.CMS 가 끝내 접속하지 않으면
    ...    접속 대기 실패 메시지에 이 경고를 붙인다. 비어 있으면(원격 설정을 끈 가짜 PG 시험) 확인하지 않는다.
    IF    $CMS_PG_TARGET_ADDR
        ${mine}=    Cms.Cms Is My Address    ${CMS_PG_TARGET_ADDR}    ${TOOL_HOST}
        IF    not ${mine}
            Set Suite Variable    ${CMS_TARGET_NOTE}    [CMS] CMSWEB_ADDR=${CMS_PG_TARGET_ADDR} 는 이 도구(${TOOL_HOST})의 IP 가 아닙니다 — 그 주소가 이 도구로 오지 않으면 PG.CMS 는 접속하지 않습니다. CMSWEB_ADDR=${TOOL_HOST} 로 바꾸고 CMS201 을 재기동하십시오(tests/cms/PG_CONFIG.md)
            Log    [Suite] ${CMS_TARGET_NOTE} — 다운로드 서버는 그대로 띄웁니다    level=WARN
        END
    END
    ${problems}=    Create List    @{CMS_DL_PLAN}[problems]
    IF    $CMS_FILE_PROTO == 'SFTP' and int($CMS_SFTP_PORT) < 1024
        Append To List    ${problems}    CMS_SFTP_PORT=${CMS_SFTP_PORT} → 도구 호스트의 실제 sshd/특권 포트입니다. 1024 이상(예: 2322)으로 바꾸십시오
    END
    IF    $CMS_FIN_MODE not in ('sshd', 'simulator')
        Fail    CMS_FIN_MODE=${CMS_FIN_MODE} → sshd(실제 PG, 기본) 또는 simulator 여야 합니다.
    END
    IF    $problems
        ${detail}=    Evaluate    ' / '.join($problems)
        Fail    PG_V2.cfg [CMS] 설정이 CMSWEB 시뮬레이터와 맞지 않습니다 — ${detail}. 바꾼 뒤 CMS201 을 재기동하십시오(tests/cms/PG_CONFIG.md).
    END

Check CMS FIN Target
    [Documentation]
    ...    sshd 모드: PG 의 FIN 이 떨어질 도구 호스트 실제 디렉터리(${CMS_REMOTE_DIR})를 FIN 계정으로
    ...    미리 확인한다(로그인·존재·쓰기). FIN PUT 이 실패하면 CmsMain 이 종료되므로 시험 전에 막는다.
    ...    비밀번호는 환경변수 PG_PWD_CMS_FIN_SSH(도구 호스트 실제 pg 계정), 없으면 PG_PWD_CMS_SFTP.
    IF    $CMS_FIN_MODE != 'sshd'
        Log    [Suite] FIN 확인 모드 ${CMS_FIN_MODE} — FIN 을 시뮬레이터 파일 서버(${CMS_FILE_PROTO}) 업로드 이력에서 본다    console=True
        RETURN
    END
    ${target}=    Cms.Cms Fin Ssh Check    ${CMS_FIN_SSH_HOST}    ${CMS_FIN_SSH_PORT}    ${CMS_FIN_SSH_USER}    ${CMS_REMOTE_DIR}
    Log    [Suite] FIN 확인 모드 sshd — ${target}    console=True

Start CMS File Server
    [Documentation]
    ...    CMSWEB 다운로드 서버를 ${CMS_FILE_PROTO} 로 띄운다(SFTP: CMS_SFTP_PORT, FTP: CMS_FTP_PORT).
    ...    계정은 ${CMS_SFTP_USER}, 비밀번호는 환경변수 PG_PWD_CMS_SFTP(둘 다 같은 CMSWEB 계정).
    IF    $CMS_FILE_PROTO == 'SFTP'
        ${srv}=    Cms.Cms Sftp Start    ${CMS_SFTP_PORT}    ${CMS_SFTP_HOST}    ${CMS_SFTP_USER}    ${CMS_REMOTE_DIR}
        ${where}=    Set Variable    ${CMS_SFTP_HOST}:${CMS_SFTP_PORT}
    ELSE
        ${srv}=    Cms.Cms Ftp Start    ${CMS_FTP_PORT}    ${CMS_FTP_HOST}    ${CMS_SFTP_USER}    ${CMS_REMOTE_DIR}
        ...    ${CMS_FTP_PASSIVE_PORTS}
        ${where}=    Set Variable    ${CMS_FTP_HOST}:${CMS_FTP_PORT}
    END
    Set Suite Variable    ${CMS_SFTP_SERVER}    ${srv}
    Log    [Suite] CMSWEB 다운로드 ${CMS_FILE_PROTO} 기동(항상, CMSWEB_ADDR=${CMS_PG_TARGET_ADDR}) → ${where} (계정 ${CMS_SFTP_USER}, 디렉터리 ${CMS_REMOTE_DIR})    console=True

Start CMS Upload Server
    [Documentation]
    ...    PG 가 SC_FTP_YN=Y 서비스코드의 파일·FIN 을 올리는 SC 쪽을 Suite Setup 에서 준비한다([SC] SC_PRIIP).
    ...    - 이 도구(${TOOL_HOST} 또는 이 호스트의 IP)면 local: 도구가 SC 수신 서버(SFTP/FTP)를 띄운다.
    ...    - 다른 IP 면 remote: 서버를 띄우지 않고 그 SC 서버에 PG 의 SC 계정으로 접속해 SC_PATH 를 읽을 수 있는지만
    ...      확인한다. 판정 때도 그 서버의 SC_PATH 를 본다.
    ...    - 비었으면 none: PG 의 SC 업로드가 갈 곳이 없다 — 서버를 띄우지 않는다.
    ...    준비가 안 돼도 슈트는 멈추지 않는다 — 사유를 ${CMS_SC_PROBLEM} 에 남기고 SC 업로드 판정 TC 만 FAIL,
    ...    SC_FTP_YN=N TC 의 "SC 업로드 없음" 확인은 생략(경고)한다.
    IF    $CMS_SC_SERVER is not None or $CMS_SC_MODE == 'remote'
        RETURN
    END
    # 프로토콜·포트(${CMS_SC_PORT}, ${CMS_SC_PORT_KEY})는 Resolve CMS Settings 의 Cms Transfer Plan upload 가 정했다
    ${status}    ${error}=    Run Keyword And Ignore Error    Prepare CMS SC Receiver
    IF    $status == 'FAIL'
        Set Suite Variable    ${CMS_SC_PROBLEM}    ${error}
        Log    [Suite] SC 쪽 준비 안 됨 — ${error} (슈트는 계속, SC 업로드 판정 TC 만 FAIL)    level=WARN
    END

Prepare CMS SC Receiver
    [Documentation]    Start CMS Upload Server 의 본체 — 준비하지 못하면 그 사유로 Fail 한다.
    IF    $CMS_SC_PLAN['problems']
        ${detail}=    Evaluate    ' / '.join($CMS_SC_PLAN['problems'])
        Fail    PG_V2.cfg [CMS] SC 업로드 설정 문제 — ${detail} (tests/cms/PG_CONFIG.md)
    END
    IF    $CMS_SC_VERIFY_PROBLEM
        Fail    ${CMS_SC_VERIFY_PROBLEM}
    END
    IF    $CMS_SC_VERIFY_MODE == 'log' and (not $CMS_LOG or not $PG_SSH_USER)
        Fail    CMS_SC_VERIFY=log 인데 PG 로그를 읽을 수 없습니다 — CMS_LOG='${CMS_LOG}', PG_SSH_USER='${PG_SSH_USER}' (config/env/<env>.py)
    END
    IF    not $CMS_SC_PG_ADDR
        Set Suite Variable    ${CMS_SC_MODE}    none
        Fail    [SC] SC_PRIIP 가 비어 있습니다 — PG 의 SC 업로드가 갈 곳이 없어 SC 수신 서버를 띄우지 않습니다(tests/cms/PG_CONFIG.md)
    END
    ${mine}=    Cms.Cms Is My Address    ${CMS_SC_PG_ADDR}    ${TOOL_HOST}
    IF    not ${mine}
        Set Suite Variable    ${CMS_SC_MODE}    remote
        Set Suite Variable    ${CMS_SC_REAL_DIR}    ${CMS_SC_PG_ADDR}:${CMS_SC_PATH}
        IF    $CMS_SC_VERIFY_MODE == 'log'
            Log    [Suite] [SC] SC_PRIIP=${CMS_SC_PG_ADDR} 는 이 도구가 아님 → SC 수신 서버를 띄우지 않는다. 판정=log 라 그 서버에 접속하지 않고 PG 로그(${CMS_LOG})로 본다    console=True
            RETURN
        END
        Log    [Suite] [SC] SC_PRIIP=${CMS_SC_PG_ADDR} 는 이 도구가 아님 → SC 수신 서버를 띄우지 않고 그 서버에 접속해 확인한다 (${CMS_SC_FILE_PROTO} ${CMS_SC_PORT}, ${CMS_SC_PATH})    console=True
        ${checked}=    Cms.Cms Sc Remote Check    ${CMS_SC_FILE_PROTO}    ${CMS_SC_PG_ADDR}    ${CMS_SC_PORT}
        ...    ${CMS_SC_SFTP_USER}    ${CMS_SC_PATH}
        Log    [Suite] SC 서버 확인(remote) — ${checked}    console=True
        RETURN
    END
    Set Suite Variable    ${CMS_SC_MODE}    local
    ${problems}=    Create List
    ${file_port}=    Set Variable If    $CMS_FILE_PROTO == 'SFTP'    ${CMS_SFTP_PORT}    ${CMS_FTP_PORT}
    IF    $CMS_SC_FILE_PROTO == 'SFTP' and int($CMS_SC_PORT) < 1024
        Append To List    ${problems}    ${CMS_SC_PORT_KEY}=${CMS_SC_PORT} → 도구 호스트의 실제 sshd/특권 포트입니다. 1024 이상으로 두십시오
    END
    IF    int($CMS_SC_PORT) == int($file_port)
        Append To List    ${problems}    ${CMS_SC_PORT_KEY}=${CMS_SC_PORT} → CMSWEB 파일 서버(${CMS_FILE_PROTO} ${file_port})와 달라야 합니다
    END
    # FTP 모드의 PG 는 CMSWEB 다운로드를 항상 21 로 붙는다 — 도구가 21 을 리다이렉트해 다른 포트로
    # 받더라도, SC 가 21 이면 PG 의 SC 업로드가 같은 리다이렉트를 타고 CMSWEB 서버로 들어간다.
    IF    $CMS_FILE_PROTO == 'FTP' and int($CMS_SC_PORT) == 21 and int($file_port) != 21
        Append To List    ${problems}    ${CMS_SC_PORT_KEY}=21 → PG 의 CMSWEB FTP 포트(21 고정)와 같아 SC 업로드가 CMSWEB FTP 서버(${file_port})로 갑니다. 다른 포트로 두십시오
    END
    IF    $problems
        ${detail}=    Evaluate    ' / '.join($problems)
        Fail    SC 수신 서버 전제가 맞지 않습니다 — ${detail}. 바꾼 뒤 CMS201 을 재기동하십시오(tests/cms/PG_CONFIG.md)
    END
    IF    $CMS_SC_FILE_PROTO == 'SFTP'
        ${srv}=    Cms.Cms Sc Sftp Start    ${CMS_SC_PORT}    ${CMS_SC_SFTP_HOST}    ${CMS_SC_SFTP_USER}
        ...    ${CMS_SC_PATH}    ${CMS_SC_UPLOAD_DIR}
    ELSE
        ${srv}=    Cms.Cms Sc Ftp Start    ${CMS_SC_PORT}    ${CMS_SC_SFTP_HOST}    ${CMS_SC_SFTP_USER}
        ...    ${CMS_SC_PATH}    ${CMS_SC_UPLOAD_DIR}    ${CMS_SC_FTP_PASSIVE_PORTS}
    END
    ${real_dir}=    Evaluate    $srv.mounts[0][1]
    Set Suite Variable    ${CMS_SC_SERVER}    ${srv}
    Set Suite Variable    ${CMS_SC_REAL_DIR}    ${real_dir}
    Log    [Suite] SC 수신 ${CMS_SC_FILE_PROTO} 기동(SC_PRIIP=${CMS_SC_PG_ADDR} 가 이 도구) → ${CMS_SC_SFTP_HOST}:${CMS_SC_PORT} (계정 ${CMS_SC_SFTP_USER}, ${CMS_SC_PATH} → ${real_dir})    console=True

Accept CMS Session
    [Documentation]    PG.CMS 접속을 받아 첫 REG 를 확인하고 REG_OK 로 답한다. 받은 REG 는 ${CMS_REG_MSG} 에 둔다.
    Log    [Suite] PG.CMS → CMSWEB 접속 대기 중 (최대 ${CMS_ACCEPT_TIMEOUT}초)...    console=True
    ${status}    ${result}=    Run Keyword And Ignore Error    Tcp.Server Accept    ${CMS_SRV_SOCK}
    ...    ${CMS_ACCEPT_TIMEOUT}    ${CMS_ALLOWED_PEER_IPS}    label=PG.CMS → CMSWEB(${CMS_LISTEN_PORT})
    IF    $status == 'FAIL'
        IF    $CMS_TARGET_NOTE
            Fail    ${result} — ${CMS_TARGET_NOTE}
        END
        Fail    ${result}
    END
    ${conn}    ${addr}=    Set Variable    ${result}
    Set Suite Variable    ${CMS_CONN}    ${conn}
    ${reg}=    Cms.Cms Expect    ${CMS_CONN}    REG    ${CMS_RECV_TIMEOUT}
    Log    [Suite] PG.CMS 접속 수락: ${addr} — REG ${reg}[body]    console=True
    ${ok}=    Cms.Cms Reg Result    ${TRUE}
    Cms.Cms Send    ${CMS_CONN}    REG    ${ok}
    Set Suite Variable    ${CMS_REG_MSG}    ${reg}

Show CMS Zone List
    [Documentation]
    ...    시작 전 — SC 전달 서비스코드(${CMS_SERVICE_CODES_SC}), ROBOT 시험 코드(${CMS_SERVICE_CODES_ROBOT}),
    ...    실제 존 코드 세트(${CMS_SERVICE_CODES_ZONE})의
    ...    T_ZONE_LIST 값(SC_FTP_YN·NOTI_YN·ZONE_CODE)을 조회해 보여 준다. 조회만 하고 INSERT/UPDATE 하지 않는다.
    ...    PG 와 같이 '_V..' 를 뗀 코드로 조회한다. 값이 어떻든 시작을 막지 않는다 — 판정은 TC 가 한다.
    ...    PDB 에 붙지 못하면 경고만 남기고 시작한다(값을 모르는 코드는 TC 가 그대로 시험한다).
    IF    not ${CMS_ZONE_SHOW}
        Log    [Suite] T_ZONE_LIST 조회 생략 (CMS_ZONE_SHOW=False)    console=True
        Set Suite Variable    ${CMS_ZONE_LOOKUP_NOTE}    시작 전 조회 생략(CMS_ZONE_SHOW=False)
        RETURN
    END
    ${status}    ${error}=    Run Keyword And Ignore Error    Ensure CMS DB Connection
    IF    $status == 'FAIL'
        Log    [Suite] T_ZONE_LIST 조회 불가 — PDB 접속 실패: ${error}    level=WARN    console=True
        Set Suite Variable    ${CMS_ZONE_LOOKUP_NOTE}    PDB 접속 실패: ${error}
        RETURN
    END
    ${codes}=    Create List    @{CMS_SERVICE_CODES_SC}
    FOR    ${code}    IN    @{CMS_SERVICE_CODES_ROBOT}    @{CMS_SERVICE_CODES_ZONE}    ${CMS_SERVICE_CODE}
        IF    $code not in $codes    Append To List    ${codes}    ${code}
    END
    ${dbs}=    Create List    DB1
    IF    $CMS_DB_CONN_2 is not None
        Append To List    ${dbs}    DB2
    END
    ${zones}=    Create Dictionary
    Log    [Suite] T_ZONE_LIST 조회 (시작 전, 변경 없음)    console=True
    FOR    ${db}    IN    @{dbs}
        ${conn}=    Set Variable If    $db == 'DB1'    ${CMS_DB_CONN}    ${CMS_DB_CONN_2}
        FOR    ${code}    IN    @{codes}
            ${key}=    Cms.Cms Zone Lookup Code    ${code}
            # 조회 오류(PDB 장애·SQL 오류)는 '행 없음'과 구분해 둔다 — 행 없음만 TC SKIP 사유가 된다
            ${q_status}    ${rows}=    Run Keyword And Ignore Error
            ...    CmsDb.Db Rows    ${conn}    ${CMS_DB_SQL_ZONE_LIST}    ${key}
            IF    $q_status == 'PASS'
                ${info}=    Cms.Cms Zone Summary    ${code}    ${rows}
            ELSE
                ${info}=    Cms.Cms Zone Lookup Failed    ${code}    ${rows}
                Log    [Suite] T_ZONE_LIST(${db}) ${info}[text]    level=WARN
            END
            # 메시지 안에 공백 2칸 이상을 두지 말 것 — Robot 이 인자 구분으로 읽어 로그 레벨로 해석한다
            Log    [Suite] T_ZONE_LIST(${db}) ${info}[text]    console=True
            IF    $code in $CMS_SERVICE_CODES_SC
                ${how}=    Set Variable If    $info['sc_ftp_yn'] == 'Y'
                ...    SC 업로드 TC 수행 / T_CMSWEB_ZONE TC SKIP    T_CMSWEB_ZONE TC 수행 / SC 업로드 TC SKIP
                Log    [Suite] T_ZONE_LIST(${db}) ${code} → ${how}    console=True
                ${lm}=    Set Variable If    $info['lm_ftp_yn'] == 'Y'    PG.ZONE 이 LM 으로 업로드(LM 수신 준비)    LM 업로드 없음
                Log    [Suite] T_ZONE_LIST(${db}) ${code} → LM_FTP_YN=${info}[lm_ftp_yn] ${lm}    console=True
            END
            # TC 판정은 DB1(PG 가 조회하는 쪽과 같다고 본다) 값으로 한다
            IF    $db == 'DB1'    Set To Dictionary    ${zones}    ${code}=${info}
        END
    END
    Set Suite Variable    ${CMS_ZONES}    ${zones}

CMS Zone Info
    [Documentation]
    ...    시작 전 조회한 이 코드의 T_ZONE_LIST 값(dict: sc_ftp_yn, zone_code, text …). 등록이 없으면 SKIP,
    ...    조회 오류·미조회면 FAIL(Check CMS Service Code required=True — 값이 있어야 판정할 수 있다).
    ...    sc_ftp_yn / noti_yn / lm_ftp_yn / dcg_ftp_yn / zone_code 를 주면 그 값이어야 한다(ROBOT 시험 코드 — DB 시드가 넣는 값).
    [Arguments]    ${code}    ${sc_ftp_yn}=${EMPTY}    ${noti_yn}=${EMPTY}    ${lm_ftp_yn}=${EMPTY}
    ...            ${dcg_ftp_yn}=${EMPTY}    ${zone_code}=${EMPTY}
    ${info}=    Check CMS Service Code    ${code}    required=${TRUE}
    ${bad}=    Evaluate    [k for k, v, got in (('sc_ftp_yn', $sc_ftp_yn, $info['sc_ftp_yn']), ('noti_yn', $noti_yn, $info['noti_yn']), ('lm_ftp_yn', $lm_ftp_yn, $info['lm_ftp_yn']), ('dcg_ftp_yn', $dcg_ftp_yn, $info['dcg_ftp_yn']), ('zone_code', $zone_code, $info['zone_code'])) if v and got != v]
    IF    $bad
        Fail    ${info}[text] — 이 TC 는 SC_FTP_YN=${sc_ftp_yn} NOTI_YN=${noti_yn} LM_FTP_YN=${lm_ftp_yn} DCG_FTP_YN=${dcg_ftp_yn} ZONE_CODE=${zone_code} 이 필요합니다(다른 값: ${bad}). config/db_seed/dev.sql 시드를 돌리십시오(run_tests.sh 기본 동작, SC_FTP_YN=N 코드는 바꾼 뒤 PG.ZONE 재기동)
    END
    RETURN    ${info}

Check CMS Service Code
    [Documentation]
    ...    TC 의 서비스코드가 CMS(T_ZONE_LIST)에 있는지 시작 전 조회 결과로 본다(Cms Service Code Check).
    ...    NTI 를 보내기 전에 부른다 — 처리 순서는 서비스코드 확인 → (Suite Setup 이 정한) 방향별 프로토콜 → 전송.
    ...    - 행 없음(조회 성공)            → SKIP. 사유는 SKIP 메시지(리포트)와 WARN 로그에 남는다.
    ...    - 조회 오류(PDB 장애·SQL 오류)  → 미존재로 보지 않는다. required=True 면 FAIL, 아니면 WARN 후 진행.
    ...    - 미조회(조회 생략·PDB 접속 실패) → required=True 면 FAIL, 아니면 진행(가짜 PG 시험은 조회 없이 돈다).
    ...    → 등록된 코드면 요약 dict, 그 밖은 ${NONE}.
    [Arguments]    ${code}    ${required}=${FALSE}
    ${check}=    Cms.Cms Service Code Check    ${CMS_ZONES}    ${code}    ${CMS_ZONE_LOOKUP_NOTE}
    IF    $check['state'] == 'missing'
        Log    [CMS] ${check}[reason]    level=WARN
        Skip    ${check}[reason]
    END
    IF    $check['state'] == 'found'
        RETURN    ${check}[info]
    END
    IF    ${required}
        Fail    ${check}[reason]
    END
    IF    $check['state'] == 'error'
        Log    [CMS] ${check}[reason] — 이 TC 는 값 없이 진행    level=WARN
    ELSE
        Log    [CMS] ${check}[reason] — 이 TC 는 값 없이 진행    console=False
    END
    RETURN    ${NONE}

Skip Unless SC_FTP_YN
    [Documentation]
    ...    시작 전 조회한 SC_FTP_YN 이 expected(Y/N) 가 아니면 이 TC 를 SKIP 한다(NTI 를 보내기 전에 호출).
    ...    SC_FTP_YN=Y 면 PG 는 SC 로 올리고 T_CMSWEB_ZONE 에 기록하지 않으며, N 이면 그 반대다(CCMSWeb::Run).
    [Arguments]    ${zone}    ${expected}
    Skip If    $zone['sc_ftp_yn'] != $expected
    ...    ${zone}[text] — SC_FTP_YN=${zone}[sc_ftp_yn] 이라 이 TC(SC_FTP_YN=${expected} 판정)는 SKIP
    Log    [CMS] ${zone}[text] → SC_FTP_YN=${expected}     console=False

PG Should Record CMSWEB Zone Row
    [Documentation]
    ...    SC_FTP_YN=N 일 때 PG 가 하는 일을 확인한다 — T_CMSWEB_ZONE 행을 본 뒤 SC 로 업로드하지 않았는지 본다.
    ...    행 값은 CCMSWeb::setData 를 따른다.
    ...          NOTI_YN=N            → STATUS F, REASON 'Err ZoneCode', FILESIZE 0
    ...          NOTI_YN=Y, 크기 0    → STATUS W, REASON 'Waiting State', FILESIZE 0
    ...          NOTI_YN=Y, 크기 > 0  → STATUS C(PG.ZONE 처리 단계에 따라 R/E/F 허용 — 결과는 ZONE 판정 TC), REASON 'OK', FILESIZE 실제 크기
    [Arguments]    ${case}    ${zone}
    Log    [CMS] ${zone}[text] → NOTI_YN=${zone}[noti_yn] 파일 ${case}[size]바이트    console=False
    IF    $zone['noti_yn'] == 'N'
        ${status}    ${reason}    ${size}=    Set Variable    ${CMS_STATUS_FAILED}    ${CMS_REASON_ZONE}    ${0}
    ELSE IF    int($case['size']) == 0
        ${status}    ${reason}    ${size}=    Set Variable    ${CMS_STATUS_WAITING}    ${CMS_REASON_WAITING}    ${0}
    ELSE
        ${status}    ${reason}    ${size}=    Set Variable    ${CMS_STATUS_OK}    ${CMS_REASON_OK}    ${case}[size]
    END
    Log    [CMS] 기대 T_CMSWEB_ZONE — STATUS ${status} / REASON ${reason} / FILESIZE ${size}
    Verify CMSWEB Zone Row In PDB    ${case}    ${status}    ${reason}
    ...    file_name=${case}[renamed]    file_size=${size}
    ...    zone_code=${zone}[zone_code]    service_code=${case}[service_code]
    PG Should Not Upload To SC    ${case}

Ensure CMS DB Connection
    [Documentation]    T_CMSWEB_ZONE 판정용 PDB 접속(한 번만). ${PDB_CONNSTR_2} 가 있으면 두 번째 DB 도 붙는다.
    IF    $CMS_DB_CONN is not None
        RETURN
    END
    ${conn}=    CmsDb.Db Connect    timeout=${PDB_TIMEOUT}    autocommit=${FALSE}
    Set Suite Variable    ${CMS_DB_CONN}    ${conn}
    ${has_2nd}=    CmsDb.Has Second Db
    IF    ${has_2nd}
        ${conn_2}=    CmsDb.Db Connect    timeout=${PDB_TIMEOUT}    autocommit=${FALSE}    which=${2}
        Set Suite Variable    ${CMS_DB_CONN_2}    ${conn_2}
    END

Start CMS LM Server
    [Documentation]
    ...    PG.ZONE 의 LM 업로드(LM_FTP_YN=Y)를 받을 쪽을 Suite Setup 에서 준비한다. 시작 전 조회한 서비스코드(세트·ROBOT) 중
    ...    LM_FTP_YN=Y 가 없으면 하지 않는다. 주소([ZONE] SFTP_ADDR 또는 ODALM_ACT_ADDR)가 이 도구(${TOOL_HOST} 또는 이 호스트의 IP)면
    ...    도구가 LM 수신 서버를 띄우고(local), 다른 주소면 그 서버에 LM 계정으로 접속해 경로를 확인한다(remote).
    ...    준비가 안 돼도 슈트는 멈추지 않는다 — 사유를 ${CMS_LM_PROBLEM} 에 남긴다. 그러면 PG.ZONE 의 LM 업로드가
    ...    실패해 STATUS 'F' 가 되고, ZONE 판정 TC 가 이 사유를 붙여 FAIL 한다.
    # Evaluate 의 리스트 내포 안에서는 $변수 를 못 읽는다(Robot 네임스페이스) — FOR 로 모은다
    ${need}=    Create List
    FOR    ${code}    IN    @{CMS_ZONES}
        ${info}=    Evaluate    $CMS_ZONES.get($code, {})
        IF    $info.get('lm_ftp_yn') == 'Y'    Append To List    ${need}    ${code}
    END
    IF    not $need
        Log    [Suite] LM 업로드 대상 없음(세트 서비스코드 LM_FTP_YN≠Y 또는 미조회) → LM 수신 준비 생략    console=True
        RETURN
    END
    ${status}    ${error}=    Run Keyword And Ignore Error    Prepare CMS LM Receiver    ${need}
    IF    $status == 'FAIL'
        Set Suite Variable    ${CMS_LM_PROBLEM}    ${error}
        Log    [Suite] LM 수신 준비 실패 — ${error} (슈트는 계속, PG.ZONE 의 LM 업로드가 실패하면 ZONE 판정 TC 가 FAIL)    level=WARN
    END

Prepare CMS LM Receiver
    [Documentation]    Start CMS LM Server 의 본체 — 실패하면 그 사유로 Fail 한다.
    [Arguments]    ${codes}
    IF    $CMS_LM_PLAN['problems']
        ${detail}=    Evaluate    ' / '.join($CMS_LM_PLAN['problems'])
        Fail    ${codes} 는 LM_FTP_YN=Y 인데 PG_V2.cfg [ZONE] LM 업로드 설정(${CMS_LM_KEYS})에 문제가 있습니다 — ${detail}. PG.ZONE 의 LM 업로드가 실패해 STATUS 'F' 가 됩니다(tests/cms/PG_CONFIG.md)
    END
    ${mine}=    Cms.Cms Is My Address    ${CMS_LM_ADDR}    ${TOOL_HOST}
    IF    not ${mine}
        Log    [Suite] LM 주소 ${CMS_LM_ADDR} 는 이 도구가 아님 → LM 수신 서버를 띄우지 않고 그 서버에 접속해 확인한다    console=True
        ${checked}=    Cms.Cms Sc Remote Check    ${CMS_LM_FILE_PROTO}    ${CMS_LM_ADDR}    ${CMS_LM_PORT}
        ...    ${CMS_LM_USER}    ${CMS_LM_PATH}    label=LM
        Set Suite Variable    ${CMS_LM_MODE}    remote
        Set Suite Variable    ${CMS_LM_REAL_DIR}    ${CMS_LM_ADDR}:${CMS_LM_PATH}
        Log    [Suite] LM 서버 확인(remote) — ${checked}    console=True
        RETURN
    END
    ${problems}=    Create List
    ${file_port}=    Set Variable If    $CMS_FILE_PROTO == 'SFTP'    ${CMS_SFTP_PORT}    ${CMS_FTP_PORT}
    IF    int($CMS_LM_PORT) == int($file_port)
        Append To List    ${problems}    ${CMS_LM_PORT_KEY}=${CMS_LM_PORT} → CMSWEB 파일 서버(${CMS_FILE_PROTO} ${file_port})와 달라야 합니다
    END
    IF    $CMS_SC_SERVER is not None and int($CMS_LM_PORT) == int($CMS_SC_PORT)
        Append To List    ${problems}    ${CMS_LM_PORT_KEY}=${CMS_LM_PORT} → SC 수신 서버(${CMS_SC_FILE_PROTO} ${CMS_SC_PORT})와 달라야 합니다
    END
    IF    $problems
        ${detail}=    Evaluate    ' / '.join($problems)
        Fail    LM 수신 서버 전제가 맞지 않습니다 — ${detail} (tests/cms/PG_CONFIG.md)
    END
    IF    $CMS_LM_FILE_PROTO == 'SFTP'
        ${srv}=    Cms.Cms Sc Sftp Start    ${CMS_LM_PORT}    ${CMS_LM_HOST}    ${CMS_LM_USER}
        ...    ${CMS_LM_PATH}    ${CMS_LM_UPLOAD_DIR}    label=LM    port_key=${CMS_LM_PORT_KEY}
    ELSE
        ${srv}=    Cms.Cms Sc Ftp Start    ${CMS_LM_PORT}    ${CMS_LM_HOST}    ${CMS_LM_USER}
        ...    ${CMS_LM_PATH}    ${CMS_LM_UPLOAD_DIR}    ${CMS_LM_FTP_PASSIVE_PORTS}
        ...    label=LM    port_key=${CMS_LM_PORT_KEY}
    END
    ${real_dir}=    Evaluate    $srv.mounts[0][1]
    Set Suite Variable    ${CMS_LM_SERVER}    ${srv}
    Set Suite Variable    ${CMS_LM_REAL_DIR}    ${real_dir}
    Set Suite Variable    ${CMS_LM_MODE}    local
    Log    [Suite] LM 수신 ${CMS_LM_FILE_PROTO} 기동(LM 주소 ${CMS_LM_ADDR} 가 이 도구) → ${CMS_LM_HOST}:${CMS_LM_PORT} (계정 ${CMS_LM_USER}, ${CMS_LM_PATH} → ${real_dir})    console=True

Check CMS Session
    [Documentation]
    ...    Test Setup — 제어 채널이 살아 있어야 한다. 파일 서버 이력은 지우지 않는다 — NTI 세트의 TC 들이
    ...    앞 TC 에서 보낸 NTI 의 다운로드·업로드 이력을 이어서 판정하고, 판정은 모두 시험마다 다른 파일명으로 찾는다.
    IF    $CMS_CONN is None
        Fail    PG.CMS 제어 채널이 없습니다 — Suite Setup 이 실패했거나 앞 TC 가 복구하지 못했습니다.
    END

Restore CMS Session
    [Documentation]    TC 가 연결을 끊었다면(REG_NOK·타임아웃 시험) PG 재접속을 받아 원상태로 돌린다.
    Run Keyword If    $CMS_CONN is not None    Tcp.Client Close    ${CMS_CONN}
    Set Suite Variable    ${CMS_CONN}    ${NONE}
    Accept CMS Session

Close CMSWEB
    [Documentation]    Suite Teardown — 이번 실행 MSG_ID 로그(T_CMSWEB_ZONE 행은 남김) → PDB·제어 채널·SFTP 종료. 앞 단계가 실패해도 뒤 단계는 한다.
    Run Keyword And Ignore Error    Log CMS Zone Rows Kept
    Run Keyword And Ignore Error    Cleanup CMS FIN Files
    Run Keyword And Ignore Error    Cleanup CMS SC Files
    Run Keyword If    $CMS_DB_CONN is not None      CmsDb.Db Close    ${CMS_DB_CONN}
    Run Keyword If    $CMS_DB_CONN_2 is not None    CmsDb.Db Close    ${CMS_DB_CONN_2}
    Run Keyword If    $CMS_CONN is not None         Tcp.Client Close    ${CMS_CONN}
    Run Keyword If    $CMS_SRV_SOCK is not None     Tcp.Server Stop    ${CMS_SRV_SOCK}
    Cms.Cms Sftp Stop    ${CMS_SFTP_SERVER}
    Cms.Cms Sftp Stop    ${CMS_SC_SERVER}
    Cms.Cms Sftp Stop    ${CMS_LM_SERVER}

Log CMS Zone Rows Kept
    [Documentation]    T_CMSWEB_ZONE 행은 지우지 않는다 — 이번 실행 NTI 의 MSG_ID 만 로그로 남겨 행을 찾을 수 있게 한다.
    IF    not $CMS_MSG_IDS
        RETURN
    END
    ${sent}=    Get Length    ${CMS_MSG_IDS}
    ${ids}=    Evaluate    ', '.join($CMS_MSG_IDS)
    Log    [Suite] ${CMS_DB_TBL_ZONE} 행은 남깁니다 — 이번 실행 NTI ${sent}건 MSG_ID: ${ids}    console=True

Cleanup CMS FIN Files
    [Documentation]
    ...    sshd 모드: 이번 실행에서 보낸 NTI 의 FIN 접두사와 맞는 .FIN 만 실제 디렉터리에서 지운다
    ...    (${CMS_FIN_CLEANUP}). 못 지운 것은 로그만 남긴다. simulator 모드는 임시 디렉터리라 할 일이 없다.
    IF    not ${CMS_FIN_CLEANUP} or $CMS_FIN_MODE != 'sshd' or not $CMS_FIN_PREFIXES
        IF    not ${CMS_FIN_CLEANUP} and $CMS_FIN_MODE == 'sshd' and $CMS_FIN_PREFIXES    Log    [Suite] CMSWEB FIN 을 남깁니다 — ${CMS_REMOTE_DIR}    console=True
        RETURN
    END
    ${result}=    Cms.Cms Fin Ssh Cleanup    ${CMS_FIN_SSH_HOST}    ${CMS_FIN_SSH_PORT}    ${CMS_FIN_SSH_USER}
    ...    ${CMS_REMOTE_DIR}    ${CMS_FIN_PREFIXES}
    ${removed}=    Get Length    ${result}[removed]
    Log    [Suite] 종료 시 정리 — ${CMS_REMOTE_DIR} FIN ${removed}건 삭제 ${result}[removed]    console=True
    IF    $result['failed']
        Log    [Suite] FIN 정리 실패(수동 정리 필요) — ${result}[failed]    level=WARN
    END

Cleanup CMS SC Files
    [Documentation]
    ...    ${CMS_SC_CLEANUP} 일 때만 이번 실행의 SC 시험이 기대한 이름의 파일만 지운다(기본은 남긴다).
    ...    local 은 도구의 수신 디렉터리, remote 는 SC 서버의 SC_PATH 에서 지운다(판정=log 면 remote 는 접속하지 않는다).
    IF    not ${CMS_SC_CLEANUP} or not $CMS_SC_FILES or $CMS_SC_MODE not in ('local', 'remote') or ($CMS_SC_MODE == 'local' and $CMS_SC_SERVER is None) or ($CMS_SC_MODE == 'remote' and $CMS_SC_VERIFY_MODE == 'log')
        IF    $CMS_SC_FILES    Log    [Suite] SC 파일을 남깁니다 — ${CMS_SC_REAL_DIR} ${CMS_SC_FILES}    console=True
        RETURN
    END
    IF    $CMS_SC_MODE == 'remote'
        ${result}=    Cms.Cms Sc Remote Cleanup    ${CMS_SC_FILE_PROTO}    ${CMS_SC_PG_ADDR}    ${CMS_SC_PORT}
        ...    ${CMS_SC_SFTP_USER}    ${CMS_SC_PATH}    ${CMS_SC_FILES}
    ELSE
        ${result}=    Cms.Cms Sc Cleanup    ${CMS_SC_REAL_DIR}    ${CMS_SC_FILES}
    END
    ${removed}=    Get Length    ${result}[removed]
    Log    [Suite] 종료 시 정리 — ${CMS_SC_REAL_DIR} SC 파일 ${removed}건 삭제 ${result}[removed]    console=True
    IF    $result['failed']
        Log    [Suite] SC 파일 정리 실패(수동 정리 필요) — ${result}[failed]    level=WARN
    END

# ══════════════════════════════════════════════════════════════════
# 제어 채널 — REG / HBC / NTI / ANS
# ══════════════════════════════════════════════════════════════════

REG Should Carry PG Session Key
    [Documentation]    REG 의 sourceSessionKey 가 PG_V2.cfg [CMS] GROUP/KEY 와 같은지 본다.
    [Arguments]    ${reg}=${CMS_REG_MSG}
    Cms.Cms Session Key Should Be    ${reg}    ${CMS_PG_GROUP}    ${CMS_PG_KEY}

Reject PG Registration
    [Documentation]
    ...    REG_NOK 를 보내고 PG 가 연결을 닫는지 본다(CCMSWeb::Run — REG result 가 REG_OK 가 아니면 ClearSocket).
    ...    시작 전에 연결이 살아 있어야 한다 — 이미 닫혀 있으면 REG_NOK 를 시험하지 못한 것이므로 실패한다.
    Cms.Cms Should Be Connected    ${CMS_CONN}
    ${nok}=    Cms.Cms Reg Result    ${FALSE}
    ${sent}=    Cms.Cms Send    ${CMS_CONN}    REG    ${nok}
    Log    [CMS] → REG ${sent}
    ${elapsed}=    Cms.Cms Wait Closed    ${CMS_CONN}    ${CMS_RECV_TIMEOUT}
    Log    [CMS] PG.CMS 가 REG_NOK 후 ${elapsed}초 만에 연결을 닫았습니다    console=True

Send CMS HBC And Expect Reply
    [Documentation]    도구 → PG HBC, PG → 도구 HBC 응답을 받아 돌려준다.
    ${hbc}=    Cms.Cms Hbc
    ${sent}=    Cms.Cms Send    ${CMS_CONN}    HBC    ${hbc}
    Log    [CMS] → HBC ${sent}
    ${reply}=    Cms.Cms Expect    ${CMS_CONN}    HBC    ${CMS_RECV_TIMEOUT}
    Log    [CMS] ← HBC ${reply}[text]
    RETURN    ${reply}

HBC Reply Should Be Valid
    [Documentation]    HBC 응답 — sourceSessionKey=[GROUP,KEY], result=HBC_OK, dateTime 형식(규격 4.5.2).
    [Arguments]    ${reply}
    Cms.Cms Session Key Should Be    ${reply}    ${CMS_PG_GROUP}    ${CMS_PG_KEY}
    ${result}=    Cms.Cms Field    ${reply}    result
    Should Be Equal    ${result}    HBC_OK    msg=HBC result 기대=HBC_OK, 실제=${result}
    ${dt}=    Cms.Cms Field    ${reply}    dateTime
    Cms.Cms Date Time Should Be Valid    ${dt}

Send CMS NTI
    [Documentation]
    ...    시험 파일을 SFTP 서버에 만들고 NTI 를 보낸 뒤, PG 의 ANS 를 받아 검증한다 → 시험 정보(dict).
    ...    omit 에 필드 이름을 주면 그 필드를 뺀 NTI 를 보낸다(음성 시험). ANS 는 그래도 와야 한다
    ...    — PG 는 필드 검증 전에 ANS 를 보낸다.
    ...    ${CMS_DATA_DIR}/<serviceCode>.dat 실제 샘플 파일이 있으면 그 파일을 올리고 크기도 그 파일 크기를 쓴다.
    ...    없으면 ${CMS_FILE_BYTES} 바이트 시험 데이터를 만든다.
    ...    declared_offset 을 주면 파일명의 크기 자리 = 실제 크기 + offset(크기 불일치 시험).
    [Arguments]    ${service_code}=${CMS_SERVICE_CODE}    ${size}=${CMS_FILE_BYTES}
    ...            ${declared_size}=${EMPTY}    ${omit}=${EMPTY}    ${declared_offset}=${EMPTY}
    ${source}=    Cms.Cms Sample File    ${CMS_DATA_DIR}    ${service_code}
    ${case}=    Cms.Cms New Case    ${CMS_SFTP_SERVER}    ${CMS_REMOTE_DIR}    ${service_code}
    ...    ${CMS_PG_GROUP}    ${CMS_PG_KEY}    size=${size}    declared_size=${declared_size}
    ...    source=${source}    declared_offset=${declared_offset}
    ...    omit=${omit}    source_group=${CMS_SRC_GROUP}    source_key=${CMS_SRC_KEY}
    ...    id_group=${CMS_MSG_ID_GROUP}
    Append To List    ${CMS_FIN_PREFIXES}    ${case}[fin_prefix]
    Append To List    ${CMS_MSG_IDS}    ${case}[message_id]
    IF    $service_code in $CMS_SERVICE_CODES_SC or $service_code in $CMS_SERVICE_CODES_SC_Y
        Append To List    ${CMS_SC_FILES}    ${case}[sc_data]    ${case}[sc_fin]
    END
    ${sent}=    Cms.Cms Send    ${CMS_CONN}    NTI    ${case}[body]
    IF    $source
        Log    [CMS] 시험 파일 ${case}[file_name] = 샘플 ${source} (${case}[size] 바이트)
    ELSE
        Log    [CMS] 시험 파일 ${case}[file_name] = 생성 데이터 (${case}[size] 바이트, 샘플 없음)
    END
    Log    [CMS] → NTI ${sent}
    ${ans}=    Cms.Cms Expect    ${CMS_CONN}    ANS    ${CMS_RECV_TIMEOUT}
    Log    [CMS] ← ANS ${ans}[text]
    Cms.Cms Ans Should Match    ${ans}    ${case}    ${CMS_PG_GROUP}    ${CMS_PG_KEY}
    RETURN    ${case}

CMS Set NTI
    [Documentation]
    ...    NTI 세트(같은 서비스코드의 ANS / 다운로드·FIN / SC_FTP_YN TC)가 함께 쓰는 NTI → 시험 정보(dict).
    ...    이 서비스코드로 이미 보낸 세트 NTI 가 있으면 다시 보내지 않고 그것을 돌려준다 — 세트당 NTI 는 1번이다.
    ...    없으면(세트 첫 TC, 단독 실행, 첫 TC 가 ANS 에서 실패) 새로 보내고 저장한다.
    ...    먼저 서비스코드가 CMS 에 있는지 본다 — 없으면 NTI 를 보내지 않고 SKIP(Check CMS Service Code).
    [Arguments]    ${service_code}
    Check CMS Service Code    ${service_code}
    IF    $service_code in $CMS_SET_CASES
        ${case}=    Set Variable    ${CMS_SET_CASES}[${service_code}]
        Log    [CMS] ${service_code} 세트 NTI 재사용 — messageId ${case}[message_id], 파일 ${case}[file_name] (NTI 재송신 없음)    console=False
        RETURN    ${case}
    END
    ${case}=    Send CMS NTI    service_code=${service_code}
    Set To Dictionary    ${CMS_SET_CASES}    ${service_code}=${case}
    Log    [CMS] ${service_code} 세트 NTI 송신 — messageId ${case}[message_id], 파일 ${case}[file_name] (세트의 뒤 TC 가 이어서 판정)    console=False
    RETURN    ${case}

# ══════════════════════════════════════════════════════════════════
# 파일 채널 — SFTP GET(시뮬레이터) / FIN PUT(실제 sshd 또는 시뮬레이터)
# ══════════════════════════════════════════════════════════════════

PG Should Download File From CMSWEB
    [Documentation]    PG 가 NTI 의 파일을 파일 서버(${CMS_FILE_PROTO})에서 가져갔는지 본다.
    [Arguments]    ${case}
    Cms.Cms Sftp Wait Download    ${CMS_SFTP_SERVER}    ${case}[file_name]    ${CMS_FIN_TIMEOUT}

PG Should Upload FIN To CMSWEB
    [Documentation]
    ...    PG 가 `<serviceCode>_<dateTime>_<GROUP><KEY>_<시각>.FIN` 을 올렸는지 본다 → 파일명.
    ...    sshd 모드는 도구 호스트 실제 sshd 의 ${CMS_REMOTE_DIR} 를, simulator 모드는 시뮬레이터 업로드 이력을 본다.
    [Arguments]    ${case}
    IF    $CMS_FIN_MODE == 'sshd'
        ${fin}=    Cms.Cms Fin Ssh Wait    ${CMS_FIN_SSH_HOST}    ${CMS_FIN_SSH_PORT}    ${CMS_FIN_SSH_USER}
        ...    ${CMS_REMOTE_DIR}    ${case}[fin_prefix]    ${CMS_FIN_TIMEOUT}
    ELSE
        ${fin}=    Cms.Cms Sftp Wait Upload    ${CMS_SFTP_SERVER}    ${case}[fin_prefix]    ${CMS_FIN_TIMEOUT}
    END
    Log    [CMS] FIN 확인(${CMS_FIN_MODE}) — ${fin}[filename]
    Should Match Regexp    ${fin}[filename]    ^${case}[fin_prefix]\\d{14}\\.FIN$
    ...    msg=FIN 파일명 형식이 다릅니다: ${fin}[filename]
    Should Be Equal As Integers    ${fin}[size]    0    msg=FIN 파일은 빈 파일이어야 합니다: ${fin}[size]바이트
    RETURN    ${fin}[filename]

PG DCG FIN Should Match
    [Documentation]
    ...    DCG_FTP_YN 에 따라 PG 호스트(${PG_HOST})의 로컬 FIN 을 본다. Y 면 PG.CMS 가 CMSWEB 에 FIN 을 올린 직후
    ...    ${CMS_PG_LOCAL_DIR}/<YYYYMMDD>/<이름>.FIN(0바이트)을 만든다(CCMSWeb.cpp Make DCG FIN File, 141 로그 2026-12-09).
    ...    이름은 크기 자리를 뗀 .dat 의 .FIN(SC 로 올리는 FIN 과 같은 이름, ${case}[sc_fin])이다.
    ...    Y: ${CMS_FIN_TIMEOUT}초 안에 생겨야 하고 0바이트여야 한다. N: CMSWEB FIN 을 확인한 뒤 ${CMS_QUIET_WINDOW}초 동안 없어야 한다.
    ...    읽기는 ${PG_SSH_USER}/PG_PWD_SSH 로 find 만 한다. 계정이 없으면 Y 는 FAIL, N 은 경고 후 생략.
    [Arguments]    ${case}    ${zone}
    ${want}=    Set Variable    ${zone}[dcg_ftp_yn]
    IF    not $PG_SSH_USER
        IF    $want == 'Y'
            Fail    PG_SSH_USER 미설정 — DCG_FTP_YN=Y 의 로컬 FIN(${case}[sc_fin])을 PG 호스트에서 볼 수 없습니다
        END
        Log    [CMS] PG_SSH_USER 미설정 — DCG_FTP_YN=N "로컬 FIN 없음" 확인을 생략합니다    level=WARN
        RETURN
    END
    IF    $want == 'Y'
        ${got}=    Wait Until Keyword Succeeds    ${CMS_FIN_TIMEOUT}s    2s    PG Local DCG FIN Should Exist    ${case}
        ${sizes}=    Evaluate    [f['size'] for f in $got['files']]
        Should Be True    all(s == 0 for s in $sizes)    msg=DCG FIN 은 빈 파일이어야 합니다: ${got}[text]
        Log    [CMS] 로컬 DCG FIN 확인 (DCG_FTP_YN=Y) — ${got}[text]    console=False
    ELSE
        # DCG FIN 은 CMSWEB FIN 직후에 생긴다 — 그 뒤 관찰 시간 동안 주기적으로 조회해 한 번도 없어야 한다
        ${deadline}=    Evaluate    time.time() + float($CMS_QUIET_WINDOW)    modules=time
        WHILE    True
            ${got}=    PG Local DCG FIN Listing    ${case}
            IF    $got['found']
                Fail    DCG_FTP_YN=N 인데 PG 가 로컬 FIN 을 만들었습니다 — ${got}[text]
            END
            ${left}=    Evaluate    $deadline - time.time()    modules=time
            IF    $left <= 0    BREAK
            Sleep    ${{min(2.0, max($left, 0.1))}}s
        END
        Log    [CMS] 로컬 DCG FIN 없음 확인 (DCG_FTP_YN=N) — ${case}[sc_fin]    console=False
    END

PG Local DCG FIN Should Exist
    [Documentation]    한 번 조회해 로컬 DCG FIN 이 있으면 그 결과를 돌려준다. 재시도는 호출부가 한다.
    [Arguments]    ${case}
    ${got}=    PG Local DCG FIN Listing    ${case}
    IF    not $got['found']
        Fail    DCG_FTP_YN=Y 인데 로컬 FIN 이 아직 없습니다 — ${CMS_PG_LOCAL_DIR}/*/${case}[sc_fin]
    END
    RETURN    ${got}

PG Local DCG FIN Listing
    [Documentation]    PG 호스트의 ${CMS_PG_LOCAL_DIR} 아래(날짜 디렉터리까지)에서 이 시험의 로컬 FIN 을 찾는다 → Cms Dcg Fin Verdict.
    [Arguments]    ${case}
    ${cmd}=    Set Variable    find ${CMS_PG_LOCAL_DIR} -maxdepth 2 -name '${case}[sc_fin]' -printf '%p %s\\n' 2>/dev/null; true
    ${text}=    Ssh.Run Remote Command    ${PG_HOST}    ${PG_SSH_USER}    ${cmd}    key_file=${PG_SSH_KEY_FILE}
    ${got}=    Cms.Cms Dcg Fin Verdict    ${text}    ${case}[sc_fin]
    RETURN    ${got}

PG Should Upload File And FIN To SC
    [Documentation]
    ...    SC_FTP_YN=Y — PG 가 받은 파일(이름 바뀐 .dat, 크기 그대로)과 빈 .FIN 을 SC 로(${CMS_SC_FILE_PROTO}) 올려
    ...    두 파일이 생겼는지 본다(CCMSWeb::RunSFtpSC / RunFtpSC). 판정 방식은 ${CMS_SC_VERIFY}:
    ...    file — local 은 도구의 수신 디렉터리(${CMS_SC_UPLOAD_DIR}), remote 는 [SC] SC_PRIIP 서버의 SC_PATH 에 접속해 본다.
    ...    log — PG 호스트의 ${CMS_LOG} 에서 두 파일의 Put 줄을 본다(SC 서버가 파일을 바로 치우는 환경용, 크기는 못 본다).
    [Arguments]    ${case}
    IF    $CMS_SC_PROBLEM
        Fail    SC 쪽이 준비되지 않아 SC 업로드를 볼 수 없습니다 — ${CMS_SC_PROBLEM}
    END
    IF    $CMS_SC_VERIFY_MODE == 'log'
        ${got}=    PG CMS Log Should Show SC Upload    ${case}
        Log    [CMS] SC 업로드 확인(PG 로그) — ${got}[reason]    console=True
        Log    [CMS] PG 로그 줄 — ${got}[lines]
        RETURN    ${got}
    END
    IF    $CMS_SC_MODE == 'remote'
        ${got}=    Cms.Cms Sc Remote Wait Uploads    ${CMS_SC_FILE_PROTO}    ${CMS_SC_PG_ADDR}    ${CMS_SC_PORT}
        ...    ${CMS_SC_SFTP_USER}    ${CMS_SC_PATH}    ${case}    ${CMS_SC_TIMEOUT}
    ELSE
        ${got}=    Cms.Cms Sc Wait Uploads    ${CMS_SC_SERVER}    ${case}    ${CMS_SC_REAL_DIR}    ${CMS_SC_TIMEOUT}
    END
    Log    [CMS] SC 수신 — ${got}[data][path] (${got}[data][size]바이트), ${got}[fin][path]    console=True
    RETURN    ${got}

PG Should Not Upload To SC
    [Documentation]
    ...    SC_FTP_YN=N — ${CMS_QUIET_WINDOW}초 동안 이 시험의 데이터 파일·.FIN 이 SC(${CMS_SC_FILE_PROTO})로
    ...    올라오지 않는지 본다(음성 판정). local 은 도구의 SC 수신 서버 이력, remote 는 SC 서버의 SC_PATH 를 본다.
    ...    SC 쪽을 볼 수 없으면(SC_PRIIP 없음·SC 서버 접속 실패 등) 이 확인만 경고로 남기고 생략한다 —
    ...    이 TC 의 본 판정(T_CMSWEB_ZONE)은 SC 쪽과 무관하다. ${CMS_SC_VERIFY}=log 면 같은 시간 동안
    ...    PG 로그(${CMS_LOG})에 이 시험 파일의 업로드 줄이 생기지 않는지 본다.
    [Arguments]    ${case}
    IF    $CMS_SC_PROBLEM
        Log    [CMS] SC 쪽을 볼 수 없어 "SC 업로드 없음" 확인을 생략합니다 — ${CMS_SC_PROBLEM}    level=WARN
        RETURN
    END
    IF    $CMS_SC_VERIFY_MODE == 'log'
        ${deadline}=    Evaluate    time.time() + float($CMS_QUIET_WINDOW)    modules=time
        WHILE    True
            ${text}=    PG CMS Log SC Upload Lines    ${case}
            Cms.Cms Sc Upload Log Should Be Quiet    ${text}    ${case}
            ${left}=    Evaluate    $deadline - time.time()    modules=time
            IF    $left <= 0    BREAK
            Sleep    ${{min(2.0, max($left, 0.1))}}s
        END
        Log    [CMS] SC 업로드 없음 확인(PG 로그, ${CMS_QUIET_WINDOW}초) — ${case}[sc_data] / ${case}[sc_fin]
        RETURN
    END
    IF    $CMS_SC_MODE == 'remote'
        Cms.Cms Sc Remote Should Stay Quiet    ${CMS_SC_FILE_PROTO}    ${CMS_SC_PG_ADDR}    ${CMS_SC_PORT}
        ...    ${CMS_SC_SFTP_USER}    ${CMS_SC_PATH}    ${case}    ${CMS_QUIET_WINDOW}
    ELSE IF    $CMS_SC_SERVER is not None
        Cms.Cms Sc Should Stay Quiet    ${CMS_SC_SERVER}    ${case}    ${CMS_QUIET_WINDOW}
    ELSE
        Fail    SC 수신 쪽이 준비되지 않아 SC 업로드 여부를 볼 수 없습니다(Start CMS Upload Server 확인)
    END
    Log    [CMS] SC 업로드 없음 확인 (${CMS_QUIET_WINDOW}초) — ${case}[sc_data] / ${case}[sc_fin]

PG CMS Log Should Show SC Upload
    [Documentation]
    ...    ${CMS_SC_TIMEOUT}초 동안 PG.CMS201 로그를 2초마다 읽어 이 시험의 SC 업로드를 판정한다(Cms Sc Upload Log Verdict).
    ...    UPLOADED → 결과를 돌려준다. FAILED(PG 가 이 파일의 실패 줄을 남김) → 바로 FAIL. 끝까지 NOT_FOUND → FAIL.
    [Arguments]    ${case}
    ${deadline}=    Evaluate    time.time() + float($CMS_SC_TIMEOUT)    modules=time
    WHILE    True
        ${text}=    PG CMS Log SC Upload Lines    ${case}
        ${got}=    Cms.Cms Sc Upload Log Verdict    ${text}    ${case}
        IF    $got['verdict'] == 'UPLOADED'    RETURN    ${got}
        IF    $got['verdict'] == 'FAILED'
            Fail    ${got}[reason] (로그 ${PG_HOST}:${CMS_LOG})
        END
        ${left}=    Evaluate    $deadline - time.time()    modules=time
        IF    $left <= 0
            Fail    ${CMS_SC_TIMEOUT}초 안에 ${got}[reason] (로그 ${PG_HOST}:${CMS_LOG} — 경로·로그 회전·PG_SSH_USER 확인)
        END
        Sleep    ${{min(2.0, max($left, 0.1))}}s
    END

PG CMS Log SC Upload Lines
    [Documentation]    PG 호스트의 ${CMS_LOG} 에서 이 시험의 SC 파일명 줄과 파일명 없는 최근 SC 업로드 실패 줄을 읽는다.
    [Arguments]    ${case}
    ${cmd}=    Cms.Cms Sc Upload Log Command    ${case}    ${CMS_LOG}
    ${text}=    Ssh.Run Remote Command    ${PG_HOST}    ${PG_SSH_USER}    ${cmd}    key_file=${PG_SSH_KEY_FILE}
    RETURN    ${text}

Skip Unless ZONE Picks Row
    [Documentation]
    ...    PG.ZONE 이 이 코드의 행을 처리하는 경우에만 진행한다 — SC_FTP_YN=Y 면 PG.CMS 가 행을 넣지 않고,
    ...    NOTI_YN=N 이면 'F'/'Err ZoneCode' 로 넣어 ZONE 이 집지 않는다(ZONE 은 STATUS 'C' 만 집는다).
    [Arguments]    ${zone}
    Skip If    $zone['sc_ftp_yn'] == 'Y'    ${zone}[text] — SC_FTP_YN=Y 라 T_CMSWEB_ZONE 행이 없어 ZONE 판정은 SKIP
    Skip If    $zone['noti_yn'] == 'N'    ${zone}[text] — NOTI_YN=N 이라 PG.CMS 가 'F' 로 넣어 ZONE 이 처리하지 않으므로 SKIP

Skip Unless ZONE Loads Cells
    [Documentation]
    ...    PG.ZONE 이 이 코드의 파일을 T_ZONE_CELL 에 적재하는 경우에만 진행한다(CZone::zoneDataParsing).
    ...    먼저 ZONE 이 행을 집는지 본다(Skip Unless ZONE Picks Row). ZONE_CODE 가 ${CMS_ZONECODE_BAROD}(BARO-D)면
    ...    파싱 없이 UPM Noti·LM 업로드만 하므로 적재하지 않는다. 지하철(ZN100001)은 전용 분기로 적재하고,
    ...    기대 셀 계산(Cms Zone Cells Expected)이 ZONE_CODE 로 그 규칙을 고른다.
    [Arguments]    ${zone}
    Skip Unless ZONE Picks Row    ${zone}
    Skip If    $zone['zone_code'] == $CMS_ZONECODE_BAROD
    ...    ${zone}[text] — ZONE_CODE ${CMS_ZONECODE_BAROD} 는 BARO-D 라 PG.ZONE 이 셀을 적재하지 않으므로 SKIP

ZONE Should Finish CMSWEB Zone Row
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 T_CMSWEB_ZONE 행을 처리해 STATUS 를 'E'(정상)로 바꿨는지 본다. 'C'(미처리)·'R'(처리 중)
    ...    이면 ${CMS_ZONE_WAIT}초까지 다시 본다. 'F' 면 원인 후보와 함께 FAIL — LM 업로드 실패, 로컬 파일 열기 실패,
    ...    ZONE 이 기동 때 읽은 T_ZONE_LIST 에 이 코드가 없음(코드 추가 뒤 ZONE 재기동 필요).
    [Arguments]    ${case}
    Ensure CMS DB Connection
    ${row}=    Wait Until Keyword Succeeds    ${CMS_ZONE_WAIT}s    ${CMS_DB_WAIT_INTERVAL}
    ...    CMSWEB Zone Row Should Leave ZONE Pending    ${case}
    Log    [CMS] ZONE 처리 결과 — STATUS=${row}[STATUS] REASON=${row}[REASON] IN_CNT=${row}[IN_CNT] DEL_CNT=${row}[DEL_CNT] MAIN_CNT=${row}[MAIN_CNT]    console=False
    IF    $row['STATUS'] == $CMS_STATUS_FAILED
        ${lm}=    Set Variable If    $CMS_LM_PROBLEM    (LM 수신 준비 실패: ${CMS_LM_PROBLEM})    ${EMPTY}
        Fail    PG.ZONE 처리 실패(STATUS=F) — 원인 후보: LM 업로드 실패(LM_FTP_YN=Y, PG_V2.cfg [ZONE] LM 주소·계정)${lm}, 로컬 파일 열기 실패, ZONE 기동 때 읽은 T_ZONE_LIST 에 코드 없음(ZONE 재기동). ZONE 로그를 확인하십시오. 행 ${row}
    END
    Should Be Equal    ${row}[STATUS]    ${CMS_STATUS_END}    msg=ZONE 처리 결과 STATUS 기대=${CMS_STATUS_END} 실제=${row}[STATUS] / 행 ${row}
    Should Be Equal    ${row}[REASON]    ${CMS_REASON_OK}    msg=ZONE 처리 결과 REASON 기대=${CMS_REASON_OK} 실제=${row}[REASON]
    RETURN    ${row}

ZONE Should Load Zone Cells
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 파일을 T_ZONE_CELL 에 적재했는지 본다(ZN100004 는 BARO-D 경로라 적재하지 않는다).
    ...    기대 행은 보낸 샘플 파일을 PG 와 같은 규칙(ZONE_CODE 로 지하철·일반 존 분기를 고른다)으로 읽어 만든다
    ...    (Cms Zone Cells Expected) — LOCATION_ID·CUID·BTS_NAME·
    ...    RAT_TYPE, STATUS 'I'(처음 적재) 또는 'M'(이미 있던 셀 — 중복 키면 UPDATE 로 'M', DATE 갱신).
    ...    행의 DATE 가 T_CMSWEB_ZONE.DATE 와 같은 것만 본다. 같은 셀을 2분 안에 다시 적재하면 PG 가 DATE 를
    ...    옮기지 않아(UpdateZoneCellInfo 의 2분 조건) 그 셀이 빠져 보인다.
    ...    PG.ZONE 은 STATUS 'R' 로 바꾼 뒤 한 줄씩 INSERT 하고 끝나면 'E'/'F' 로 바꾼다 — 적재 중에 보면 일부만 보이므로
    ...    T_CMSWEB_ZONE 행이 C/R 을 벗어날 때까지(${CMS_ZONE_WAIT}초) 기다린 뒤 한 번 조회한다.
    [Arguments]    ${case}    ${zone}
    IF    not $case['source']
        Fail    ${case}[service_code] 의 샘플 파일(${CMS_DATA_DIR}/${case}[service_code].dat)이 없어 기대 셀을 만들 수 없습니다
    END
    ${file_type}=    Set Variable    RU
    ${expected}=    Cms.Cms Zone Cells Expected    ${case}[source]    ${file_type}    ${zone}[zone_code]
    Wait For ZONE To Finish Row    ${case}
    ${key}=    Cms.Cms Zone Lookup Code    ${case}[service_code]
    ${rows}=    Zone Rows Should Exist    ${CMS_DB_SQL_ZONE_CELL}    T_ZONE_CELL    ${zone}[zone_code]    ${file_type}    ${case}[message_id]    ${key}
    Cms.Cms Zone Cells Should Match    ${rows}    ${expected}
    ...    label=T_ZONE_CELL(ZONE_CODE=${zone}[zone_code], MSG_ID=${case}[message_id])
    ${n}=    Get Length    ${rows}
    ${states}=    Evaluate    ', '.join('%s=%s' % (r['LOCATION_ID'].strip(), r['STATUS']) for r in $rows)
    Log    [CMS] T_ZONE_CELL 적재 확인 — ${zone}[zone_code] ${n}건 (I 신규 / M 유지) ${states}    console=False

ZONE Should Insert PCF Noti Row
    [Documentation]
    ...    PG.ZONE 이 셀 적재 뒤 T_ZONE_PCF_NOTI 에 넣는 행 1건을 본다(CZoneGDB::InsertPcfNoti) — ZONE_CODE,
    ...    RAT_TYPE 'L'(FILE_TYPE 'SA' 면 'S'), TABLE_INFO 'T_ZONE_CELL'. T_CMSWEB_ZONE 행이 C/R 을 벗어날 때까지
    ...    (${CMS_ZONE_WAIT}초) 기다린 뒤 한 번 조회한다.
    [Arguments]    ${case}    ${zone}
    Wait For ZONE To Finish Row    ${case}
    ${key}=    Cms.Cms Zone Lookup Code    ${case}[service_code]
    ${rows}=    Zone Rows Should Exist    ${CMS_DB_SQL_PCF_NOTI}    T_ZONE_PCF_NOTI    ${zone}[zone_code]    ${case}[message_id]    ${key}
    ${row}=    Cms.Cms Pcf Noti Row Should Match    ${rows}    ${zone}[zone_code]    RU
    ...    label=T_ZONE_PCF_NOTI(ZONE_CODE=${zone}[zone_code], MSG_ID=${case}[message_id])
    Log    [CMS] T_ZONE_PCF_NOTI 확인 — ${row}    console=False

ZONE Should Log PCF Noti Send
    [Documentation]
    ...    (옛 TC-024 — TC 는 삭제, 키워드만 남김) PG.ZONE 이 이 행을 처리하며 PCF Noti 송신을 호출했는지 ZONE 로그로 본다(CZone::sendNoti).
    ...    NOTI_YN=Y 면 새 Noti(CZoneNotiNew 'Z' V2000/V1000, RBUS)와 옛 Noti(CZoneNoti 'Z' V3850)를 보내고
    ...    Send() 반환값을 보지 않은 채 STATUS 'E' 로 간다 — 그래서 DB(STATUS·T_NOTI_STAT)로는 판정할 수 없고,
    ...    판정하는 것도 "송신 호출"까지다(PCF 수신은 RBUS 라 도구가 받을 수 없다).
    ...    행 처리가 끝나기를 기다린 뒤 ${PG_HOST} 의 ${CMS_ZONE_LOG} 에서 MSG_ID·DATE 줄만 grep 한다.
    ...    SKIP: ${CMS_ZONE_LOG} 비어 있음 / ${PG_SSH_USER} 비어 있음 / 로그가 DEBUG 레벨 아님.
    ...    FAIL: 로그에 이 MSG_ID 가 없음(경로·회전) / 송신 줄(새·옛 Noti) 중 하나라도 없음.
    [Arguments]    ${case}
    Skip If    not $CMS_ZONE_LOG    ZONE 로그 경로(CMS_ZONE_LOG) 미설정 — PG.ZONE 로그 경로(dev: /LOG/RT/SESSION.G_ZONE201.01.*)를 config/env/<env>.py 에 채우면 판정한다
    Skip If    not $PG_SSH_USER    PG_SSH_USER 미설정 — ZONE 로그를 SSH 로 읽을 수 없다
    ${row}=    Wait For ZONE To Finish Row    ${case}
    ${date}=    Set Variable    ${row}[DATE]
    ${date}=    Evaluate    str($date).strip()
    ${cmd}=    Set Variable    grep -a -h -F -e '${case}[message_id]' -e '## Z ${date}' ${CMS_ZONE_LOG} 2>/dev/null; true
    ${text}=    Ssh.Run Remote Command    ${PG_HOST}    ${PG_SSH_USER}    ${cmd}    key_file=${PG_SSH_KEY_FILE}
    ${got}=    Cms.Cms Zone Noti Log Verdict    ${text}    ${case}[message_id]    ${date}
    Skip If    $got['verdict'] == 'NO_DEBUG'    ZONE 로그가 DEBUG 레벨이 아니어서 PCF Noti 송신 줄(## Z ${date})이 남지 않는다 — 로그 레벨을 DEBUG 로 올리면 판정한다
    Cms.Cms Zone Noti Log Should Be Sent    ${text}    ${case}[message_id]    ${date}
    Log    [CMS] PCF Noti 송신 호출 확인 — DATE ${date}: ${got}[lines]    console=False

Wait For ZONE To Finish Row
    [Documentation]
    ...    PG.ZONE 이 이 NTI 의 T_CMSWEB_ZONE 행 처리를 끝낼 때까지(STATUS 가 C/R 을 벗어날 때까지) ${CMS_ZONE_WAIT}초 기다린다
    ...    → 그 행. 'F' 여도 돌려준다(셀 적재 뒤 LM 업로드에서 실패할 수 있다 — 결과 판정은 STATUS TC 가 한다).
    [Arguments]    ${case}
    Ensure CMS DB Connection
    ${row}=    Wait Until Keyword Succeeds    ${CMS_ZONE_WAIT}s    ${CMS_DB_WAIT_INTERVAL}
    ...    CMSWEB Zone Row Should Leave ZONE Pending    ${case}
    Log    [CMS] PG.ZONE 처리 끝 — STATUS=${row}[STATUS] IN_CNT=${row}[IN_CNT] DEL_CNT=${row}[DEL_CNT] MAIN_CNT=${row}[MAIN_CNT]
    RETURN    ${row}

Zone Rows Should Exist
    [Documentation]    PG.ZONE 처리가 끝난 뒤 한 번 조회해 행이 있으면 돌려준다. 없으면 원인 후보를 붙여 실패한다.
    [Arguments]    ${sql}    ${table}    @{params}
    ${rows}=    CmsDb.Db Rows    ${CMS_DB_CONN}    ${sql}    @{params}
    IF    not $rows
        Fail    PG.ZONE 처리가 끝났는데 ${table} 행이 없습니다(${params}) — ZONE 기동 때 읽은 T_ZONE_LIST 에 코드 없음(재기동), BARO-D 존 코드(ZN100004), 파일 형식(RU, 줄 끝 LF)을 확인하십시오
    END
    RETURN    ${rows}

CMSWEB Zone Row Should Leave ZONE Pending
    [Documentation]    한 번 조회해 STATUS 가 C/R 이 아니면 그 행을 돌려준다. 재시도는 호출부가 한다.
    [Arguments]    ${case}
    ${key}=    Cms.Cms Zone Lookup Code    ${case}[service_code]
    ${rows}=    CmsDb.Db Rows    ${CMS_DB_CONN}    ${CMS_DB_SQL_ZONE_BY_MSG}    ${case}[message_id]    ${key}
    IF    not $rows
        Fail    ${CMS_DB_TBL_ZONE}(MSG_ID=${case}[message_id]) 행이 없습니다 — PG.CMS 가 넣지 않았습니다
    END
    ${row}=    Set Variable    ${rows}[0]
    IF    $row['STATUS'] in $CMS_STATUS_ZONE_PENDING
        Fail    PG.ZONE 이 아직 처리하지 않았습니다(STATUS=${row}[STATUS]) — ZONE 프로세스 기동, PACKAGE_ID, 30분 안의 행만 집는 조건을 확인하십시오. 행 ${row}
    END
    RETURN    ${row}

PG Should Not Download File From CMSWEB
    [Documentation]    ${CMS_QUIET_WINDOW}초 동안 PG 가 이 파일을 가져가지 않는지 본다(음성 판정).
    [Arguments]    ${case}
    Cms.Cms Sftp Should Stay Quiet    ${CMS_SFTP_SERVER}    ${case}[file_name]    ${CMS_QUIET_WINDOW}    kind=download

PG Should Not Upload FIN To CMSWEB
    [Documentation]    ${CMS_QUIET_WINDOW}초 동안 이 NTI 에 대한 FIN 이 올라오지 않는지 본다(음성 판정, ${CMS_FIN_MODE} 모드).
    [Arguments]    ${case}
    IF    $CMS_FIN_MODE == 'sshd'
        Cms.Cms Fin Ssh Should Stay Quiet    ${CMS_FIN_SSH_HOST}    ${CMS_FIN_SSH_PORT}    ${CMS_FIN_SSH_USER}
        ...    ${CMS_REMOTE_DIR}    ${case}[fin_prefix]    ${CMS_QUIET_WINDOW}
    ELSE
        Cms.Cms Sftp Should Stay Quiet    ${CMS_SFTP_SERVER}    ${case}[fin_prefix]    ${CMS_QUIET_WINDOW}    kind=upload
    END

# ══════════════════════════════════════════════════════════════════
# PDB — T_CMSWEB_ZONE
# ══════════════════════════════════════════════════════════════════

Verify CMSWEB Zone Row In PDB
    [Documentation]
    ...    MSG_ID + SERVICE_CODE 로 T_CMSWEB_ZONE 행을 찾아 STATUS/REASON 등을 본다. PG 가 넣기까지 시간이 걸려
    ...    ${CMS_DB_WAIT} 동안 다시 본다. 두 번째 DB 가 있으면 그쪽도 같은 판정을 한다
    ...    (PG 는 ALTIBASE_USE=Y 면 두 DB 모두에 넣는다).
    [Arguments]    ${case}    ${status}    ${reason}    ${file_name}=${NONE}    ${file_size}=${NONE}
    ...            ${zone_code}=${NONE}    ${service_code}=${NONE}
    Ensure CMS DB Connection
    Wait Until Keyword Succeeds    ${CMS_DB_WAIT}    ${CMS_DB_WAIT_INTERVAL}
    ...    CMSWEB Zone Row Should Match    ${CMS_DB_CONN}    DB1    ${case}    ${status}    ${reason}
    ...    ${file_name}    ${file_size}    ${zone_code}    ${service_code}
    IF    $CMS_DB_CONN_2 is not None
        Wait Until Keyword Succeeds    ${CMS_DB_WAIT}    ${CMS_DB_WAIT_INTERVAL}
        ...    CMSWEB Zone Row Should Match    ${CMS_DB_CONN_2}    DB2    ${case}    ${status}    ${reason}
        ...    ${file_name}    ${file_size}    ${zone_code}    ${service_code}
    END

PG Should Not Record CMSWEB Zone Row
    [Documentation]
    ...    SC_FTP_YN=Y — PG.CMS 는 SC 로 올린 뒤 setData 없이 끝나므로(CCMSWeb::Run) 이 NTI 의 T_CMSWEB_ZONE 행이 없어야 한다.
    ...    SC 업로드(파일·FIN)를 확인한 뒤 부르면 PG.CMS 의 처리가 끝난 뒤라 한 번만 본다. MSG_ID 만으로 찾아
    ...    서비스코드와 관계없이 행이 0건이어야 한다. 두 번째 DB 가 있으면 그쪽도 본다.
    [Arguments]    ${case}
    Ensure CMS DB Connection
    ${dbs}=    Create Dictionary    DB1=${CMS_DB_CONN}
    IF    $CMS_DB_CONN_2 is not None    Set To Dictionary    ${dbs}    DB2=${CMS_DB_CONN_2}
    FOR    ${db}    ${conn}    IN    &{dbs}
        ${rows}=    CmsDb.Db Rows    ${conn}    ${CMS_DB_SQL_ZONE_ANY_BY_MSG}    ${case}[message_id]
        Length Should Be    ${rows}    0
        ...    msg=${db} ${CMS_DB_TBL_ZONE}(MSG_ID=${case}[message_id]) — SC_FTP_YN=Y 인데 PG.CMS 가 행을 넣었습니다 ${rows}
    END
    Log    [CMS] ${CMS_DB_TBL_ZONE}(MSG_ID=${case}[message_id]) 행 없음 확인 (SC_FTP_YN=Y)

PG Should Record Band Style Copy
    [Documentation]
    ...    ZONE_CODE ${CMS_BAND_STYLE_FROM_ZONE}(CAMPUS) 행을 넣은 PG.CMS 가 같은 MSG_ID 로 ${CMS_BAND_STYLE_SERVICE_CODE}
    ...    (${CMS_BAND_STYLE_ZONE_CODE}) 행을 하나 더 넣었는지 본다(CCMSWeb::setData) — FILENAME 은 처리 시각으로 만든
    ...    TRAP_CMS_ZONE_BAND_STYLE_<YYYYMMDDhhmmss>.dat(원본 파일을 가리키는 심볼릭 링크), FILE_TYPE·REASON·FILESIZE·DATE 는
    ...    원래 행과 같다. STATUS 는 PG.ZONE 이 곧 바꾸므로 보지 않는다. ZONE_CODE 가 ${CMS_BAND_STYLE_FROM_ZONE} 가 아니면 아무것도 하지 않는다.
    [Arguments]    ${case}    ${zone}
    IF    $zone['zone_code'] != $CMS_BAND_STYLE_FROM_ZONE    RETURN
    Ensure CMS DB Connection
    ${key}=    Cms.Cms Zone Lookup Code    ${case}[service_code]
    ${orig}=    CmsDb.Db Rows    ${CMS_DB_CONN}    ${CMS_DB_SQL_ZONE_BY_MSG}    ${case}[message_id]    ${key}
    ${rows}=    Wait Until Keyword Succeeds    ${CMS_DB_WAIT}    ${CMS_DB_WAIT_INTERVAL}
    ...    CmsDb.Db Rows    ${CMS_DB_CONN}    ${CMS_DB_SQL_ZONE_BY_MSG}    ${case}[message_id]    ${CMS_BAND_STYLE_SERVICE_CODE}
    ${label}=    Set Variable    ${CMS_DB_TBL_ZONE}(MSG_ID=${case}[message_id], SERVICE_CODE=${CMS_BAND_STYLE_SERVICE_CODE})
    Length Should Be    ${rows}    1    msg=${label} 행이 1건이어야 합니다 — PG.CMS 의 BAND_STYLE 복제 행 ${rows}
    Length Should Be    ${orig}    1    msg=${CMS_DB_TBL_ZONE}(MSG_ID=${case}[message_id], SERVICE_CODE=${key}) 행이 1건이어야 합니다 ${orig}
    ${row}=    Set Variable    ${rows}[0]
    ${src}=    Set Variable    ${orig}[0]
    Should Be Equal    ${row}[ZONE_CODE]    ${CMS_BAND_STYLE_ZONE_CODE}    msg=${label} ZONE_CODE
    Should Match Regexp    ${row}[FILENAME]    ${CMS_BAND_STYLE_FILE_RE}    msg=${label} FILENAME 이 TRAP_CMS_ZONE_BAND_STYLE_<시각>.dat 형식이 아닙니다
    FOR    ${col}    IN    FILE_TYPE    REASON    FILESIZE    DATE
        Should Be Equal    ${row}[${col}]    ${src}[${col}]    msg=${label} ${col} 가 원래 행과 다릅니다 — 원래 ${src}
    END
    Log    [CMS] BAND_STYLE 복제 행 확인 — ${row}    console=False

CMSWEB Zone Row Should Match
    [Documentation]    한 DB 에서 한 번 조회해 판정한다. 재시도는 호출부가 한다.
    [Arguments]    ${conn}    ${db}    ${case}    ${status}    ${reason}    ${file_name}
    ...            ${file_size}    ${zone_code}    ${service_code}
    ${key}=    Cms.Cms Zone Lookup Code    ${case}[service_code]
    ${rows}=    CmsDb.Db Rows    ${conn}    ${CMS_DB_SQL_ZONE_BY_MSG}    ${case}[message_id]    ${key}
    Cms.Cms Zone Row Should Match    ${rows}    ${status}    ${reason}    ${file_name}    ${file_size}
    ...    ${zone_code}    ${service_code}    label=${CMS_DB_TBL_ZONE}(${db}, MSG_ID=${case}[message_id])
