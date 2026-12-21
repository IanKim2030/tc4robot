*** Settings ***
Documentation
...    CDS 인터페이스 변수 (접속 정보 / 메시지 ID / Result / 테스트 데이터)
...
...    CDS 표준 인터페이스 규격(SKT Ver6.0), TCP 고정길이 48B 헤더.
...    로봇(CDS) 이 PG.CDS 로 능동 접속(Schannel/Rchannel 듀얼 소켓).
...    포트/SYSTEM_ID 기본값은 아래 값이며, 환경별로 다르면 config/env/<env>.py 에서 오버라이드한다.
...
...    ※ upm_variables.robot 을 함께 들여온다 — HFC 전문(1X 가입 / 1Y 해지)이
...      PG.BSUBS→UPM Subs-Info(0x07)를 유발해 TC-CDS-003/004 가 UPM 쪽 값을 쓴다.
...      (PCF 슈트가 nag_variables 를 들여오는 것과 같은 구조)

Resource   ${CURDIR}/upm_variables.robot

*** Variables ***
# CDS 가 의존하는 PG 프로세스(docs/shared/SSH.md 표). **Suite Setup 에서만** .RUN touch 뒤
# 모두 Active 인지 기다린다(${PG_PROC_WAIT}). 하나라도 아니면 Setup 이 실패해 TC 를 수행하지 않는다.
@{CDS_PG_PROCESSES}       CDS201    P_SDM601    R_SDM601    SNOTI501    BSUBS201    RDS601


# ════════════════════════════════════════════
# CDS PG.CDS 접속 정보 (클라이언트 듀얼 소켓)
#   Schannel : 9200 (Client→Server 전송용)
#   Rchannel : 9201 (Server→Client 전송용)
# ════════════════════════════════════════════
${CDS_PG_HOST}            ${PG_HOST}       # 다르면 환경 파일에서 개별 지정
${CDS_SCH_PORT}           9200             # Schannel 포트
${CDS_RCH_PORT}           9201             # Rchannel 포트
${CDS_TIMEOUT}            10               # 송수신 타임아웃(초)

# UpLoad 별도 Activation 포트 (규격 예시 6100/6101)
# TODO: 실환경 UpLoad 포트 미지정 → 미사용 시 Schannel/Rchannel(9200/9201) 재사용
${CDS_UP_SCH_PORT}        6100
${CDS_UP_RCH_PORT}        6101

# ════════════════════════════════════════════
# UPM 연동 (TC-CDS-003 1X / TC-CDS-004 1Y)
#
# HFC 전문(1X 가입 / 1Y 해지)을 받으면 PG.BSUBS 가 **UPM 으로 Subs-Info-Request
# (0x07)를 밀어준다.** 그래서 두 TC 는 CDS 전문·PDB 만으로는 절반만 보는 셈이고,
# UPM 쪽 0x07 수신 + 0x08 응답까지 해야 흐름 전체가 검증된다
# (UPM 슈트의 TC-UPM-301 은 트리거가 없어 주석 처리돼 있다).
#
# ★ 켜면 **CDS 슈트가 UPM 포트(${UPM_PG_PORT})에도 의존한다.** Suite Setup 에서
#   붙으므로 UPM 이 안 뜨면 PDB 와 마찬가지로 슈트 전체가 서지 않는다.
#   CDS 전문만 돌리려면 ${FALSE} 로 끄면 된다 — 003/004 의 UPM 단계만 건너뛴다.
#     python -m robot --variable CDS_UPM_VERIFY:False tests/cds/
${CDS_UPM_VERIFY}         ${TRUE}          # 1X/1Y → UPM Subs-Info(0x07/0x08) 검증 여부

# ════════════════════════════════════════════
# PCF Noti 수신 (도구가 PCF 역할로 HTTP/2 Listen)
#
# SA(5G) 가입자는 PG 가 PCF 로 **SBI Noti** 를 보낸다(docs/INTERFACES.md).
# 1X 흐름에서 PCF 방향 화살표는 규격상 둘이지만 **실제로 나가는 건 하나다.**
#   SNOTI → PCF : 가입자 정보 변경 통보 → **1X/1Y 는 나가지 않는다**
#                 (PG.SDM 이 이 두 코드에는 RBUS NOTI 를 안 보내 SNOTI 가 안 깬다)
#   BSUBS → PCF : Cell List 전송 (UPM 0x08 응답 뒤) ← TC-CDS-003 이 보는 것
# 도구가 이 포트로 Listen 하면 전문·PDB 와 별개로 "실제로 나갔는지"를 볼 수 있다.
#
# ★ 프로토콜은 **HTTP/2 평문(h2c)** 이다. 표준 http.server 로는 안 되고
#   HttpNotiServer.py 가 h2 패키지로 처리한다(prior-knowledge 방식만 지원).
#   → 의존성: pip install h2
#
# ★ PG 가 이 주소로 보내도록 설정돼 있어야 한다. 포트가 다르면 여기서 맞출 것.
#   LTE 가입자는 SBI 가 아니라 RBUS 라 아무것도 안 들어온다(tests/cds/SPEC.md).
${CDS_NOTI_PORT}          ${SBI_NOTI_PORT}   # 공용값(variables.robot, 16101) — RTS 와 같은 서버
${CDS_NOTI_HOST}          ${SBI_NOTI_HOST}   # 모든 인터페이스 Listen
${CDS_NOTI_WAIT}          30s              # Noti 도착 대기 시간

# ── PG 의 PCF SBI 접속 대기 (기본 꺼짐) ─────────────────────────
# Suite Setup 은 **Listen 만 열고 바로 TC 를 시작한다.** 접속을 기다리지 않는다.
#
# 왜 안 기다리는가 — PG 는 상시 붙어 있는 것이 아니라 **보낼 알림이 생겼을 때
# 비로소 다이얼한다**(세션의 RES_URI/UDR_NOTI_URI 를 보고 붙는다). 그러니 전문을
# 보내기 전에는 붙을 이유가 없고, 그걸 기다리면 아무 일도 안 하고 타임아웃만 난다.
# 판정은 **1X 를 보낸 TC-CDS-003 이 ${CDS_NOTI_WAIT} 동안 알림을 기다려서** 한다.
#
# 켜면(=${TRUE}) 예전처럼 Suite Setup 이 접속을 기다렸다 시작한다. PG 가 상시
# 접속을 유지하는 환경에서 "붙지도 않았다" 를 슈트 시작 시점에 잡고 싶을 때만 쓴다.
# 켠 채로 시간 안에 안 붙으면 슈트가 서지 않는다.
#
# ${SNOTI_PCF_NOTI}(공용) 와 **별개 손잡이**다. 셋의 조합은 이렇다.
#   VERIFY=True  + WAIT_CONNECT=False  Listen 만 하고 바로 시작 (기본)
#                                      → 003 이 알림 도착으로 판정한다
#   VERIFY=True  + WAIT_CONNECT=True   접속까지 기다렸다 시작 (상시 접속 환경용)
#   VERIFY=False                       Listen 도 판정도 안 함 (WAIT_CONNECT 는 무시)
#
#   bash run_tests.sh cds --sbi-wait     # 기다리게 하기
#   bash run_tests.sh cds --no-sbi       # 알림 판정 자체를 끄기
${CDS_NOTI_WAIT_CONNECT}      ${FALSE}     # PG 의 PCF SBI 접속을 기다렸다 시작할지
${CDS_NOTI_ACCEPT_TIMEOUT}    60s          # 기다린다면 최대 얼마나

# ── 링크 감시 (별도 스레드) ──────────────────────────────────────
# accept 루프와 **별개 스레드**가 주기적으로 "지금 몇 개 붙어 있는지" 표본을 뜬다.
# 누적 접속 이력만으로는 슈트 중간에 PG 가 끊긴 것을 알 수 없기 때문이다 —
# 이력은 그대로 남아 "접속 있음" 으로 보인다.
# 알림이 안 왔을 때 **전문 문제인지 링크가 끊겼던 것인지** 를 가르는 데 쓴다.
${CDS_NOTI_MONITOR_INTERVAL}  1s           # 링크 표본 주기

# 알림을 기다리기 **전에** 링크가 살아 있어야 하는가.
# 기본은 ${FALSE} 이고, 웬만하면 그대로 두는 것이 맞다 — PG 는 보낼 알림이 생겼을 때
# 비로소 붙으므로 기다리기 시작하는 시점에는 **정상적으로 연결이 0이다.**
# 켜면 그 정상 상태를 실패로 잡는다. 상시 접속이 확인된 환경에서만 켤 것.
${CDS_NOTI_REQUIRE_LINK}      ${FALSE}

