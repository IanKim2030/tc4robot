*** Settings ***
Documentation
...    SAD(Session Detach — OAM 명령) 슈트 변수. 도구가 PG 호스트에서 pfmCMD 를 실행해 PG.SAD(SAD201)를 움직인다.
...
...    [COMMON] PCRF_SUPPORT 는 기동 시 PG_V2.cfg 에서 읽는다(config/remote_settings.json, Resolve SAD Settings).
...    환경값(시험 MIN 대역)은 config/env/<env>.py 에만 둔다 — ${SAD_MIN_FIRST} ${SAD_MIN_LAST}.
...
...    상세: tests/sad/SPEC.md


*** Variables ***
# ── 트리거 (PG 호스트, ${PG_SSH_USER}) ─────────────
# 비대화형 SSH 는 .profile 을 읽지 않는다 — PATH 와 PKGID 를 잡으려고 먼저 읽는다.
# $PKGID 는 원격 셸이 펼친다(dev: PKGID=01). 뒤에 '<코드> D,<인자>' 가 붙는다.
${SAD_CMD_PREFIX}            . $HOME/.profile >/dev/null 2>&1; pfmCMD $PKGID 000002 020804 0
${SAD_CODE_MIN}              1002        # MIN 1건 — LTE 비 ims 세션 RBUS 노티
${SAD_CODE_LOCAL_LIST}       1003        # 파일의 MIN 목록 — LTE ims 세션 RBUS 노티 + HIST
${SAD_CODE_MIN_LIST}         1004        # 파일의 MIN 목록 — LTE 비 ims·sos 세션 RBUS 노티 + HIST (MIN 마다 1002 와 같은 처리)
${SAD_CODE_SMF}               1005        # MIN 1건 — 5G SMF 세션(설정 DNN) → T_PCF_SESSION_NOTI INSERT (RBUS·HIST 없음)
${SAD_CODE_SMF_LIST}          1006        # 파일의 MIN 목록 — 5G SMF 세션(설정 DNN) → NODE·DNN 별 T_PCF_SESSION_NOTI INSERT + HIST

# ── PG 설정 (원격 설정 [COMMON]·[SAD] 이 덮는다) ────
${SAD_PCRF_SUPPORT}          N           # N: 골디락스 조회 + V2000(MDN) 노티 / Y: 알티베이스 조회 + V1000(MIN)
${SAD_FILE_PATH}             ${EMPTY}    # [SAD] FILE_PATH — 1003 목록 파일 디렉터리 (dev 141: /PG/SAD)
${SAD_DNN}                   ims         # [SAD] DNN — 1005·1006 조회 DNN 목록(콤마, dev 141: ims,200,e2enotest.skt.com,5g.sktelecom.com)
${SAD_ALTIBASE_USE}          N           # [COMMON] ALTIBASE_USE — Y 면 노티를 알티베이스에도 넣는다(완료 줄 Altibase 건수)
${SAD_PKG_ID}                01          # SAD201 PKG_ID — config/env/<env>.py. T_GLOBAL_VAL PACKAGE_ID(01/11/51/61)를 정한다

# ── 1003 · 1004 · 1006 목록 파일 ──────────────────────────────────
${SAD_LIST_FILE_PREFIX}      ROBOT_SAD_  # <FILE_PATH>/ROBOT_SAD_<TC 번호 3자리>.DAT — Test Teardown 이 지운다
${SAD_LIST_FILE_SUFFIX}      .DAT

# ── 로그 판정 ───────────────────────────────────────
${SAD_LOG}                   /LOG/RT/SESSION.SAD201.01.*
${SAD_PROCESS}               SAD201      # Suite Setup 이 pfmCLI 상태를 보고하고 Active 인지 확인한다
${SAD_LOG_WAIT}              20s         # 명령 뒤 완료 줄(Single JOB / target empty)이 찍힐 때까지
${SAD_LOG_WAIT_INTERVAL}     1s

