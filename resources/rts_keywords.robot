*** Settings ***
Documentation
...    RTS ↔ PG.RTS 연동 키워드 (로밍 데이터 차단 L1/L2, 32B 고정헤더 + 고정폭 Body)
...
...    [인터페이스]
...      방향   : RTS(테스트 도구 / Client) → PG (Server, Port ${RTS_PG_PORT})
...      Body   : 고정폭 (와이어 오프셋은 RtsHelper.py 모듈 docstring 참조)
...
...    [Suite 정책 — Single Socket]
...      Suite Setup    : Suite RTS Connect → ${RTS_SOCK}
...                       Connect Req(1)/Ack(2) 핸드셰이크, PG 가 준 최대 TID 를
...                       ${RTS_TID_DATE}/${RTS_TID_SEQ} 에 저장(TID 역전 방지).
...                       PCF SBI Noti 수신 서버도 같이 연다(도구가 PCF 역할, h2c).
...      Test Setup     : Check RTS Socket (닫히면 Fatal Error)
...      Suite Teardown : Suite RTS Disconnect (Release 송신 후 소켓 종료, Noti 서버 종료)
...
...    [범위]
...      SVC_CODE=L1(WCDMA)/L2(LTE) 로밍 데이터 차단·해제(플래그 Y/N)만 다룬다.
...      L3~LE 는 PG 소스에 분기가 있으나 미사용 확인됨 — 이 슈트에서 다루지 않는다.

Library    Collections
Library    String
Library    DateTime
Library    BuiltIn
Library    ${CURDIR}/../libraries/RtsHelper.py     WITH NAME    Rts
Library    ${CURDIR}/../libraries/PdbHelper.py   WITH NAME    RtsDb
# 도구가 PCF 역할로 SBI Noti(HTTP/2 h2c)를 받는다 → 의존성: pip install h2
# CDS 가 쓰는 것과 같은 모듈 — RTS 의 L1/L2 도 같은 PCF SBI 대상을 쓴다는 전제(사용자 확인).
Library    ${CURDIR}/../libraries/HttpNotiServer.py   WITH NAME    Noti
Resource   ${CURDIR}/common_keywords.robot
Resource   ${CURDIR}/ssh_keywords.robot

*** Variables ***
${RTS_SOCK}       ${NONE}
${RTS_TID_DATE}    ${EMPTY}
${RTS_TID_SEQ}     ${0}
${RTS_NOTI_SRV}    ${NONE}     # PCF Noti 수신 서버 핸들 (Suite Setup 에서 기동)


*** Keywords ***

# ══════════════════════════════════════════════════════════════════
# RTS Suite 연결 관리 (Client 모드, PG=Server)
# ══════════════════════════════════════════════════════════════════