# 알림 종류를 :path 로 가른다. **기본은 빈 값 = 경로를 가리지 않음**이다 —
# 실제 PG 가 쓰는 경로가 확인되지 않았기 때문이다. 확인되면 여기에 채워 넣으면
# 그때부터 종류별로 구분해 판정한다(SQL 이나 키워드는 손대지 않아도 된다).
#   예) ${CDS_NOTI_PATH_SUBS}    /npcf-smpolicycontrol/v1/
#       ${CDS_NOTI_PATH_CELL}    /cell-list
# ※ ${CDS_NOTI_PATH_SUBS} 는 현재 어느 TC 도 쓰지 않는다 — 1X/1Y 에서는 가입자 Noti 가
#   나가지 않기 때문이다. 다른 업무 코드에서 그 구간을 보게 되면 그때 쓴다.
${CDS_NOTI_PATH_SUBS}     ${EMPTY}         # SNOTI→PCF 가입자 Noti 의 :path 조각 (미사용)
${CDS_NOTI_PATH_CELL}     ${EMPTY}         # BSUBS→PCF Cell List 의 :path 조각

# ════════════════════════════════════════════
# TC 수행 전 세션 사전 적재 (T_SMF_SESSION_INFO)
#
# CDS 전문을 보내기 전에 대상 가입자의 5G 세션이 PDB 에 있어야 한다. PG.SNOTI 가
# 이 표를 보고 알림 상대를 정하므로, 세션이 없으면 전문이 정상 처리돼도 PCF 로
# 아무것도 나가지 않는다 — 그러면 TC-CDS-003 의 Noti 판정이 이유 없이 실패한다.
#
# ★ SM_POLICY_ID 가 이미 있으면 넣지 않는다(멱등) — 기존 세션을 건드리지 않는다.
#   슈트가 끝나면 Suite Teardown 의 종료 시 정리(cleanup, 아래 ${CDS_CLEANUP_ON_TEARDOWN})
#   가 이 표도 함께 지운다 — 다음 실행이 새로 멱등 INSERT 를 하게 된다.
#
# ★ **두 건을 심는다.** 기본 번호(${CDS_MDN})와 D3 이후 번호(${CDS_NEW_MDN}) 각각이다 —
#   아래 "2번 세션" 블록 참조.
#
# 끄려면: bash run_tests.sh cds --no-session
${CDS_SESSION_CREATE}     ${TRUE}          # TC 수행 전 세션 적재 여부

# DB 별 on/off — ${CDS_SESSION_CREATE} 가 켜져 있을 때, 세션 INSERT(Suite Setup)와
# 종료 시 정리 DELETE(Suite Teardown)를 DB1(${PDB_CONNSTR})/DB2(${PDB_CONNSTR_2})
# 각각에 적용할지 따로 끌 수 있다. DB2 쪽은 ${PDB_CONNSTR_2} 가 비어 있으면(=DB2
# 자체가 없으면) 이 값과 무관하게 항상 건너뛴다. PROFILE/SERVICE 의 조회·삭제는
# 이 토글의 영향을 받지 않는다 — 그건 항상 DB1(+ DB2 가 있으면 그쪽도) 대상이다.
#
#   bash run_tests.sh cds --no-session-db1   # DB1(골디락스)에 세션 INSERT/DELETE 안 함
#   bash run_tests.sh cds --no-session-db2   # DB2(알티베이스)에 세션 INSERT/DELETE 안 함
${CDS_SESSION_DB1}        ${TRUE}
${CDS_SESSION_DB2}        ${TRUE}
# ★ 스키마 접두사 없이 테이블명만 쓴다 — 다른 CDS_DB_TBL_* 도 마찬가지다.
#   "PDB." 를 붙였다가 실환경에서 `schema 'PDB' does not exist` 로 거부된 전례가
#   있다(2026-09-29) — "PDB" 는 이 리포에서 DB 를 가리키는 일반 명칭일 뿐,
#   실제 스키마/카탈로그 이름이 아니다.
${CDS_DB_TBL_SESSION}     T_SMF_SESSION_INFO

# ── 가입자 축 — 환경마다 갈리는 값 ──────────────────────────────
# MDN/MIN 은 위 테스트 데이터 블록의 ${CDS_MDN}/${CDS_MIN} 을 그대로 쓴다.
# 따로 두면 전문이 쓰는 가입자와 세션의 가입자가 어긋난다.
#   SUPI = 'imsi-' + ${CDS_SESSION_IMSI}
#   GPSI = 'msisdn-' + ${CDS_SESSION_CC} + ${CDS_MIN}
#   MDN  = ${CDS_MDN}
#
# ※ IMSI 는 MCC+MNC(45005) + MIN 이다 — 45005 + 1090010001 = 450051090010001.
#   MIN 을 바꾸면 여기도 같이 바꿔야 한다(자동 조립하지 않는다. 실환경 IMSI 가
#   반드시 이 규칙을 따른다는 근거가 없어 값을 직접 쥐게 뒀다).
${CDS_SESSION_IMSI}       450051090010001  # SUPI 의 imsi- 뒤
${CDS_SESSION_CC}         82               # GPSI 의 msisdn- 뒤 국가번호

# IP_ADDR — PG 가 세션을 IP 로 찾는다.
# ※ 아래 기본값은 지정받은 값 그대로다. 공백 4칸이 들어 있어(고정폭 컬럼으로 보인다)
#   Robot 의 셀 구분과 겹치므로 ${SPACE} 로 명시한다. 실환경 값이 다르면 반드시 덮을 것.
${CDS_SESSION_IP}         50.13.1.worker${SPACE * 4}003

# 정책 식별자 — RES_URI / UDR_NOTI_URI 와 멱등 판정(WHERE NOT EXISTS)에 함께 쓰인다.
${CDS_SESSION_SM_POLICY_ID}    01010101000-02-173464740103330131003005350333033303

# ── 알림 URI ────────────────────────────────────────────────────
# ★ RES_URI / UDR_NOTI_URI 의 호스트·포트가 **도구가 PCF 역할로 Listen 하는 곳**이다
#   (${CDS_NOTI_PORT}=16101). PG 는 이 URI 를 보고 붙으므로, 여기가 틀리면
#   Suite Setup 의 PCF SBI 접속 대기가 그대로 타임아웃된다.
#   ${CDS_NOTI_HOST}(0.0.0.0)는 bind 주소라 못 쓴다 — PG 에서 **닿는** 주소여야 한다.
# 포트는 PG_V2.cfg [BSUBS] PCF_PORT 를 쓴다(2026-12-21 사용자 지시) — run_tests.sh 가 시작할 때
#   config/remote_settings.json 으로 읽어 ${CDS_SESSION_PCF_PORT} 를 덮는다. 아래 기본값은 원격 설정을
#   끈 실행(--no-remote-config, dryrun)에서만 쓴다. Listen 포트(${CDS_NOTI_PORT})와는 별개 값이다.
${CDS_SESSION_PCF_PORT}   ${CDS_NOTI_PORT}
${CDS_SESSION_PCF_ADDR}   ${TOOL_HOST}:${CDS_SESSION_PCF_PORT}   # 도구(PCF 역할)가 보이는 주소
${CDS_SESSION_SMF_ADDR}   ${TOOL_HOST}:80                 # NOTI_URI 쪽(SMF 상태 통보)

${CDS_SESSION_RES_URI}
...    http://${CDS_SESSION_PCF_ADDR}/npcf-smpolicycontrol/v1/sm-policies/${CDS_SESSION_SM_POLICY_ID}
${CDS_SESSION_NOTI_URI}
...    http://${CDS_SESSION_SMF_ADDR}/npcf-smpolicycontrol/v1/smpc-status/imsi-${CDS_SESSION_IMSI}/pdu-2
${CDS_SESSION_UDR_NOTI_URI}
...    http://${CDS_SESSION_PCF_ADDR}/npcf-event-exposure/v1/nudr-smf-notify/${CDS_SESSION_SM_POLICY_ID}

# ── 2번 세션 — D3(번호변경) 이후의 번호 ─────────────────────────
# TC-CDS-021(D3)이 성공하면 가입자가 ${CDS_NEW_MDN} 로 바뀌고, TC-CDS-022(Z1)는
# 그 번호로 해지 전문을 보낸다. **그 번호에도 세션이 있어야** PG.SNOTI 가 알림
# 상대를 찾는다 — 없으면 D3·Z1 의 알림이 조용히 안 나간다.
# 그래서 Suite Setup 이 세션을 **두 건** 심는다(둘 다 멱등).
#
# ★ 아래 세 값은 1번 세션에서 **기계적으로 파생시킨 자리 채우기**다. 길이만 맞춰 뒀고
#   실환경에서 유효한 값인지는 확인되지 않았다 — 특히 SM_POLICY_ID 와 IP_ADDR 은
#   PG 가 세션을 찾는 키이므로 **실환경 값으로 반드시 덮을 것**(config/env/<env>.py).
#     SM_POLICY_ID : 1번 값의 마지막 2자리만 04 로 (길이 51 유지)
#     IP_ADDR      : 1번 값의 마지막 3자리만 004 로 (길이 21 유지)
#     IMSI         : 45005 + ${CDS_NEW_MIN}
${CDS_SESSION_IMSI_NEW}   450051090010002  # SUPI 의 imsi- 뒤 (45005 + NEW_MIN)
${CDS_SESSION_IP_NEW}     50.13.1.worker${SPACE * 4}004
${CDS_SESSION_SM_POLICY_ID_NEW}    01010101000-02-173464740103330131003005350333033304