# ── RBUS 수신 (T_PCRF_CONN_LIST PCF-ROBOT → ${TOOL_HOST}:8886) ─
# dev 142 의 8886 은 RBUS 브로커(nRBusMain, pg 계정)가 쓰고 있어 PG 노티는 그 브로커로 간다.
# 그래서 기본은 끈다 — 판정은 SAD201 로그로만 한다. 8886 이 비어 있는 환경에서만 켠다.
${SAD_RBUS_RECEIVER}         ${FALSE}
${SAD_RBUS_LISTEN_HOST}      0.0.0.0
${SAD_RBUS_PORT}             8886
${SAD_RBUS_WAIT}             5s          # 완료 줄 뒤 수신 바이트 대기

# ── 시딩 세션 값 (T_SESSION_INFO) ─────────────────
${SAD_APN_LTE}               lte.sktelecom.com
${SAD_APN_IMS}               ims         # 1003 대상 (APN = 'ims'), 1002·1004 대상 아님
${SAD_APN_SOS}               sos         # 1002 · 1003 · 1004 모두 대상 아님
${SAD_SERVICE_ID}            000001      # 큐 매핑(queueMatchMap_)에 있는 SERVICE_ID 여야 한다
${SAD_PCRF_NAME}             PCF-ROBOT                   # T_PCRF_CONN_LIST, PRI_VER V2000
${SAD_PCRF_NAME_NONE}        PCF-NOTEXIST                # T_PCRF_CONN_LIST 에 없는 이름
${SAD_PCRF_NAME_BAD_VER}     PCF-ROBOT-VX                # T_PCRF_CONN_LIST, PRI_VER V9999 (dev.sql)
${SAD_BAD_VER}               V9999
${SAD_HOST_PREFIX}           mp01.       # DESTINATION_HOST = mp01.<이름> (토큰 2개 → 두 번째가 송신 대상)

# ── 시딩 SMF 세션 값 (T_SMF_SESSION_INFO, 1005·1006) ─
# DNN 은 [SAD] DNN 목록에서 고른다 — 첫 값(${SAD_DNN_LIST}[0]), 두 번째 값(${SAD_DNN_LIST}[1])
${SAD_DNN_OUT}               internet    # [SAD] DNN 에 없어야 하는 DNN — 조회 대상 아님
${SAD_SMF_SST}               200
${SAD_SMF_SST_2}             1           # 같은 NODE·DNN 에 다른 S-NSSAI 를 둘 때
${SAD_SMF_SD}                000001
${SAD_SMF_SD_2}              000002
${SAD_SMF_NODE_ID}           ROBOT-mp01-app01    # NODE_ID → 노티 PCF_NAME
${SAD_SMF_NODE_ID_2}         ROBOT-mp02-app01

# ── 시험 MIN 배정 ───────────────────────────────────
# 1002: ${SAD_MIN_FIRST} + TC 번호 × 10
# 1003: ${SAD_1003_MIN_FIRST} + TC 번호 × 10 + 순번(0~9)
# 1004: ${SAD_1004_MIN_FIRST} + TC 번호 × 10 + 순번(0~9)
# 1005: ${SAD_1005_MIN_FIRST} + TC 번호 × 10 + 순번(0~9)
# 1006: ${SAD_1006_MIN_FIRST} + TC 번호 × 10 + 순번(0~9), MDN_LIST 한도 TC 는 + ${SAD_1006_BULK_OFFSET} 부터 ${SAD_1006_BULK_COUNT}개
${SAD_MIN_STEP}              10
${SAD_1006_BULK_OFFSET}      500         # 1006 MDN_LIST 한도 TC 의 MIN 시작(대역 시작 + 500)
${SAD_1006_BULK_COUNT}       101         # MDN_LIST(1200자)에 MDN 100개가 들어가므로 101개면 2행으로 나뉜다
${SAD_CLEANUP}               ${TRUE}     # Suite Setup/Teardown 에서 시험 대역 세션 삭제