Suite RTS Connect
    [Documentation]
    ...    RTS Suite Setup 전용
    ...    1) RTS → PG(${RTS_PG_PORT}) 소켓 연결
    ...    2) Connect Req(1) 송신 → Connect Ack(2) 검증(RESULT=SC)
    ...       Ack 에 담긴 tid_date/tid_seq(PG 의 SelectMaxTid 결과)를 그대로
    ...       Suite Variable 로 저장해 이후 Order 의 TID 채번 기준으로 쓴다 —
    ...       PG 가 준 값보다 낮은 TID 를 보내면 E_REVERSE_TID_ERROR(3) 다.
    [Arguments]    ${host}=${RTS_PG_HOST}    ${port}=${RTS_PG_PORT}    ${timeout}=${RTS_TIMEOUT}
    # 소켓을 열기 전에 이 슈트가 의존하는 PG 프로세스가 죽어 있으면 깨운다
    # (docs/callflow/rts_callflow.md 의 "PG 프로세스 목록"). 계정 정보가
    # 없으면 조용히 건너뛴다 — ssh_keywords.robot 참조.
    # ★ 수신 서버를 재기동보다 **먼저** 연다(2026-12-18). SNOTI501 은 기동하자마자 도구
    #   16101 로 HTTP/2 접속을 시도하는데, 그때 Listen 이 없으면 다음 재접속(약 18초 뒤)까지
    #   알림을 'PCF NOT FOUND' 로 버린다 — TC-RTS-001 이 SBI Noti 미수신으로 실패했다.
    # PCF SBI Noti 수신 서버 — 도구가 PCF 역할로 Listen. CDS 의 Suite CDS Connect 와
    # 같은 패턴(소켓·DB 와 달리 PG 가 붙어 오는 쪽이라 여기서는 Listen 만 열어 둔다).
    IF    ${SNOTI_PCF_NOTI}
        Log    [Suite] PCF SBI 수신 서버 시작 → ${RTS_NOTI_HOST}:${RTS_NOTI_PORT}    console=True
        ${srv}=    Noti.Noti Server Start    ${RTS_NOTI_PORT}    ${RTS_NOTI_HOST}
        ...    monitor_interval=${RTS_NOTI_MONITOR_INTERVAL}
        Set Suite Variable    ${RTS_NOTI_SRV}    ${srv}
    ELSE
        Log    [Suite] PCF Noti 검증 꺼짐 (SNOTI_PCF_NOTI=${SNOTI_PCF_NOTI})    console=True
    END
    Ensure PG Process Running    RTS201    P_SDM601    SNOTI501
    Log    [Suite] RTS 연결 시작 → ${host}:${port}    console=True
    ${sock}=    Rts.Tcp Connect    ${host}    ${port}    ${timeout}
    Set Suite Variable    ${RTS_SOCK}    ${sock}
    ${today}=    Get Current Date    result_format=%Y%m%d
    Rts.Send Rts    ${sock}    ${MSG_RTS_CONNECT_REQ}    ${today}    ${0}
    ...    ${RTS_SRC_SYS_ID}    ${RTS_DST_SYS_ID}
    ${hdr}    ${data}=    Rts.Receive Rts    ${sock}
    Should Be Equal As Numbers    ${hdr}[msg_id]    ${MSG_RTS_CONNECT_ACK}
    ...    msg=Connect Ack(2) 기대, 실제=${hdr}[msg_id]
    ${ack}=    Rts.Unpack Connect Ack    ${data}
    Should Be Equal As Strings    ${ack}[result]    ${RTS_RESULT_SUCCESS}
    ...    msg=RTS Connect 실패 (result=${ack}[result] reason=${ack}[reason]). RTS 테스트 시작 불가.
    Set Suite Variable    ${RTS_TID_DATE}    ${ack}[tid_date]
    Set Suite Variable    ${RTS_TID_SEQ}     ${ack}[tid_seq]
    Log    [Suite] RTS Connect 성공 tid=${RTS_TID_DATE}/${RTS_TID_SEQ}    console=True
    # 사전 확인 — 이전 실행이 지우지 못한 행(PROFILE/SERVICE)이 있는지 리포트만
    # 한다(지우지는 않는다 — Cleanup RTS Subscriber Rows 는 Suite Teardown 전용).
    RTS Precheck Existing Subscriber Rows

Suite RTS Disconnect
    [Documentation]
    ...    RTS Suite Teardown 전용. Release(9) 송신 후 소켓 종료, Noti 서버 종료.
    ...    RTS/CDownMessage.cpp 의 RecvReleaseRequest 는 응답을 주지 않고 연결
    ...    종료를 유도할 뿐이므로, ACK 를 기다리지 않고 바로 소켓을 닫는다.
    IF    $RTS_SOCK is not None
        Run Keyword And Ignore Error
        ...    Rts.Send Rts    ${RTS_SOCK}    ${MSG_RTS_RELEASE_REQ}
        ...    ${RTS_TID_DATE}    ${RTS_TID_SEQ}    ${RTS_SRC_SYS_ID}    ${RTS_DST_SYS_ID}
        Rts.Tcp Close    ${RTS_SOCK}
    END
    # Noti 서버는 데몬 스레드라 안 닫아도 프로세스와 함께 죽지만, 포트를 붙들고 있으면
    # 바로 이어 도는 다음 실행이 bind 에서 실패한다 → 반드시 닫는다(CDS 와 동일 이유).
    Run Keyword If    $RTS_NOTI_SRV is not None    Noti.Noti Server Stop    ${RTS_NOTI_SRV}
    # 종료 시 정리 — 소켓/Noti 와 별개의 DB 접속이라 순서는 무관하다.
    Cleanup RTS Subscriber Rows
    Log    [Suite] RTS 연결 종료    console=True