${CDS_SESSION_RES_URI_NEW}
...    http://${CDS_SESSION_PCF_ADDR}/npcf-smpolicycontrol/v1/sm-policies/${CDS_SESSION_SM_POLICY_ID_NEW}
${CDS_SESSION_NOTI_URI_NEW}
...    http://${CDS_SESSION_SMF_ADDR}/npcf-smpolicycontrol/v1/smpc-status/imsi-${CDS_SESSION_IMSI_NEW}/pdu-2
${CDS_SESSION_UDR_NOTI_URI_NEW}
...    http://${CDS_SESSION_PCF_ADDR}/npcf-event-exposure/v1/nudr-smf-notify/${CDS_SESSION_SM_POLICY_ID_NEW}

# ════════════════════════════════════════════
# 시스템 / Application 식별자 (헤더 char(6) 필드)
# ${CDS_DST_SYS_ID} 는 PG.CDS 의 SYSTEM_ID 로, 헤더 Destination System ID 에 쓴다.
# 환경별로 다르면 config/env/<env>.py 에서 오버라이드한다.
# ════════════════════════════════════════════
${CDS_DST_SYS_ID}         PG01             # PG.CDS SYSTEM_ID
${CDS_SRC_SYS_ID}         SCSL00           # 로봇(CDS) 자신의 System ID (6자)
${CDS_SRC_APP_ID}         TEMP             # Source Application ID (6자 패딩 → 'TEMP  ')
${CDS_DST_APP_ID}         TEMP             # Destination Application ID (6자 패딩 → 'TEMP  ')

# ════════════════════════════════════════════
# Transaction ID — 와이어는 12B(char(8) + uint32 BE)지만
# PG 는 이를 **16자 문자열**로 렌더링해 DB PK 로 쓴다.
#
#   CDS/CDownMessage.cpp:70
#     sprintf(strTid, "%8.8s%08d", GetTid()->tidDate, GetTid()->seqNo);
#   CDS/sql.txt:6,14
#     TRANSACTION_ID char(16) NOT NULL, PRIMARY KEY(TRANSACTION_ID)
#
# 그래서 seq 를 `HHMMSS * 100 + 일련번호` 로 만들면 PG 가 찍는 16자가
# 정확히 **YYYYMMDD HHMMSS NN** 이 된다.
#
#   date=20260731, 09:30:00 의 1번째 → seq = 93000*100 + 1 = 9300001
#   PG 렌더링       "20260731" + "09300001" = 2026073109300001
#                    └날짜8┘     └HHMMSS┘└NN┘
#
# ★ ${CDS_TID_SEQ_MOD} 는 자유롭게 못 바꾼다.
#   PG 의 `%08d` 가 8자리이고 HHMMSS 가 6자리를 쓰므로 일련번호 몫은 2자리뿐이다.
#   1000 으로 올리면 9자리가 되어 날짜 자리를 침범한다.
# ════════════════════════════════════════════
${CDS_TID_SEQ_MOD}        ${100}           # 초당 일련번호 폭 (00~99). PG %08d 제약상 고정

# ════════════════════════════════════════════
# Message ID (규격 11. 메시지 식별자 요약)
# ════════════════════════════════════════════
${CDS_MSG_SCH_CONN_REQ}        ${1}      # 0001 SchannelConnectionRequest
${CDS_MSG_SCH_CONN_ACK}        ${2}      # 0002 SchannelConnectionRequestACK
${CDS_MSG_RCH_CONN_REQ}        ${3}      # 0003 RchannelConnectionRequest
${CDS_MSG_RCH_CONN_ACK}        ${4}      # 0004 RchannelConnectionRequestACK
${CDS_MSG_SCH_REL_REQ}         ${5}      # 0005 SchannelReleaseRequest
${CDS_MSG_SCH_REL_ACK}         ${6}      # 0006 SchannelReleaseRequestACK
${CDS_MSG_RCH_REL_REQ}         ${7}      # 0007 RchannelReleaseRequest
${CDS_MSG_RCH_REL_ACK}         ${8}      # 0008 RchannelReleaseRequestACK
${CDS_MSG_PROC_STATE_REQ}      ${13}     # 0013 ProcessStateRequest
${CDS_MSG_PROC_STATE_ACK}      ${14}     # 0014 ProcessStateRequestACK
${CDS_MSG_CMD_REQ}             ${15}     # 0015 CommandRequest
${CDS_MSG_CMD_REQ_ACK}         ${16}     # 0016 CommandRequestACK
${CDS_MSG_CMD_RESULT}          ${17}     # 0017 CommandResult
${CDS_MSG_CMD_RESULT_ACK}      ${18}     # 0018 CommandResultACK
${CDS_MSG_UPLOAD_REQ}          ${25}     # 0025 UploadRequest
${CDS_MSG_UPLOAD_REQ_ACK}      ${26}     # 0026 UploadRequestACK
${CDS_MSG_UPLOAD_RESULT}       ${27}     # 0027 UploadResult
${CDS_MSG_UPLOAD_RESULT_ACK}   ${28}     # 0028 UploadResultACK
${CDS_MSG_SUBS_DATA_REQ}       ${29}     # 0029 SubsDataRequest
${CDS_MSG_SUBS_DATA_REQ_ACK}   ${30}     # 0030 SubsDataRequestACK
${CDS_MSG_SUBS_DATA_RESULT}    ${31}     # 0031 SubsDataResult
${CDS_MSG_SUBS_DATA_RESULT_ACK}  ${32}   # 0032 SubsDataResultACK

# ════════════════════════════════════════════
# Result / Process State (규격 4~6장)
# ════════════════════════════════════════════
${CDS_RESULT_SC}          SC               # 성공
${CDS_RESULT_FA}          FA               # 실패
${CDS_PS_NORMAL}          ${1}             # ProcessState: Normal
${CDS_PS_ABNORMAL}        ${2}             # ProcessState: Abnormal

# ════════════════════════════════════════════
# Reason / Error 코드 (규격 10. 오류 메시지 일부)
# ════════════════════════════════════════════
${CDS_ERR_WRONG_HEADER}        ${11}     # Wrong Header
${CDS_ERR_WRONG_SIZE}          ${12}     # Wrong Size
${CDS_ERR_WRONG_DATA}          ${13}     # Wrong Data
${CDS_ERR_MISMATCH_TID}        ${14}     # Mismatch T-ID
${CDS_ERR_UNRECOG_MSG}         ${52}     # UnrecognizedMessage
${CDS_ERR_SYSTEM_FAILURE}      ${57}     # SystemFailure

# ════════════════════════════════════════════
# CommandRequest(0015) Body Code 정의 (업무 코드, 2자리)
#   Body 구조: svc_code(2) 별 가변 고정길이 레코드(총 327B).
#   채울 필드는 CdsHelper._CMD_LAYOUT(=레거시 clear() 순서)/_fill_command_fields(code) 참조.
#   필드 값은 'Send Command Request' 에 키워드 인자로 전달(mdn/new_mdn/min 기본값, 그 외 &{extra}).
# ════════════════════════════════════════════
${CDS_CODE_A1}      A1     # 신규
${CDS_CODE_C1}      C1     # 기기변경
${CDS_CODE_C2}      C2     # 신호방식변경
${CDS_CODE_C3}      C3     # 코드방식변경
${CDS_CODE_C4}      C4     # 이용종류변경
${CDS_CODE_C5}      C5     # 기기대체 (A/S)
${CDS_CODE_D2}      D2     # 호출번호해지
${CDS_CODE_D3}      D3     # 호출번호신청
${CDS_CODE_D5}      D5     # 번호안내등록
${CDS_CODE_D4}      D4     # 번호안내해지
${CDS_CODE_E1}      E1     # 수용국전출
${CDS_CODE_E2}      E2     # 수용국전입
${CDS_CODE_F1}      F1     # 일시정지
${CDS_CODE_F2}      F2     # 일시정지해제
${CDS_CODE_F3}      F3     # 사용정지
${CDS_CODE_F4}      F4     # 사용정지해제
${CDS_CODE_F5}      F5     # 휴지
${CDS_CODE_F6}      F6     # 휴지해제
${CDS_CODE_I1}      I1     # 부가서비스변경
${CDS_CODE_I2}      I2     # 부가서비스신청
${CDS_CODE_I3}      I3     # 부가서비스해지
${CDS_CODE_M1}      M1     # 명의변경
${CDS_CODE_Y3}      Y3     # Voice Prompt 변경
${CDS_CODE_Y4}      Y4     # Password Reset
${CDS_CODE_Y5}      Y5    # 교환기등록정보 검색
${CDS_CODE_G1}      G1     # 정보변경 (필드 집합은 A1 과 동일 — 2026-08-03 확인)
${CDS_CODE_Z1}      Z1     # 직권해지
${CDS_CODE_Z2}      Z2     # 가입해지
${CDS_CODE_1X}      1X     # HFC 서비스 가입
${CDS_CODE_1Y}      1Y     # HFC 서비스 해지

