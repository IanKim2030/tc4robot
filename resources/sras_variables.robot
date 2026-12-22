*** Settings ***
Documentation
...    SRAS(Session Detach) 슈트 변수 — 도구가 SRAS/NMC 클라이언트로 PG.SRAS(SRAS201)에 접속한다.
...
...    PG 설정값(포트·모드·DNN·DB 선택)은 기동 시 PG_V2.cfg 에서 읽는다(config/remote_settings.json,
...    Resolve SRAS Settings). 여기 값은 그 아래 기본값이다.
...    환경값(PKG_ID, 시험 MDN 대역)은 config/env/<env>.py 에만 둔다 — ${SRAS_PKG_ID} ${SRAS_MDN_BASE}.
...
...    상세: tests/sras/SPEC.md


*** Variables ***
# ── 접속 ─────────────────────────────────────────
${SRAS_PG_HOST}              ${PG_HOST}
${SRAS_PORT}                 6200        # PG_V2.cfg [SRAS] SRAS_PORT (원격 설정이 덮는다)
${SRAS_PROCESS}              SRAS201     # Suite Setup 이 pfmCLI 상태를 보고하고 Active 인지 확인한다
${SRAS_TIMEOUT}              10          # 응답 대기(초)
${SRAS_PROCESS_WAIT}         60          # RD 처리 완료(HR→HA 장벽) 대기(초) — MIN 999건 조회 포함
${SRAS_HEALTH_CHECK_TIME}    30          # [SRAS] HEALTH_CHECK_TIME — 이 시간 무수신이면 PG 가 끊는다
${SRAS_KEEPALIVE_INTERVAL}   10          # 도구가 HR 을 보내는 주기(초). HEALTH_CHECK_TIME 보다 작아야 한다
${SRAS_GROUP_ID}             ${EMPTY}    # 비우면 Suite Setup 이 HA 헤더의 GROUP_ID(PG 국사)를 쓴다

# ── PG 설정 (원격 설정 [SRAS]/[COMMON] 이 덮는다) ─────
${SRAS_MODE}                 SA          # [SRAS] MODE — 'SA' 가 아니면 NSA(LTE) 경로(T_SESSION_INFO + RBus)
${SRAS_OPTION}               Fail        # [SRAS] OPTION — NSA APN 필터 1 ims / 2 lte% / 3 둘 다 / A sos 제외 (그 밖은 아무것도 조회 안 함)
${SRAS_DNN_CFG}              ims         # [SRAS] DNN — SA 조회 대상 DNN 목록(콤마)
${SRAS_PCRF_SUPPORT}         N           # [COMMON] PCRF_SUPPORT — N: 조회 DB 골디락스 / Y: 알티베이스
${SRAS_ALTIBASE_USE}         N           # [COMMON] ALTIBASE_USE — Y: NOTI 를 알티베이스에도 INSERT

# ── 판정 ─────────────────────────────────────────
${SRAS_DB_WAIT}              10s         # 장벽 뒤 NOTI 행 조회 재시도 한도
${SRAS_DB_WAIT_INTERVAL}     1s
${SRAS_CLEANUP}              ${TRUE}     # Suite Setup/Teardown 에서 시험 MDN 대역 행 삭제

# ── 로그 판정 (이력 값 — T_SRAS_HIST 는 통계 DB 로 가서 PDB 로 못 본다) ─────
# 비우면 로그 판정 TC(020/021)는 건너뛴다. SSH 계정은 ${PG_SSH_USER}, 비밀번호는 PG_PWD_SSH.
${SRAS_LOG}                  /LOG/RT/SESSION.SRAS201.01.*
${SRAS_HIST_PATH}            /PG/SRAS_HIST    # [SRAS] SRAS_HIST_PATH 기본값 — SRAS_MIN 파일 경로 머리
${SRAS_LOG_WAIT}             10s

# ── 시딩 세션 값 (T_SMF_SESSION_INFO) ─────────────
${SRAS_DNN_5G}               5g.sktelecom.com
${SRAS_DNN_IMS}              ims
${SRAS_DNN_OUT}              internet    # [SRAS] DNN 에 없는 DNN — 삭제 대상 아님
${SRAS_SST}                  200
${SRAS_SD}                   000001
${SRAS_SD_2}                 000002
${SRAS_NODE_ID}              ROBOT-mp01-app01
${SRAS_NODE_ID_2}            ROBOT-mp02-app01

# ── NSA(LTE) 모드 — T_SESSION_INFO 시딩 · RBus 'D' 노티 송신 대상 ─────
# 송신 대상은 T_PCRF_CONN_LIST 행(config/db_seed/<env>.sql 의 PCF-ROBOT → ${TOOL_HOST}:8886)이다.
# SRAS201 은 그 목록을 기동 때만 읽는다. 8886 에는 RBus 브로커(nRBusMain)가 떠 있어야 송신이 성공한다.
${SRAS_NSA_PCRF_NAME}        PCF-ROBOT
${SRAS_NSA_PCRF_UNKNOWN}     PCF-NOTEXIST    # T_PCRF_CONN_LIST 에 없는 이름 — 송신 실패
${SRAS_NSA_HOST_PREFIX}      mp01.           # DESTINATION_HOST = mp01.<이름> (점 1개 → 두 번째 토큰이 송신 대상)
${SRAS_NSA_HOST_BAD}         a.mp01.PCF-ROBOT    # 점 2개 — TokenizeDestinationHost 가 실패해 송신하지 않는다
${SRAS_NSA_SERVICE_ID}       000001          # RBus 큐 매핑에 있는 SERVICE_ID

# ── 시험 MDN 배정 (${SRAS_MDN_BASE} + 4자리 번호) ──
# TC 끼리 겹치지 않게 번호 구간을 나눈다. 시딩하지 않은 번호는 세션이 없는 MIN 으로 쓴다.
#   0040~0659 : 소수 건 TC (TC 번호 × 20)
#   1000~1200 : 100/101건 그룹 분할 (TC-013/014)
#   2000~4999 : MIN 999/1000건 한도 (TC-017/018/023)
${SRAS_IDX_SMALL_STEP}       20
# MIN 이 '0' 으로 시작하는 경우 — PG.SRAS(141 실측)는 바꾸지 않고 MIN 그대로(0109006007)를 MDN 으로 조회한다
# (소스의 '앞 3자리 + 0 + 뒤 7자리' 규칙과 다름, 2026-12-08 로그 확인)
${SRAS_MIN_ZERO_LEAD}        0109006007
# 10자리가 아닌 MIN — PG 는 에러 로그만 남기고 계속 처리한다
${SRAS_MIN_BAD_LENGTH}       109006030

# ── PG.SRAS 응답 코드 ─────────────────────────────
${SRAS_RESULT_SUCCESS}       0000
${SRAS_RESULT_NO_SESSION}    1000
${SRAS_RESULT_GROUP_ID}      1002
${SRAS_RESULT_MSG_TYPE}      1003