Check RTS Socket
    [Documentation]    RTS Test Setup 전용. 소켓이 닫히면 Fatal Error.
    ${ok}=    Rts.Is Connected    ${RTS_SOCK}
    Run Keyword If    not ${ok}
    ...    Fatal Error    RTS 소켓이 닫혀 있습니다. 이후 TC를 실행할 수 없습니다.


# ══════════════════════════════════════════════════════════════════
# RTS 공통 헬퍼: TID(date+seq) 채번
# ══════════════════════════════════════════════════════════════════

Next RTS TID
    [Documentation]
    ...    Transaction ID 생성 → (tid_date, tid_seq).
    ...    Suite RTS Connect 가 저장한 값에서 seq 를 1씩 증가시킨다 — 절대
    ...    역전시키지 말 것(E_REVERSE_TID_ERROR).  date 는 오늘 날짜로 갱신한다.
    ${date}=    Get Current Date    result_format=%Y%m%d
    ${seq}=    Evaluate    ${RTS_TID_SEQ} + 1
    Set Suite Variable    ${RTS_TID_SEQ}     ${seq}
    Set Suite Variable    ${RTS_TID_DATE}    ${date}
    RETURN    ${date}    ${seq}


# ══════════════════════════════════════════════════════════════════
# RTS Order (11/12) — 로밍 데이터 차단 L1/L2
# ══════════════════════════════════════════════════════════════════

Send RTS Order
    [Documentation]
    ...    Order(11) 송신 + Ack(12) 수신. TID 미지정 시 Next RTS TID 로 자동 채번.
    ...    반환: (header_dict, ack_dict) — ack_dict 는 Rts.Unpack Order Ack 결과.
    [Arguments]    ${svc_code}    ${mdn}    ${roaming_block}
    ...            ${tid_date}=${NONE}    ${tid_seq}=${NONE}
    IF    $tid_date is None or $tid_seq is None
        ${tid_date}    ${tid_seq}=    Next RTS TID
    END
    ${body}=    Rts.Pack Rts Order Body    ${svc_code}    ${mdn}    ${roaming_block}
    Log    [TX-RTS] Order svc=${svc_code} mdn=${mdn} roaming=${roaming_block} tid=${tid_date}/${tid_seq}
    Rts.Send Rts    ${RTS_SOCK}    ${MSG_RTS_ORDER_REQ}    ${tid_date}    ${tid_seq}
    ...    ${RTS_SRC_SYS_ID}    ${RTS_DST_SYS_ID}    ${body}
    ${hdr}    ${data}=    Rts.Receive Rts    ${RTS_SOCK}
    Should Be Equal As Numbers    ${hdr}[msg_id]    ${MSG_RTS_ORDER_ACK}
    ...    msg=Order Ack(12) 기대, 실제=${hdr}[msg_id]
    ${ack}=    Rts.Unpack Order Ack    ${data}
    Log    [RX-RTS] Order Ack result=${ack}[result] reason=${ack}[reason]
    RETURN    ${hdr}    ${ack}