# ── 쿠폰 / 옵션 계열 업무 코드 ──────────────────────────────────
# 가입자 서비스 테이블(${CDS_DB_TBL_SERVICE})에 반영되는 것은 앞의 코드들과 같다.
# 다른 점은 **가입 계열 3개(K1/K5/Y9)가 예약 큐에 후속 예약을 함께 건다**는 것이다
# — 쿠폰은 유효기간이 끝나면 만료돼야 하므로 PG.RDS 가 그때까지 들고 있는다.
# 근거: PG SDM/Syncer/Syncer.cpp SyncReservedJobTBL() 의 jobCode 분기.
#
#   K1 → 예약 큐 JOB_CODE='K3'   K5 → 'K7'   Y9 → 'Y6' (COUPON_TYPE 숫자면 'Y8')
#
# ★ 인입 코드와 예약 큐 적재 코드가 다르다. K3/K7 은 인입 업무 코드이면서 동시에
#   K1/K5 가 만들어 넣는 예약 코드이기도 하다.
${CDS_CODE_Y9}      Y9     # Data(Zone) 부가서비스(쿠폰) 사용시점 알림 → 예약 큐에 Y6
${CDS_CODE_K1}      K1     # Data(Time) 쿠폰 가입      → 예약 큐에 K3
${CDS_CODE_K2}      K2     # Data(Time) 쿠폰 해지
${CDS_CODE_K3}      K3     # Data(Time) 쿠폰 만료
${CDS_CODE_K4}      K4     # Data(Time) 쿠폰 취소
${CDS_CODE_K5}      K5     # Data(Time) 3Mbps 쿠폰 가입 → 예약 큐에 K7
${CDS_CODE_K6}      K6     # Data(Time) 3Mbps 쿠폰 해지
${CDS_CODE_SS}      SS     # 0플랜 옵션(3시간 프리) 가입
${CDS_CODE_ST}      ST     # 0플랜 옵션(3시간 프리) 해지

# ── SBI Noti 가 나가지 않는 업무 코드 ────────────────────────────
# **A1 / Z1 만 PCF 로 알림이 나가지 않는다. 나머지는 전부 나간다.**
# (2026-08-19 최초 지정에는 1Y 도 있었으나, 1Y 는 알림이 나가는 것으로 정정됐다 —
#  BSUBS 경유라 규칙 1 과도 맞는다)
# tests/cds/SPEC.md 의 "일부 전문은 PCF/PCRF 로 NOTI 하지 않는다" 가 가리키던 그 목록이다.
#
# `Verify SBI Noti Sent` 가 이 목록을 보고 판정할지 건너뛸지 정한다 — 그래서 목록이
# 바뀌면 **여기만 고치면 된다.** TC 는 자기 업무 코드를 넘기기만 한다.
#
# ※ 1X·1Y 는 여기 없다 — SNOTI→PCF 가입자 통보는 안 나가지만 BSUBS 가 SNOTI 를
#   깨워 알림이 나간다(docs/callflow/cds_callflow.md#cds-1x). 003/004 가 각각 판정한다.
@{CDS_NOTI_EXEMPT_CODES}    ${CDS_CODE_A1}    ${CDS_CODE_Z1}

# ── 알림을 만드는 프로세스 — 업무 코드 + HFC 가입 상태로 갈린다 ──
# (2026-08-19 지정) 세 규칙을 **위에서부터 차례로** 적용한다.
#
#   1) 1X / 1Y                        → 무조건 BSUBS 경유
#   2) HFC 가입 상태 + D3/C1/G1/Z1    → BSUBS 경유
#   3) 그 외 전부                      → SDM 경유
#
# 알림이 나가는지 여부가 아니라 **어느 프로세스가 만드는지**를 가르는 규칙이다.
# 같은 업무 코드라도 HFC 가입 여부에 따라 경로가 바뀌는 것이 요점 —
# 그래서 슈트는 ${CDS_HFC_SUBSCRIBED} 로 그 상태를 따라간다(1X 가 켜고 1Y 가 끈다).
#
# 진단에 쓴다. 알림이 안 오면 "어느 경로로 나갔어야 하는가" 가 실패 메시지에 찍히므로
# BSUBS 쪽(폴링·UPM 왕복)을 볼지 SDM 쪽을 볼지 바로 갈린다.
@{CDS_NOTI_BSUBS_ALWAYS}      ${CDS_CODE_1X}    ${CDS_CODE_1Y}
@{CDS_NOTI_BSUBS_IF_HFC}      ${CDS_CODE_D3}    ${CDS_CODE_C1}    ${CDS_CODE_G1}    ${CDS_CODE_Z1}

# HFC 가입 상태. 1X 가 ${TRUE} 로, 1Y 가 ${FALSE} 로 바꾼다(각 TC 가 Set Suite Variable).
# 슈트 순서상 003(1X) 전까지는 미가입, 003~004 사이만 가입, 004 뒤로는 다시 미가입이다.
${CDS_HFC_SUBSCRIBED}         ${FALSE}

# ════════════════════════════════════════════
# 테스트 데이터
# TODO: 실환경 명령어/가입자 데이터 값으로 교체
# ════════════════════════════════════════════
# CommandRequest body — 공통 5개 필드 (스펙: mdn / product_id / limitSubsFlag / produGenType / device_type)
# ${CDS_PROD_TYPE}/${CDS_DEVICE_TYPE} 는 전 코드 공용 기본값이다(02 / L — 실 G1 전문 값).
# 단말·망 필드는 아래 별도 블록에 있고, 둘 다 Send Command Request 기본 인자로 쓰인다.
#
# 가입자(MDN/MIN)는 CDS 슈트만 쓰므로 여기 직접 둔다 — 공용 variables.robot 의
# ${SUBS_*} 축은 두 노드 이상이 공유하는 값만 담는다.
${CDS_CMD_CODE}                ${CDS_CODE_A1}           # 기본 업무 코드 (신규 A1)
${CDS_MDN}                     01090010001              # mdn        (12자) — CDS 는 가입자가 다르다
${CDS_PROD_ID}                 NA00003479               # product_id (10자, prod_id)
${CDS_LIMIT}                   0                        # limitSubsFlag (1자, TODO: 실환경 값)
${CDS_PROD_TYPE}               02                       # produGenType  (2자) 01=3G 02=LTE 03=5G
# G1 produGenType 변형 TC(TC-CDS-016 ~ 017)가 쓰는 값. 기본값(${CDS_PROD_TYPE})은 건드리지 않는다.
${CDS_PROD_TYPE_01}            01                       # 3G — TC-CDS-016
${CDS_PROD_TYPE_03}            03                       # 5G — TC-CDS-017
${CDS_DEVICE_TYPE}             L                        # device_type   (1자) W=3G L=LTE N=NSA S=SA (Null=LTE)
# C1 devceType 변형 TC(TC-CDS-011 ~ 014)가 쓰는 값. 기본값(${CDS_DEVICE_TYPE})은 건드리지 않는다.
${CDS_DEVICE_TYPE_W}           W                        # 3G  — TC-CDS-011
${CDS_DEVICE_TYPE_L}           L                        # LTE — TC-CDS-012 (기본값과 같다)
${CDS_DEVICE_TYPE_S}           S                        # SA  — TC-CDS-013
${CDS_DEVICE_TYPE_N}           N                        # NSA — TC-CDS-014
# 코드별 추가 필드 (Send Command Request &{extra} 로 전달)
${CDS_NEW_MDN}                 01090010002              # new_mdn (D3 번호변경 신규 번호, TODO: 실환경 예비 번호)
${CDS_MIN}                     1090010001               # min     (10자, A1/D3 등)

# D3(번호변경) 이후 가입자를 가리키는 번호. Z1(해지)처럼 "현재 번호"로 보내야 하는
# 코드가 쓴다. 기본값은 원래 번호이고, TC-CDS-021(D3)이 성공하면 그 TC 가
# Set Suite Variable 로 ${CDS_NEW_MDN} 을 덮어쓴다.
# → D3 를 건너뛰거나 실패하면 기본값이 남아 **원래 번호로 해지**한다.
${CDS_ACTIVE_MDN}              ${CDS_MDN}               # 현재 유효 MDN (D3 성공 시 new_mdn 으로 교체)
${CDS_NEW_MIN}                 1090010002               # new_min (C1 기기변경 시)
${CDS_NEW_DEVICE_MODEL}        S928                     # termModelCode(4) — C1 기기변경 후 단말 모델코드
${CDS_NEW_OS_VER}              15                       # osVer(2)         — G1 정보변경 후 OS 버전
${CDS_SUBS_MIN}                01100001234              # SubsData 요구 MIN (011+XXXX+YYYYY)