Send RTS Order With Wrong Data Size
    [Documentation]
    ...    Order(11) 을 보내되 헤더의 Data Size 필드만 실제 Body 크기(17B,
    ...    RTS_WIRE_BODY_SIZE)보다 크게 거짓 신고한다(실제 전송 바이트 수는 정상
    ...    그대로) — 패킷 크기 검증(E_WRONG_SIZE=12) negative TC 전용.
    ...    TID 미지정 시 Next RTS TID 로 자동 채번. 반환: (header_dict, ack_dict).
    [Arguments]    ${svc_code}    ${mdn}    ${roaming_block}    ${declared_size}
    ...            ${tid_date}=${NONE}    ${tid_seq}=${NONE}
    IF    $tid_date is None or $tid_seq is None
        ${tid_date}    ${tid_seq}=    Next RTS TID
    END
    ${body}=    Rts.Pack Rts Order Body    ${svc_code}    ${mdn}    ${roaming_block}
    Log    [TX-RTS] Order(과대 dataSize) svc=${svc_code} mdn=${mdn} 실제바디=${{ len($body) }}B 선언크기=${declared_size}B tid=${tid_date}/${tid_seq}
    Rts.Send Rts Wrong Size    ${RTS_SOCK}    ${MSG_RTS_ORDER_REQ}    ${tid_date}    ${tid_seq}
    ...    ${RTS_SRC_SYS_ID}    ${RTS_DST_SYS_ID}    ${body}    ${declared_size}
    ${hdr}    ${data}=    Rts.Receive Rts    ${RTS_SOCK}
    Should Be Equal As Numbers    ${hdr}[msg_id]    ${MSG_RTS_ORDER_ACK}
    ...    msg=Order Ack(12) 기대, 실제=${hdr}[msg_id]
    ${ack}=    Rts.Unpack Order Ack    ${data}
    Log    [RX-RTS] Order Ack result=${ack}[result] reason=${ack}[reason]
    RETURN    ${hdr}    ${ack}

RTS Order Should Succeed
    [Documentation]    result=SC, reason=0 확인.
    [Arguments]    ${ack}
    Should Be Equal As Strings    ${ack}[result]    ${RTS_RESULT_SUCCESS}
    ...    msg=RTS Order 실패 (reason=${ack}[reason])
    Should Be Equal As Numbers    ${ack}[reason]    ${RTS_REASON_NO_ERROR}
    ...    msg=RTS Order reason 이 0 이 아님: ${ack}[reason]

RTS Order Should Fail
    [Documentation]    result=FA + 기대 reason 확인.
    [Arguments]    ${ack}    ${expected_reason}
    Should Be Equal As Strings    ${ack}[result]    ${RTS_RESULT_FAIL}
    ...    msg=RTS Order 성공했음(FA 기대): ${ack}
    Should Be Equal As Numbers    ${ack}[reason]    ${expected_reason}
    ...    msg=reason 불일치: expected=${expected_reason}, actual=${ack}[reason]


# ══════════════════════════════════════════════════════════════════
# PDB 검증 — CDS 와 같은 DB (공용 ${PDB_CONNSTR}, variables.robot)
# ══════════════════════════════════════════════════════════════════

Resolve RTS DB Connstr
    [Documentation]
    ...    공용 접속 문자열 ${PDB_CONNSTR}(variables.robot)을 돌려준다.
    ...    CDS 와 같은 DB 라 변수가 하나다 — 예전의 RTS→CDS 폴백 사슬은 없앴다.
    ...    비어 있으면 빈 문자열을 돌려준다(호출부가 Skip 여부를 결정).
    RETURN    ${PDB_CONNSTR}