# ── 예약(쿠폰) 계열 필드 — Y9 / K1~K6 / SS / ST ─────────────────
# 필드 집합은 시뮬레이터 GenCds.py gen() 의 각 분기에서 뽑았다(2026-08-10 대조).
#   Y9       : mdn limit zone_code start_time coupon_type coupon_pin
#   K1/K5    : mdn limit start_time coupon_type coupon_pin coupon_category
#   K2/K3/K4/K6 : mdn limit coupon_pin
#   SS/ST    : mdn limit start_time coupon_type
#
# ★ 이름이 START 지만 **쿠폰 종료 시각(couponStopTime)**이다. PG 소스로 확정했다.
#     SDM/SubsProcessing/SubsProcessing.cpp  ValidationCheck()
#       _startT = GetOrderDataByName("REAL_START_TIME")   // 시작
#       _endT   = GetOrderDataByName("START_TIME")        // 종료
#   쿠폰 시작 시각은 별도 필드 REAL_START_TIME(offset 143)이고, K1/K5 분기는 그것을
#   **선언하지 않는다** — 넘겨도 버려진다(91/92 만 쓴다). 그래서 쿠폰 가입에서
#   우리가 정하는 시각은 "언제 끝나는가" 하나뿐이다.
#   ※ 비거나 (시작 >= 종료)면 SDM 이 **조용히 건너뛴다** — 전문은 SC 인데 PDB 만
#     안 바뀐다. tests/cds/SPEC.md 함정 절 참조.
#
# ★ 그래서 이 값은 반드시 **미래**여야 한다.
#   K1/K5 가입은 서비스 행을 넣는 동시에 예약 큐에 만료(K3/K7) 예약을 건다. PG.RDS 가
#   START_TIME 이 지난 예약을 집어 실행하므로, 과거 시각을 넣으면 **가입하자마자 만료가
#   실행돼** 서비스 행이 사라진다 → 가입 판정(TC-CDS-018)이 이유 없이 실패한다.
#   이 값이 과거가 되면 여기를 먼저 볼 것.
${CDS_START_TIME}              203712312359             # 쿠폰 종료 시각 YYYYMMDDHH24MI (미래여야 함)

# ── START_TIME 을 현재 시각 기준으로 잡고 싶을 때 ───────────────
# 위 고정값 대신 **실행 시각 + N분**으로 잡는다. Suite Setup 의
# `Resolve CDS Start Time` 이 셋을 한꺼번에 다시 계산한다 —
#   ${CDS_START_TIME}(12자리) / ${CDS_LIMIT_VALID_TIME}(14자리) / ${CDS_DB_TPID_SS}('SS_'+12자리)
# **셋이 같이 바뀌어야 한다.** 아래 둘은 위 값에서 파생되는데 임포트 시점에 한 번
# 계산되므로, START_TIME 만 바꾸면 PDB 판정이 옛 값으로 조회해 전부 0건이 된다.
#
# ★ **오프셋은 반드시 양수여야 한다.** K1/K5 가입은 서비스 행을 넣는 동시에 예약 큐에
#   만료(K3/K7)를 건다. PG.RDS 는 START_TIME 이 지난 예약을 집어 실행하므로, 0이나
#   음수면 **가입하자마자 만료돼** 018(K1)의 가입 판정이 이유 없이 실패한다.
#   전문 형식이 분까지만 담아(초 자리가 없다) 0 이면 이번 분이 이미 시작돼 있다.
#   그래서 기본을 넉넉히 60분 뒤로 둔다.
#
#   bash run_tests.sh cds --start-now        # 실행 시각 + ${CDS_START_TIME_OFFSET_MIN}분
#   python -m robot --variable CDS_START_TIME_MODE:now #                   --variable CDS_START_TIME_OFFSET_MIN:120 tests/cds/
#
# ※ 만료를 보는 TC(TC-CDS-020)는 이 설정과 무관하다 — 그 TC 는 자기가
#   `Current CDS Start Time ${CDS_K3_START_OFFSET_MIN}` 으로 따로 만든다.
${CDS_START_TIME_MODE}         fixed                    # fixed(위 고정값) | now(실행 시각 기준)
${CDS_START_TIME_OFFSET_MIN}   ${60}                    # now 일 때 더할 분. **양수여야 한다**

# 만료 TC(TC-CDS-020)는 위 고정값 대신 **현재 시각 기준**으로 보낸다 — 유효기간이 찬 쿠폰을
# 다뤄야 하기 때문이다. 그 시각을 현재에서 몇 분 옮길지가 이 값이다(`Current CDS Start Time`).
#   0  = 지금. 이번 분이 이미 시작돼 있어 PG.RDS 가 곧 만료 예약을 집어간다.
#   양수 = 그만큼 뒤. RDS 가 먼저 지워버려 가입 확인이 실패하면 1~2 로 올려 여유를 준다.
#   음수 = 그만큼 전. 이미 지난 예약으로 만들고 싶을 때.
# 전문 형식이 분까지만 담아서 단위가 분이다(초 자리가 없다).
${CDS_K3_START_OFFSET_MIN}     ${0}                     # 만료 TC(020)의 START_TIME 오프셋(분)

# 만료를 **기다리는** 시간. 만료는 도구가 시키는 것이 아니라 PG.RDS 가 예약 큐를
# 폴링해서 하는 일이라, 전문 반영(${CDS_DB_WAIT}=10s)과는 시간 척도가 다르다.
# RDS 폴링 주기보다 넉넉해야 한다 — 짧으면 만료가 정상인데도 TC 가 실패한다.
${CDS_EXPIRE_WAIT}             2 min                    # 만료 대기 총 시간 (PG.RDS 폴링)
${CDS_EXPIRE_WAIT_INTERVAL}    10s                      # 만료 재조회 간격

# 판정 기준표의 $LIMIT_VALID_TIME — 서비스 테이블 LIMIT_VALID_TIME 컬럼의 기대값이다.
# 전문의 START_TIME 에서 나오지만 **폭이 다르다.**
#
#   전문 START_TIME    : 12자리 YYYYMMDDHH24MI      (T_5G_CDS_ORDER_CFG ID=25,
#                                                    SUBTITLE 이 LIMIT_VALID_TIME)
#   DB LIMIT_VALID_TIME: CHAR(14) YYYYMMDDHH24MISS  ← 뒤에 초 '00' 이 붙는다
#
# ★ 그래서 ${CDS_START_TIME} 을 그대로 비교하면 **안 맞는다.** CHAR 는 고정폭이라
#   12자리로 조회하면 가입 판정(K1/K5/Y9)만 0건이 나와 실패한다. 이 변수를 쓸 것.
#   컬럼 타입은 tests/cds/SPEC.md 의 T_5G_SUBS_SERVICE 스키마 절 참조.
${CDS_LIMIT_VALID_TIME}        ${CDS_START_TIME}00      # 14자리 (전문 12자리 + 초 '00')

# SS 의 TIME_PERIOD_ID 는 **'SS_' 접두 + 전문 START_TIME(12자리)** 이다.
#   예) SS_203712312359
#
# ★ 기준표 표기가 TIME_PERIOD_ID(SS_$LIMIT_VALID_TIME) 이라 K1 행의
#   LIMIT_VALID_TIME($LIMIT_VALID_TIME) 과 같은 값(14자리)으로 읽기 쉬운데 **아니다.**
#   같은 토큰이지만 SS 쪽은 초 '00' 이 붙지 않은 12자리 원본이 들어간다
#   (2026-08-11 실값 확인). 위 ${CDS_LIMIT_VALID_TIME} 을 붙이면 14자리가 되어 안 맞는다.
${CDS_DB_TPID_SS}              SS_${CDS_START_TIME}     # SS TIME_PERIOD_ID (접두 + 12자리)

# COUPON_TYPE='T' 는 Y9 의 분기를 가른다 — 'T' 면 예약 큐에 Y6, 숫자면 Y8 이 들어간다.
# TC 는 Y6 을 기대하므로 'T' 로 고정한다.
${CDS_COUPON_TYPE}             T                        # coupon_type(2)
# COUPON_CATEGORY 는 K1/K5 에서 'T'(Time) 또는 'P'(Period) 가 아니면 Syncer 가
# Invalid 로그를 남기고 **예약을 넣지 않는다** → 반드시 T 나 P 여야 한다.
${CDS_COUPON_CATEGORY}         T                        # coupon_category(1) T=Time P=Period
${CDS_ZONE_CODE}               0002                     # zone_code(4) → 예약 큐 ZONE_SVC_CODE

# COUPON_PIN 은 업무별로 **다른 값을 쓴다.**
# 쿠폰 행이 서비스 테이블에서 `MDN + SVC_ID + CNUM(=핀)` 으로 식별되고, 해지·만료·취소
# (K2/K3/K4/K6)가 모두 그 조합으로 지우기 때문이다 — 핀을 공유하면 한 TC 가 지운 행을
# 다른 TC 가 자기 결과로 착각한다("0건"은 지워졌는지 원래 없었는지 구분하지 못한다).
${CDS_COUPON_PIN}              00000000020              # coupon_pin(11) 공용 기본값
${CDS_COUPON_PIN_Y9}           00000000091              # Y9 전용
${CDS_COUPON_PIN_K1}           00000000011              # K1 가입 → K2 해지 쌍 전용
${CDS_COUPON_PIN_K3}           00000000031              # 만료 검증 전용 (020 이 K1 로 먼저 가입)
${CDS_COUPON_PIN_K4}           00000000041              # K4 취소 검증 전용 (TC 안에서 K1 로 먼저 가입)
${CDS_COUPON_PIN_K5}           00000000051              # K5 가입 → K6 해지 쌍 전용
${CDS_ADDR}                    서울특별시 강남구 테헤란로 123      # addr (1X HFC 가입 시, 170byte, 전문은 EUC-KR 로 변환, TODO: 실환경 값)
#${CDS_ADDR}                    가나다라마바사아자타가나다라마바사아자타가나다라마바사아자타가나다라마바사아자타가나다라마바사아자타가나다라마바사아자타가나다라마바사아자타가나다라마바사아자타가나다라마

# ════════════════════════════════════════════
# PDB 조회 (전문 반영 판정) — ODBC / pyodbc
#
# CommandResult(0017)는 Body 내용과 무관하게 SC 를 주므로, 전문이 실제로 가입자
# 테이블에 반영됐는지는 PDB 를 봐야 판정된다(tests/cds/SPEC.md "도구 관점에서의 함의").
#
# 대상 DB 는 환경에 따라 골디락스 또는 알티베이스다.
# ★ 접속 문자열을 채우지 않으면 **슈트 전체가 서지 않는다**(Suite Setup 에서 붙는다).
#    config/env/<env>.py 에서 오버라이드하는 것이 정석이다.
#
# ════════════════════════════════════════════
# ★ 접속 문자열은 여기 없다 — variables.robot 의 ${PDB_CONNSTR} 하나다.
#   RTS 와 같은 DB 라 두 벌로 두면 한쪽만 고쳐 어긋난다.

# 기본값은 공용 ${PDB_TIMEOUT} / ${PDB_AUTOCOMMIT}(variables.robot)이다.
# 구 이름으로 덮어도 계속 먹는다(예: --variable CDS_DB_TIMEOUT:10).
${CDS_DB_TIMEOUT}         ${PDB_TIMEOUT}      # 접속·쿼리 타임아웃(초)

# 트랜잭션 자동 커밋. **기본은 끔(${FALSE})**
# 나중에 TC가 끝나면 Rollback 할지 결정 필요
${CDS_DB_AUTOCOMMIT}      ${PDB_AUTOCOMMIT}

# ── 조회 동작 ────────────────────────────────────────────────────
# 환경변수 : export GOLDILOCKS_HOME=/PG/goldilocks_home
#
# 바인딩·인코딩에는 변수가 없다. 둘 다 손잡이를 없앴다.
#   · 바인딩 : `?` 파라미터 바인딩 **고정**. setinputsizes 로 SQLDescribeParam 호출을
#              피한다. 리터럴 모드와 ${CDS_DB_BIND} 는 제거됐다.
#   · 인코딩 : ${PDB_CONNSTR} 의 **CHARSET=** 으로 지정한다 (골디락스는 UHC).
#              pyodbc 쪽 setencoding/setdecoding(구 ${CDS_DB_ENCODING})은 제거됐다.
#
# ★ 둘 다 예전에 ('HY000', 'The driver did not supply an error!') 의 원인으로 지목된
#   자리다(골디락스, 2026-08-06). 그 증상이 다시 나오면 CHARSET 값을 먼저 의심할 것 —
#   폴백이 없으므로 조회는 그대로 실패한다. 상세는 tests/cds/SPEC.md 의 함정 절.


# 반영 대기 — PG.SDM 이 T_CDS_ORDER_HIST 를 주기적으로 폴링해 가입자 테이블에
# 반영하므로, CommandResult(0017) 수신 시점에는 아직 반영 전일 수 있다.
# 그래서 조회를 한 번만 하지 않고 아래 시간 동안 재시도한다.
#
# 시간 축이 둘이다. ResultAck(0018) 송신 직후부터 세면:
#   ┌ SETTLE ┬─ WAIT (INTERVAL 간격 재조회) ─────────────┐
#   ResultAck   1차 조회                              판정 종료
#
# SETTLE : **첫 조회 전에 무조건 쉬는 시간.** 반영이 시작되기도 전에 조회해서
#          "없음"을 보고 재시도 루프를 도는 낭비를 줄인다. 0 또는 0s 면 안 쉰다.
#          업무 코드마다 반영이 더 느리면 TC 에서 settle= 로 덮어쓸 수 있다
#          (예: Verify Zone Service Subscribed In PDB    ${mdn}    settle=10s).
# WAIT   : SETTLE 이 끝난 뒤 재조회를 반복하는 총 시간. **SETTLE 과 별개로 센다**
#          — 최대 대기는 SETTLE + WAIT 다.
${CDS_DB_SETTLE}          1s               # ResultAck 수신 → 1차 조회까지의 대기
${CDS_DB_WAIT}            10s              # 반영 대기 총 시간 (SETTLE 이후)
${CDS_DB_WAIT_INTERVAL}   2s               # 재조회 간격

# 조회 대상 테이블 / 서비스 ID
${CDS_DB_TBL_PROFILE}     T_5G_SUBS_PROFILE
${CDS_DB_TBL_SERVICE}     T_5G_SUBS_SERVICE
${CDS_DB_SVC_DATA_USAGE}      DATA_USAGE_LEVEL
${CDS_DB_SVC_DATA_USAGE_2}    DATA_USAGE_LEVEL_2

# 업무 코드별 판정에 쓰는 컬럼 값 (2026-08-07 지정)
${CDS_DB_SVC_ZONE_D}          ZONE_SVC_D               # 1X 가입 / 1Y 해지 대상 SVC_ID
${CDS_DB_SVC_YOUNG_HARM}      YOUNG_HARM_INFO_BLOCK    # I2 신청 / I3 해지 대상 SVC_ID
${CDS_DB_SVC_TYPE_D}          D                        # 1X 의 SVC_TYPE
${CDS_DB_SVC_TYPE_N}          N                        # I2 의 SVC_TYPE
${CDS_DB_LIMIT_FLAG}          Y                        # I2 의 LIMIT
# ${CDS_DB_TIME_PERIOD_ID}(I2, 값 56) 는 판정 WHERE 절에서 뺐다 — 더 이상 안 쓴다.

# COUNT 조회 SQL — `?` 는 pyodbc 바인딩 자리표시자다(값을 문자열로 잇지 않는다)
${CDS_DB_SQL_PROFILE}     SELECT COUNT(*) FROM ${CDS_DB_TBL_PROFILE} WHERE MDN = ?
${CDS_DB_SQL_SERVICE}     SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ?
# 해지(Z1) 판정용 — SVC_ID 를 가리지 않는다. 서비스 행이 **하나라도** 남아 있으면
# 해지가 덜 된 것이므로, 특정 SVC_ID 두 개만 보는 위 SQL 로는 부족하다.
${CDS_DB_SQL_SERVICE_ANY}    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ?
# 세션 사전 적재 확인용 — 넣었든 이미 있었든 1건 이상이어야 한다.
${CDS_DB_SQL_SESSION}     SELECT COUNT(*) FROM ${CDS_DB_TBL_SESSION} WHERE SM_POLICY_ID = ?