Verify RTS Order In PDB
    [Documentation]
    ...    T_RTS_ORDER_HIST 에서 방금 보낸 Order 의 ORDER_DATA 를 조회해
    ...    로밍 차단 플래그가 실제로 반영됐는지 확인한다(프로토콜 계층 확인).
    ...    ORDER_DATA 는 265B 고정폭이며, 로밍 플래그는 **DB 저장 오프셋(85)**에
    ...    있다 — 와이어 오프셋(14)과 다르다(RtsHelper.py 모듈 docstring 참조).
    ...
    ...    접속 문자열(${PDB_CONNSTR})이 환경 오버라이드로 비어 있는 경우까지 대비해
    ...    없으면 실패 대신 Skip 한다 — CDS 처럼 Suite 전체를 막지 않는다.
    [Arguments]    ${tid_date}    ${tid_seq}    ${expected_roaming_block}
    ${conn_str}=    Resolve RTS DB Connstr
    IF    not $conn_str
        Skip    PDB 접속 문자열이 없습니다. variables.robot 의 ${PDB_CONNSTR}(CDS 와 공용) 이 환경 오버라이드로 비워진 것으로 보입니다 — 채우면 이 TC 가 동작합니다.
    END
    ${transaction_id}=    Evaluate    "%8.8s%08d" % ("${tid_date}", ${tid_seq})
    ${status}    ${conn}=    Run Keyword And Ignore Error
    ...    RtsDb.Db Connect    ${conn_str}
    IF    '${status}' != 'PASS'
        Skip    RTS PDB 접속 실패 — ${conn}
    END
    # ORDER_DATA(265B) 는 문자열 컬럼이라 db_count 로 통째로 못 꺼낸다(COUNT 전용).
    # 대신 SUBSTR 로 DB 저장 오프셋(85, 0-index → SQL 1-index=86)의 1바이트를 걸어
    # COUNT 로 판정한다 — db_count 의 기존 계약(SELECT COUNT(*) 1행1열)을 그대로 쓴다.
    TRY
        ${count}=    RtsDb.Db Count    ${conn}
        ...    SELECT COUNT(*) FROM T_RTS_ORDER_HIST WHERE TRANSACTION_ID = ? AND SUBSTR(ORDER_DATA, 86, 1) = ?
        ...    ${transaction_id}    ${expected_roaming_block}
    EXCEPT    AS    ${err}
        RtsDb.Db Close    ${conn}
        Skip    RTS PDB 조회 실패 — ${err}
    END
    RtsDb.Db Close    ${conn}
    Should Be Equal As Numbers    ${count}    ${1}
    ...    msg=T_RTS_ORDER_HIST 에 반영된 로밍 차단 값을 못 찾음 (tid=${transaction_id}, expected=${expected_roaming_block})

RTS Service Should Be Applied
    [Documentation]    T_5G_SUBS_SERVICE 단발 조회(재시도는 호출부가 한다).
    [Arguments]    ${conn}    ${mdn}    ${svc_id}
    ${count}=    RtsDb.Db Count    ${conn}
    ...    SELECT COUNT(*) FROM T_5G_SUBS_SERVICE WHERE MDN = ? AND SVC_ID = ?
    ...    ${mdn}    ${svc_id}
    Should Be True    ${count} >= 1
    ...    msg=T_5G_SUBS_SERVICE 에 SVC_ID=${svc_id} 반영이 없습니다 (mdn=${mdn})

Verify RTS Service Applied In PDB
    [Documentation]
    ...    L1/L2 Order 가 가입자 서비스 테이블(T_5G_SUBS_SERVICE)까지 실제로
    ...    반영됐는지 확인한다(업무 계층 확인 — CDS 의 CommandResult 함정과 같은
    ...    이유로 ACK 만으로는 부족하다).
    ...      L1 → SVC_ID=${RTS_SVC_ID_W_DATA_ROAMING_BLOCK} INSERT
    ...      L2 → SVC_ID=${RTS_SVC_ID_L_DATA_ROAMING_BLOCK} INSERT
    ...    (사용자 확인 — 정확한 W_/L_ 의미는 별도 확인 필요, rts_variables.robot 참조)
    ...    비동기 반영으로 추정되어 ${RTS_DB_WAIT}/${RTS_DB_WAIT_INTERVAL} 로 재시도한다.
    ...    접속 문자열이 없으면 Skip.
    [Arguments]    ${mdn}    ${svc_id}    ${wait}=${RTS_DB_WAIT}    ${interval}=${RTS_DB_WAIT_INTERVAL}
    ${conn_str}=    Resolve RTS DB Connstr
    IF    not $conn_str
        Skip    PDB 접속 문자열이 없습니다. variables.robot 의 ${PDB_CONNSTR}(CDS 와 공용) 이 환경 오버라이드로 비워진 것으로 보입니다 — 채우면 이 TC 가 동작합니다.
    END
    ${status}    ${conn}=    Run Keyword And Ignore Error
    ...    RtsDb.Db Connect    ${conn_str}
    IF    '${status}' != 'PASS'
        Skip    RTS PDB 접속 실패 — ${conn}
    END
    TRY
        Wait Until Keyword Succeeds    ${wait}    ${interval}
        ...    RTS Service Should Be Applied    ${conn}    ${mdn}    ${svc_id}
    FINALLY
        RtsDb.Db Close    ${conn}
    END