# ── 사전 확인 (Suite Setup) — 두 대상 번호의 잔존 데이터 ────────
# 슈트는 002(A1)로 가입자를 새로 만드는 것을 전제로 돈다. 앞선 실행이 중간에
# 끊겨 행이 남아 있으면 판정이 흔들린다.
#   · "1건 이상" 판정(003/005/018…)은 잔존 행을 자기 결과로 착각한다
#   · "0건" 판정(004/006/019…)은 잔존 행 때문에 실패한다
#   · 쿠폰 계열은 핀이 겹치면 앞 실행이 넣은 행을 지운 것으로 오인한다
# 그래서 들어가기 전에 세어 보고, 0이 아니면 어떻게 할지 정한다.
#
# ★ 세션 표는 **판단에 넣지 않는다** — Suite Setup 이 직접 심는 것이라 0이 아닌
#   것이 정상이다. 상태를 같이 보여 주기 위해 세기만 한다.
${CDS_DB_SQL_PRE_RESERVED}    SELECT COUNT(*) FROM ${CDS_DB_TBL_RESERVED} WHERE MDN IN (?, ?)
${CDS_DB_SQL_PRE_SERVICE}     SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN IN (?, ?)
${CDS_DB_SQL_PRE_PROFILE}     SELECT COUNT(*) FROM ${CDS_DB_TBL_PROFILE} WHERE MDN IN (?, ?)
${CDS_DB_SQL_PRE_SESSION}     SELECT COUNT(*) FROM ${CDS_DB_TBL_SESSION} WHERE MDN IN (?, ?)

${CDS_PRECHECK}           ${TRUE}          # 사전 확인 수행 여부

# 잔존 행이 있을 때 무엇을 할지. **기본은 리포트만 하고 그대로 진행한다.**
#   report  네 표의 건수를 찍고 진행한다 (기본). 잔존 행이 있으면 WARN 을 한 줄 남긴다.
#           `warn` 은 같은 뜻의 옛 이름이다.
#   fail    Fatal Error 로 슈트를 세운다 (깨끗한 상태를 강제하고 싶을 때)
#   ask     대화창으로 계속/중단을 묻는다
#           ★ Tkinter 창이라 **화면이 없는 환경(SSH 등)에서는 못 쓴다.** 그 경우
#             중단되며 어떤 플래그를 쓰라고 알려 준다.
#
#   bash run_tests.sh cds --precheck-fail    # 잔존 데이터면 중단
#   bash run_tests.sh cds --precheck-ask     # 물어보게 하기 (화면이 있을 때)
#   bash run_tests.sh cds --no-precheck      # 확인 자체를 생략
${CDS_PRECHECK_MODE}      report

# ── 종료 시 정리(cleanup, Suite Teardown) — 두 대상 번호의 행 삭제 ──────
# 매 실행이 002(A1)로 새로 가입시키는 것을 전제로 한다. 위 "사전 확인"은 잔존
# 행을 **찾기만** 하지 지우지는 않는다 — 이 옵션은 슈트가 끝날 때 실제로 지워서
# **다음 실행이 잔존 데이터 없이 시작**하게 한다.
#
# ★ 대상은 ${CDS_DB_TBL_PROFILE} · ${CDS_DB_TBL_SERVICE} · ${CDS_DB_TBL_SESSION}
#   셋이다(2026-09-30 세션 표 추가). 예약 큐(${CDS_DB_TBL_RESERVED})만 이 옵션의
#   범위 밖이다 — 지우지 않는다.
#
# ${PDB_CONNSTR_2} 로 두 번째 DB 가 붙어 있으면(${CDS_DB_CONN_2}) **그쪽도 같이**
# 지운다 — 세션 이중 적재(Ensure CDS Session In PDB)와 같은 정책이다.
#
#   bash run_tests.sh cds --no-cleanup   # 껐다 — 기존처럼 행이 남는다
#   bash run_tests.sh cds --cleanup      # 켰다 (기본값과 같음, 명시용)
${CDS_CLEANUP_ON_TEARDOWN}    ${TRUE}    # Suite Teardown 에서 PROFILE/SERVICE/SESSION 삭제 여부

# 시작 시 미처리 예약 완료 처리 — Suite Setup(사전 확인 뒤)이 두 대상 번호의
# ${CDS_DB_TBL_RESERVED} 중 STATUS='N'(RDS 가 아직 집지 않은 대기) 행을 'E'(RDS 정상 종료와
# 같은 값)로 바꾼다. 앞선 실행이 남긴 대기 예약을 RDS 가 이번 실행 중에 뒤늦게 처리해
# 이번 TC 의 쿠폰을 지우거나 판정을 흐리는 것을 막는다. 행은 지우지 않는다(이력 보존).
# STATUS 값(RDS_5G.vGL/SDM_5G.vGL 소스): N 대기 · E 종료 처리 · R 시작 처리(92) ·
#   D 중복 건너뜀 · T 해지(K2/K6) · C 취소 · Y 쿠폰 반복.
#   bash run_tests.sh cds --no-rsv-close   # 끈다
${CDS_RSV_CLOSE_PENDING}       ${TRUE}
${CDS_RSV_CLOSED_STATUS}       E
${CDS_DB_SQL_CLOSE_PENDING_RSV}    UPDATE ${CDS_DB_TBL_RESERVED} SET STATUS = ? WHERE MDN IN (?, ?) AND STATUS = 'N'

${CDS_DB_SQL_DELETE_SERVICE}    DELETE FROM ${CDS_DB_TBL_SERVICE} WHERE MDN IN (?, ?)
${CDS_DB_SQL_DELETE_PROFILE}    DELETE FROM ${CDS_DB_TBL_PROFILE} WHERE MDN IN (?, ?)
${CDS_DB_SQL_DELETE_SESSION}    DELETE FROM ${CDS_DB_TBL_SESSION} WHERE MDN IN (?, ?)

# 1X(HFC/ZONE 가입) — SVC_ID + SVC_TYPE + JOB_CODE 를 모두 만족하는 행이 1건 이상이어야 한다.
# 해지(1Y) 판정은 위 ${CDS_DB_SQL_SERVICE}(MDN+SVC_ID) 를 그대로 쓰고 0 을 기대한다.
${CDS_DB_SQL_SERVICE_1X}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ? AND SVC_TYPE = ? AND JOB_CODE = ?

# I2(부가서비스신청) — 조건이 5개다. LIMIT 은 **예약어와 겹쳐 큰따옴표로 감쌌다**
# (골디락스/알티베이스 모두 LIMIT 절이 있다). 큰따옴표 식별자는 대소문자를 구분하므로
# 컬럼이 대문자로 만들어져 있어야 맞는다 — 안 맞으면 "컬럼 없음"으로 실패한다.
# 그때는 따옴표를 빼 보고, 그래도 구문 오류면 실제 컬럼명을 확인할 것.
# 해지(I3) 판정은 ${CDS_DB_SQL_SERVICE}(MDN+SVC_ID) 로 0 을 기대한다.
# ★ TIME_PERIOD_ID 는 WHERE 절에서 뺐다(2026-09-29) — 판정 조건에서 제외.
${CDS_DB_SQL_SERVICE_I2}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ? AND SVC_TYPE = ? AND JOB_CODE = ? AND "LIMIT" = ?

# C1/G1/D3 — 업무 수행 **전후의 SVC_ID 별 행 수가 같아야** 한다.
#   전: MDN 의 모든 서비스 행을 SVC_ID 로 묶어 센다
#   후: 같은 집계를 **그 업무 코드로 적재된 행만** 대상으로 다시 낸다
# 즉 "기존 서비스가 하나도 빠짐없이 이번 업무 코드로 다시 쓰였는가" 를 본다.
${CDS_DB_SQL_SERVICE_GROUP}
...    SELECT SVC_ID, COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? GROUP BY SVC_ID
${CDS_DB_SQL_SERVICE_GROUP_JOB}
...    SELECT SVC_ID, COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND JOB_CODE = ? GROUP BY SVC_ID

# ── 쿠폰/옵션 계열 (Y9 / K1~K6 / SS / ST) ────────────────────────
# 판정 기준은 2026-08-10 에 지정된 표를 그대로 옮긴 것이다.
#
# **주 판정 대상은 가입자 서비스 테이블(${CDS_DB_TBL_SERVICE})이다.**
# K1/K5/Y9 만 예약 큐(${CDS_DB_TBL_RESERVED}) 적재를 **추가로** 본다 — 가입과 동시에
# 만료/사용시점 예약이 걸리기 때문이다.
#
#   코드  동작                    서비스 테이블            예약 큐
#   ----  ----------------------  ----------------------  ---------------
#   K1    Data(Time) 쿠폰 가입    R17 저장 (K1/113/1)      JOB_CODE=K3
#   K2    Data(Time) 쿠폰 해지    R17 삭제 (핀)            —
#   K3    Data(Time) 쿠폰 만료    R17 삭제 (핀)            —
#   K4    Data(Time) 쿠폰 취소    R17 삭제 (핀)            —
#   K5    3Mbps 쿠폰 가입         R17 저장 (K5/0/2)        JOB_CODE=K7
#   K6    3Mbps 쿠폰 해지         R17 삭제 (핀)            —
#   Y9    Zone 쿠폰 사용시점 알림 ZONE_SVC_B 저장 (Y9/25/0) JOB_CODE=Y6
#   SS    0플랜 3시간프리 가입    TIME_SVC_I 저장 (SS/0)   —
#   ST    0플랜 3시간프리 해지    TIME_SVC_I 삭제          —
#
# ★ K2/K3/K4/K6 은 판정 기준이 **완전히 같다**(MDN+R17+CNUM 삭제). 서로 구분되지
#   않으므로 각 TC 는 자기 핀으로 가입을 먼저 만든 뒤 지워지는 것을 봐야 한다.
${CDS_DB_SVC_COUPON}          R17          # K1~K6 쿠폰 SVC_ID
${CDS_DB_SVC_ZONE_B}          ZONE_SVC_B   # Y9 SVC_ID (1X 의 ZONE_SVC_D 와 다르다)
${CDS_DB_SVC_TIME_I}          TIME_SVC_I   # SS/ST SVC_ID

# K1/K5 의 SVC_TYPE 은 I2 와 같은 'N' 이라 위 ${CDS_DB_SVC_TYPE_N} 을 재사용한다.
${CDS_DB_SVC_TYPE_Z}          Z            # Y9 SVC_TYPE
${CDS_DB_SVC_TYPE_T}          T            # SS SVC_TYPE

# TIME_PERIOD_ID / LIMIT — 코드마다 다르다. LIMIT 은 I2 의 'Y' 와 달리 숫자다.
# K1 의 TIME_PERIOD_ID(113, 위 코멘트 표 참조)는 WHERE 절에서 뺐다(2026-09-29) —
# ${CDS_DB_SQL_SERVICE_COUPON} 이 더 이상 안 본다. K5 도 같은 SQL 을 쓴다.
${CDS_DB_TPID_K5}             0            # K5 TIME_PERIOD_ID (미구현, 참고용)
${CDS_DB_TPID_Y9}             25           # Y9 TIME_PERIOD_ID
${CDS_DB_LIMIT_K1}            1            # K1 LIMIT
${CDS_DB_LIMIT_K5}            2            # K5 LIMIT
${CDS_DB_LIMIT_Y9}            0            # Y9 LIMIT
${CDS_DB_LIMIT_SS}            0            # SS LIMIT
${CDS_DB_CNUM_SS}             0            # SS CNUM (쿠폰이 아니라 0 고정)

# ※ 시간 컬럼은 전부 판정에 들어가 있는데 **폭이 서로 다르다.**
#    K1/K5/Y9 : LIMIT_VALID_TIME = START_TIME + 초 '00'  → 14자리
#    SS       : TIME_PERIOD_ID   = 'SS_' + START_TIME     → 접두 + 12자리
#    기준표가 둘 다 $LIMIT_VALID_TIME 으로 표기해 헷갈리는 자리다.

# 예약 큐 — 테이블 이름이 LTE 와 SA 가 다르다(tests/cds/SPEC.md "LTE / SA 차이"):
#   LTE = T_RESERVED_JOB   /   SA(5G) = T_5G_RESERVED_JOB
# 이 슈트는 가입자 테이블을 T_5G_* 로 보고 있으므로 SA 쪽 이름을 기본값으로 둔다.
${CDS_DB_TBL_RESERVED}        T_5G_RESERVED_JOB

# 인입 업무 코드 → 예약 큐에 실제로 적재되는 JOB_CODE (같지 않다!)
# PG SDM/Syncer/Syncer.cpp SyncReservedJobTBL() 의 INSERT 문에서 확인했다.
${CDS_DB_RSV_JOB_K1}          K3       # K1 가입 → 만료(K3) 예약
${CDS_DB_RSV_JOB_K5}          K7       # K5 가입 → 만료(K7) 예약
${CDS_DB_RSV_JOB_Y9}          Y6       # Y9 + COUPON_TYPE='T' → Y6 (숫자 권종이면 Y8)

# ── 쿠폰 계열 판정 SQL ───────────────────────────────────────────
# 쿠폰 가입 (K1/K5) — 7개 조건. "LIMIT" 은 예약어라 큰따옴표로 감쌌다(I2 SQL 주석 참조).
# ★ TIME_PERIOD_ID 는 WHERE 절에서 뺐다(2026-09-29) — 판정 조건이 아니다.
${CDS_DB_SQL_SERVICE_COUPON}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ? AND SVC_TYPE = ? AND JOB_CODE = ? AND "LIMIT" = ? AND LIMIT_VALID_TIME = ? AND CNUM = ?

# Y9 — CNUM 을 걸지 않는 7개 조건.
${CDS_DB_SQL_SERVICE_ZONE_B}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ? AND SVC_TYPE = ? AND JOB_CODE = ? AND TIME_PERIOD_ID = ? AND "LIMIT" = ? AND LIMIT_VALID_TIME = ?

# SS — 7개 조건. 시간을 LIMIT_VALID_TIME 이 아니라 **TIME_PERIOD_ID 로 본다**
# (컬럼 자체는 있지만 SS 판정 기준에 들어 있지 않다 — 'SS_' 접두가 붙은 쪽을 본다).
${CDS_DB_SQL_SERVICE_OPTION}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ? AND SVC_TYPE = ? AND JOB_CODE = ? AND TIME_PERIOD_ID = ? AND "LIMIT" = ? AND CNUM = ?

# 쿠폰 해지/만료/취소 (K2/K3/K4/K6) — MDN + SVC_ID + CNUM 으로 0건.
# ST 해지는 CNUM 이 없으므로 기존 ${CDS_DB_SQL_SERVICE}(MDN+SVC_ID)를 그대로 쓴다.
${CDS_DB_SQL_SERVICE_CNUM}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_SERVICE} WHERE MDN = ? AND SVC_ID = ? AND CNUM = ?

# 예약 큐 적재 (K1/K5/Y9) — STATUS 는 걸지 않는다. 판정 기준표가 예약 건에 대해
# "시간 확인 필요"로만 남겨 둬 대기/실행 상태를 못 박을 근거가 없기 때문이다.
${CDS_DB_SQL_RESERVED_JOB}
...    SELECT COUNT(*) FROM ${CDS_DB_TBL_RESERVED} WHERE MDN = ? AND JOB_CODE = ? AND COUPON_PIN = ?

# ════════════════════════════════════════════
# 단말·망 필드 (코드 공용) — TODO: 실환경 값으로 교체
#
# A1(신규) / Z1(해지) / C1(기기변경) / G1(정보변경) / D3(번호변경) 이 같은 집합을 쓴다.
# A1 만 min·addSvc 를 추가로 쓴다. Command Download Flow 의 기본 인자로 올라가 있어
# 여기 값을 채우면 해당 필드를 선언한 모든 업무 코드에 반영된다.
#
# ※ 비어 있으면 해당 필드는 공백으로 전송되고, PG 는 그래도 SC 를 돌려준다
#    → 값을 채우지 않으면 이 필드들은 실질적으로 검증되지 않는다.
# ※ ${CDS_DEVICE_TYPE} / ${CDS_PROD_TYPE} 는 위 공통 블록에 있다(중복 정의 금지).
# ════════════════════════════════════════════
${CDS_NETWORK}                 10011       # netId(8)         WCDMA CDMA WiBro LTE 5G 순 플래그 (실 전문 값, 5자리 + 공백3)
# C1 netId 변형 TC(TC-CDS-008 ~ 010)가 쓰는 값. 규격표의 4자리(WCDMA CDMA WiBro LTE) 형식이다
# — 8B 필드에 공백 4칸이 붙어 나간다. 기본값(${CDS_NETWORK})은 건드리지 않는다.
${CDS_NETWORK_0011}            0011        # netId — TC-CDS-008
${CDS_NETWORK_0010}            0010        # netId — TC-CDS-009
${CDS_NETWORK_1001}            1001        # netId — TC-CDS-010
${CDS_TABLET_YN}               ${EMPTY}    # tabPcYn(1)       0=아니오 1=예
${CDS_OS_VER}                  ${EMPTY}    # osVer(2)
${CDS_DEVICE_MODEL}            ${EMPTY}    # termModelCode(4)
${CDS_CA}                      ${EMPTY}    # CA(1)            3=L3 4=L4 (실 전문은 그 밖의 값도 온다)
${CDS_APRF}                    ${EMPTY}    # aprfTermAttri(1) 0=APRF N/A 1=Support
${CDS_IMSI}                    ${EMPTY}    # IMSI(15)         450(MCC)+05(MNC)+국번호(5)+Serial(5)
# 아래 4개는 규격상 A1·Z1 필수(lteCatgy/5gCatgy 는 Default 10)지만
# 실 A1 전문에서 공백으로 관측됐다 → 임의로 채우면 실 전문과 어긋난다. 손잡이만 둔다.
${CDS_MVNO}                    ${EMPTY}    # mvnoCompa(1)
${CDS_MS_TYPE}                 ${EMPTY}    # catMsType(1)     0=해당없음 1=Cat.M1 2=Cat.M1+HDV
${CDS_CATEGORY_LTE}            ${EMPTY}    # lteCatgy(2)      규격 Default 10
${CDS_CATEGORY_5G}             ${EMPTY}    # 5gCatgy(2)       규격 Default 10