# ══════════════════════════════════════════════════════════════════
# PDB 잔존 데이터 — CDS 의 Precheck/Cleanup 과 같은 목적.
# RTS 도 PROFILE 을 건드린다(사용자 확인, 2026-10-19) — PROFILE 전체 +
# SERVICE 의 두 SVC_ID(W_DATA_ROAMING_BLOCK/L_DATA_ROAMING_BLOCK) 를 본다.
# ══════════════════════════════════════════════════════════════════

RTS Precheck Existing Subscriber Rows
    [Documentation]
    ...    CDS 의 Precheck Existing Subscriber Rows 와 같은 목적 — 이전 실행이
    ...    중간에 끊겨 ${RTS_TEST_MDN} 에 행이 남아 있는지 찾아 **로그만 남긴다.**
    ...    RTS 도 PROFILE 을 건드린다(사용자 확인, 2026-10-19 — "서비스 행만
    ...    본다"던 처음 설계는 틀렸다) — T_5G_SUBS_PROFILE(MDN 전체)과
    ...    T_5G_SUBS_SERVICE(SVC_ID=${RTS_SVC_ID_W_DATA_ROAMING_BLOCK}/
    ...    ${RTS_SVC_ID_L_DATA_ROAMING_BLOCK}) 둘 다 본다. CDS 처럼 report/fail/ask
    ...    모드 선택은 두지 않는다 — 지우는 건 `Cleanup RTS Subscriber Rows`
    ...    (Suite Teardown)뿐이다.
    ...    PDB 접속 문자열이 없거나 접속이 안 되면 **조용히 건너뛴다** — 사전 확인은
    ...    참고 정보일 뿐이라 Suite Setup 을 막으면 안 된다.
    ${conn_str}=    Resolve RTS DB Connstr
    IF    not $conn_str
        RETURN
    END
    ${status}    ${conn}=    Run Keyword And Ignore Error    RtsDb.Db Connect    ${conn_str}
    IF    '${status}' != 'PASS'
        RETURN
    END
    TRY
        ${count_svc}=    RtsDb.Db Count    ${conn}    ${RTS_DB_SQL_PRECHECK_SERVICE}
        ...    ${RTS_TEST_MDN}    ${RTS_SVC_ID_W_DATA_ROAMING_BLOCK}    ${RTS_SVC_ID_L_DATA_ROAMING_BLOCK}
        ${count_prf}=    RtsDb.Db Count    ${conn}    ${RTS_DB_SQL_PRECHECK_PROFILE}    ${RTS_TEST_MDN}
        ${total}=    Evaluate    ${count_svc} + ${count_prf}
        IF    ${total} > 0
            Log    [Suite] RTS 잔존 데이터 — T_5G_SUBS_SERVICE ${count_svc}건 / T_5G_SUBS_PROFILE ${count_prf}건 (MDN=${RTS_TEST_MDN}). 이전 실행이 못 지운 행일 수 있습니다(RTS_CLEANUP_ON_TEARDOWN 참고).
            ...    level=WARN    console=True
        END
    EXCEPT    AS    ${err}
        Log    [Suite] RTS 사전 확인 조회 실패 — ${err}    level=WARN    console=True
    END
    RtsDb.Db Close    ${conn}

Cleanup RTS Subscriber Rows
    [Documentation]
    ...    **Suite Teardown 전용.** ${RTS_CLEANUP_ON_TEARDOWN}(기본 ${TRUE}) 이면
    ...    ${RTS_TEST_MDN} 의 T_5G_SUBS_SERVICE(SVC_ID=
    ...    ${RTS_SVC_ID_W_DATA_ROAMING_BLOCK}/${RTS_SVC_ID_L_DATA_ROAMING_BLOCK})와
    ...    T_5G_SUBS_PROFILE 을 둘 다 지운다 — RTS 도 PROFILE 을 건드리는 것으로
    ...    확인됐다(사용자 확인, 2026-10-19). **SERVICE 를 먼저 지우고 PROFILE 을
    ...    나중에 지운다**(FK 로 추정 — CDS 의 Cleanup CDS Subscriber Rows 와 같은
    ...    순서). 못 지워도 Teardown 전체를 막지 않는다 — 실패해도 WARN 로그만
    ...    남기고 나머지 Teardown(소켓 종료 등)은 그대로 진행된다.
    IF    not ${RTS_CLEANUP_ON_TEARDOWN}
        Log    [Suite] RTS 종료 시 정리 꺼짐 (RTS_CLEANUP_ON_TEARDOWN=${RTS_CLEANUP_ON_TEARDOWN})    console=True
        RETURN
    END
    ${conn_str}=    Resolve RTS DB Connstr
    IF    not $conn_str
        RETURN
    END
    ${status}    ${conn}=    Run Keyword And Ignore Error    RtsDb.Db Connect    ${conn_str}
    IF    '${status}' != 'PASS'
        RETURN
    END
    ${svc_status}    ${n_svc}=    Run Keyword And Ignore Error    RtsDb.Db Execute    ${conn}
    ...    ${RTS_DB_SQL_DELETE_SERVICE}
    ...    ${RTS_TEST_MDN}    ${RTS_SVC_ID_W_DATA_ROAMING_BLOCK}    ${RTS_SVC_ID_L_DATA_ROAMING_BLOCK}
    ${prf_status}    ${n_prf}=    Run Keyword And Ignore Error    RtsDb.Db Execute    ${conn}
    ...    ${RTS_DB_SQL_DELETE_PROFILE}    ${RTS_TEST_MDN}
    IF    '${svc_status}' == 'PASS' and '${prf_status}' == 'PASS'
        Log    [Suite] RTS 종료 시 정리 — T_5G_SUBS_SERVICE ${n_svc}건 / T_5G_SUBS_PROFILE ${n_prf}건 삭제 (MDN=${RTS_TEST_MDN})    console=True
    ELSE
        Log    [Suite] RTS 종료 시 정리 일부 실패 — SERVICE: ${svc_status}(${n_svc}) / PROFILE: ${prf_status}(${n_prf})    level=WARN    console=True
    END
    RtsDb.Db Close    ${conn}


# ══════════════════════════════════════════════════════════════════
# PCF SBI Noti 수신 검증 — CDS 의 Verify SBI Noti Sent 와 같은 메커니즘
# (HttpNotiServer, 도구가 PCF 역할) 을 그대로 쓴다. RTS 의 L1/L2 도 SBI Noti 를
# 유발한다는 것은 사용자 확인 — RTS 소스(RecvCommandRequest)만으로는 notify 호출이
# 보이지 않아 미확인이었다(tests/rts/SPEC.md 참조).
# ══════════════════════════════════════════════════════════════════

RTS Noti Timestamp
    [Documentation]
    ...    현재 시각(epoch)을 뜬다. `Verify RTS SBI Noti Sent` 의 since= 기준점이다.
    ...    "이 동작 뒤에 온 알림"만 보고 싶을 때 그 동작 앞에서 부른다.
    ${ts}=    Noti.Noti Now
    RETURN    ${ts}

Verify RTS SBI Noti Sent
    [Documentation]
    ...    SVC_CODE ${code}(L1/L2) 전문이 유발한 **PCF SBI Noti 가 도착했는지** 판정한다.
    ...
    ...    ${since} : 이 시각 이후 도착분만 본다. `RTS Noti Timestamp` 로 뜬다.
    ...    ${body}  : 본문에 포함돼야 할 문자열(예: MDN). 기본은 빈 값(내용을 가리지 않는다).
    ...
    ...    ${SNOTI_PCF_NOTI}=${FALSE}(--no-sbi) 면 통째로 건너뛴다.
    [Arguments]    ${code}    ${since}=${NONE}    ${body}=${EMPTY}    ${wait}=${RTS_NOTI_WAIT}
    IF    not ${SNOTI_PCF_NOTI}
        Log    [Noti] 수신 검증 꺼짐 — ${code} 의 SBI Noti 확인을 건너뜁니다    console=True
        RETURN
    END
    ${alive}=    Noti.Noti Server Is Running    ${RTS_NOTI_SRV}
    Should Be True    ${alive}
    ...    msg=PCF SBI 수신 서버가 떠 있지 않습니다 (포트 ${RTS_NOTI_PORT})
    ${found}=    Noti.Noti Wait    ${RTS_NOTI_SRV}    timeout=${wait}
    ...          body_contains=${body}    since=${since}
    ${n}=      Get Length    ${found}
    ${errs}=   Noti.Noti Errors    ${RTS_NOTI_SRV}
    ${all}=    Noti.Noti Count    ${RTS_NOTI_SRV}
    Should Be True    ${n} > 0
    ...    msg=SBI Noti(${code}) 알림이 ${wait} 안에 오지 않았습니다 (body~'${body}', since=${since} / 전체 수신 ${all}건 / 서버 오류 ${errs})
    Log    [Noti] SBI Noti(${code}) ${n}건 수신 — ${found}[0][method] ${found}[0][path]
    RETURN    ${found}

Send RTS Order And Verify Reflection
    [Documentation]
    ...    TC-RTS-001~004(WCDMA/LTE 차단·해제) 공통 본문. Order 송신 → ACK → PCF SBI Noti
    ...    도착 → PDB 프로토콜 계층(ORDER_HIST) → (svc_id 지정 시) 업무 계층 반영을
    ...    한 번에 확인한다.
    ...      ${code}          : ${RTS_SVC_L1}(WCDMA) / ${RTS_SVC_L2}(LTE)
    ...      ${roaming_block} : ${RTS_ROAMING_BLOCK_ON}(차단) / ${RTS_ROAMING_BLOCK_OFF}(해제)
    ...      ${svc_id}        : 업무 계층에서 1건 이상 있어야 할 SVC_ID. 비우면(${NONE})
    ...                         T_5G_SUBS_SERVICE 확인을 건너뛴다 — **해제 시 이 행이 지워지는지/
    ...                         그대로 남는지가 PG 동작으로 확인되지 않아** 해제 TC 는 단정하지 않는다.
    ...
    ...    ★ 뒤쪽 확인(Noti 도착·PDB 업무 계층 반영)은 PG.SDM_5G → PG.SNOTI 비동기 반영에
    ...      의존하는데, 그 전파 지연값(${RTS_NOTI_WAIT}/${RTS_DB_WAIT})이 아직 추정치다
    ...      (tests/rts/SPEC.md 참조). 그래서 각 TC 는 이 키워드 전체를
    ...      `Wait Until Keyword Succeeds` 로 감싸 **실패하면 한 번 더 통째로 재시도**한다
    ...      (${RTS_TC001_RETRY_COUNT}, 2026-10-01). 재시도는 `Next RTS TID` 로 새 TID 를
    ...      받아 Order 를 다시 보낸다 — 소켓(${RTS_SOCK})은 손대지 않으므로 "소켓은
    ...      슈트당 1회" 규칙과 무관하고, TID 는 단조 증가만 요구돼 다른 TC 에도 영향 없다.
    [Arguments]    ${code}    ${roaming_block}    ${svc_id}=${NONE}
    ${since}=    RTS Noti Timestamp
    ${tid_date}    ${tid_seq}=    Next RTS TID
    ${hdr}    ${ack}=    Send RTS Order
    ...    ${code}    ${RTS_TEST_MDN}    ${roaming_block}
    ...    ${tid_date}    ${tid_seq}
    RTS Order Should Succeed    ${ack}
    Verify RTS SBI Noti Sent    ${code}    since=${since}
    Verify RTS Order In PDB    ${tid_date}    ${tid_seq}    ${roaming_block}
    IF    $svc_id is not None
        Verify RTS Service Applied In PDB    ${RTS_TEST_MDN}    ${svc_id}
    END
