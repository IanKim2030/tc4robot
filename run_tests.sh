#!/bin/bash
# run_tests.sh - PG 연동 통합 테스트 실행 스크립트
#
# 인터페이스:
#   NAG    NAG(8012) + PCF(8011) 연동 검증 통합 그룹
#   PCF    호환 선택자: NAG 그룹의 PCF 연동 검증만 실행 (Port 8011)
#   LRS    클라이언트 모드 → PG.LRS 서버 (Port 10204, Health Check/Ping + SESSION-INFO)
#   UPM    클라이언트 모드 → PG 서버 (Port 10506, HFC 가입자 Cell List 연동)
#   NWDAF  클라이언트 모드 → PG 서버 (Port ${NWDAF_PORT}, TLV Notification 주력)
#   CDS    클라이언트 듀얼소켓 → PG.CDS (Schannel 9200 / Rchannel 9201, 48B 고정전문)
#   RTS    클라이언트 모드 → PG.RTS (Port ${RTS_PG_PORT}, 32B 고정헤더, 로밍 데이터 차단 L1/L2)
#          ※ CDS 문서의 "PG.RDS"(쿠폰 예약작업 폴러)와는 별개 인터페이스다 — 혼동 금지.
#   SRAS   클라이언트 모드 → PG.SRAS (Port ${SRAS_PORT}, 17B 헤더, HR/HA + RD 세션 삭제 요청)
#
# 사용법:
#   bash run_tests.sh nag              # NAG 전체
#   bash run_tests.sh pcf              # PCF 전체
#   bash run_tests.sh lrs              # LRS 전체 (클라이언트 모드, PG.LRS:10204 접속)
#   bash run_tests.sh upm              # UPM 전체 (PG.BSUBS 연동)
#   bash run_tests.sh nwdaf            # NWDAF 전체 (TLV Notification)
#   bash run_tests.sh cds              # CDS 전체 (PG.CDS 듀얼소켓 접속)
#   bash run_tests.sh rts              # RTS 전체 (PG.RTS 접속, 로밍 데이터 차단)
#   bash run_tests.sh cms              # CMS 전체 (도구=CMSWEB 서버, PG.CMS 접속 + SFTP)
#   bash run_tests.sh sras             # SRAS 전체 (도구=SRAS/NMC 클라이언트, PG.SRAS 접속 + PDB)
#   bash run_tests.sh sad              # SAD 전체 (pfmCMD 로 PG.SAD 실행, PDB + SAD201 로그 + RBUS 수신 8886)
#   bash run_tests.sh all              # NAG + PCF + LRS + UPM + NWDAF + CDS + RTS 전체
#   bash run_tests.sh smoke            # smoke 태그만
#   bash run_tests.sh nag --log-msg    # REQ/RESP 시각 출력 ON
#
# CDS 곁가지 연동 켜고 끄기 (기본은 둘 다 켜짐 — cds_variables.robot):
#   bash run_tests.sh cds --no-upm          # UPM(10506) 접속·0x07 검증 생략
#   bash run_tests.sh cds --no-sbi          # PCF SBI Listen(16101) 자체를 안 함
#   bash run_tests.sh cds --no-upm --no-sbi     # CDS 전문 + PDB 만
#   bash run_tests.sh cds --sbi-wait         # PG 가 붙을 때까지 기다렸다 시작(기본은 안 기다림)
#   bash run_tests.sh cds --no-session      # 세션 사전 적재(INSERT) 생략
#
# RTS 곁가지 연동 (기본은 켜짐 — rts_variables.robot):
#   bash run_tests.sh rts --no-sbi          # PCF SBI Listen(${RTS_NOTI_PORT}) 자체를 안 함 (h2 불필요)
#   (--no-sbi/--sbi 는 CDS/RTS 공용 플래그다 — 대상 슈트가 안 쓰는 쪽 변수는 무시된다)
#
# UPM 곁가지 연동 (기본은 켜짐 — upm_variables.robot):
#   bash run_tests.sh upm --no-ftp          # FTP 수신 서버(0x0c fileinfo 대응) 자체를 안 함 (pyftpdlib 불필요)
#   bash run_tests.sh upm --no-upm-cfg      # PG_V2.cfg [BSUBS] 로 포트/SFTP/경로를 맞추지 않음(기본은 맞춤)
#   bash run_tests.sh upm --sftp            # 수신 서버를 SFTP 로 — --no-upm-cfg 일 때만 의미(기본은 cfg USE_SFTP_nn)
#                                           # (2026-10-22 확인 당시엔 N 이라 기본은 FTP. ⚠ 미검증, SftpServerHelper.py 참조)
#
# PG 프로세스 기동 보장 (SSH, nag/lrs/pcf/cds/rts 공용) — Suite Setup 이 슈트가
# 의존하는 PG 프로세스의 .RUN 파일을 touch 한다. 계정 정보(${PG_SSH_USER},
# resources/variables.robot)가 없으면 이 플래그와 무관하게 원래 건너뛴다.
#   bash run_tests.sh cds --no-ssh-ensure   # SSH 자체를 시도하지 않음
# ★ 계정 정보를 채워서 "쓰기로 한" 뒤에는 실패를 조용히 넘기지 않는다 —
#   ssh 가 없거나 접속·명령이 실패하면 그 슈트의 Suite Setup 이
#   실패해 TC 가 한 건도 돌지 않는다(resources/ssh_keywords.robot 참조).
# nag/pcf/lrs 는 touch 뒤 ${PG_SSH_SETTLE}(기본 3s, variables.robot)만큼 쉬고
# 나서 소켓을 연다 — .RUN touch 는 신호일 뿐이라 PG 가 실제 기동을 끝낼
# 시간이 더 필요하다(2026-10-20). CDS/RTS 는 그 사이 PDB 접속 등 다른 단계가
# 있어 자연히 그만큼 지연되므로 따로 넣지 않았다.
#   bash run_tests.sh nag --variable PG_SSH_SETTLE:5s   # 더 느린 환경이면 늘린다
# 각 슈트는 시작 전에 pfmCLI 로 의존 프로세스 상태 표를 남기고 모두 Active 인지 확인한다(NWDAF 제외, 최대
# ${PG_PROC_WAIT}=30s). 하나라도 Exit 등이면 Suite Setup 이 그 이름과 상태로 실패한다.
#   bash run_tests.sh cds --no-proc-check   # 상태 확인을 건너뜀
#   bash run_tests.sh cds --variable PG_PROC_WAIT:60s
# touch 뒤에는 같은 프로세스를 하나씩 재기동한다(기본 켬, 전 슈트) — stopMP → Exit 확인 →
# startMP → 새 PID 로 Active 확인, 프로세스마다 ${PG_PROC_RESTART_WAIT}=10s 만 본다(넘으면 경고 후 최종 Active 확인).
# 오래 떠 있던 프로세스가 PDB 링크 단절 뒤 회복 못 한 채 Active 로 남는 일(2026-12-17
# R_SDM601·G_ZONE201, docs/shared/PG_INCIDENTS.md)을 막는다. PG 결함을 재현·관찰하려면 끈다.
#   bash run_tests.sh cds --no-proc-restart
#
# NAG ports: CLI > env > remote cfg > defaults. Resolve before DB seed.
# PG 의 ${BNOTI_CFG_PATH}
# (기본 /PG/CFG/BarodNoti.cfg) [Barod.IF] 에서 Barod.IF.Port.PCF / Barod.IF.Port.NAG 를
# 읽어 ${PCF_PG_PORT} / ${NAG_PG_PORT} 를 덮는다. ${PG_SSH_USER} 가 없으면 건너뛴다.
# 읽기로 한 뒤 파일·키가 없으면 Suite Setup 이 실패한다(기본 포트로 넘어가지 않는다).
#   bash run_tests.sh nag --no-bnoti-cfg    # cfg 를 읽지 않고 기본 포트(8011/8012) 사용
#
# 실행 전 DB 설정 시드 — 모든 대상 공통. 본 실행 전에 setup/db_seed.robot 을
# 따로 한 번 돌려 config/db_seed/<env>.sql 의 블록마다 확인 SELECT → 0건이면 INSERT,
# 1건 이상이면 (블록에 있으면) UPDATE 한다. 실행한 문장은 콘솔·log.html 에 남는다.
# 파일은 환경 인자로 고른다: (없음)/IP → dev.sql, stg → stg.sql. 파일이 없으면 건너뛴다.
# 블록이 없으면 DB 에 접속하지 않는다. **시드가 실패하면 본 실행을 하지 않는다.**
#   bash run_tests.sh nag --no-db-seed      # 시드 단계 생략
#   bash run_tests.sh nag --db-seed-check   # 확인만 — 없으면 WARN, INSERT/UPDATE 안 함
# INSERT 가 한 블록이라도 있었으면 PG 서버에 SSH 로 ${DB_SEED_SSH_CMDS} 를 차례로
# 실행한다(명령 사이 ${DB_SEED_SSH_GAP} 대기, 비어 있으면 건너뜀 — variables.robot).
#   bash run_tests.sh nag --no-db-seed-ssh  # INSERT 후 원격 명령 생략
#
# CDS 사전 확인 — 두 대상 번호의 잔존 데이터를 네 표에서 센다.
#   **기본은 리포트만 하고 그대로 진행한다.** 아래는 그 동작을 바꿀 때만 쓴다.
#   bash run_tests.sh cds --precheck-fail   # 잔존 데이터면 중단
#   bash run_tests.sh cds --precheck-ask    # 물어보게 하기 (화면이 있을 때만)
#   bash run_tests.sh cds --no-precheck     # 확인 자체를 생략
#
# CDS/RTS 종료 시 정리(cleanup) — 공용 플래그다(대상 슈트가 안 쓰는 변수는 무시된다).
# CDS 는 두 대상 번호의 PROFILE/SERVICE/SESSION 을, RTS 는 ${RTS_TEST_MDN} 의
# PROFILE 전체 + SERVICE 반영 행(SVC_ID=W_DATA_ROAMING_BLOCK/L_DATA_ROAMING_BLOCK)을
# Suite Teardown 에서 지운다(기본 켜짐 — 다음 실행이 잔존 데이터 없이 시작하게 한다).
# CDS 의 예약 큐는 범위 밖(안 지움). ${PDB_CONNSTR_2} 로 두 번째 DB 가 붙어 있으면
# CDS 는 그쪽도 같이 지운다(RTS 는 두 번째 DB 를 쓰지 않는다).
#   bash run_tests.sh cds --no-cleanup      # 껐다 — 기존처럼 행이 남는다
#   bash run_tests.sh rts --no-cleanup      # RTS 도 같은 플래그로 끈다
# CDS 는 시작 시(Suite Setup) 두 대상 번호의 T_5G_RESERVED_JOB 미처리(STATUS N) 행을
# 완료(E)로 바꾸고 시작한다 — 행은 지우지 않는다.
#   bash run_tests.sh cds --no-rsv-close    # 완료 처리를 하지 않음
#
# CDS 세션(T_SMF_SESSION_INFO) INSERT/DELETE 를 DB 별로 끄기 — PROFILE/SERVICE 는
# 영향 없다. 둘 다 기본 켜짐(DB1+DB2 이중 적재/이중 삭제). DB2 는 PDB_CONNSTR_2 가
# 없으면 이 플래그와 무관하게 항상 건너뛴다.
#   bash run_tests.sh cds --no-session-db1  # DB1(골디락스)에 세션 INSERT/DELETE 안 함
#   bash run_tests.sh cds --no-session-db2  # DB2(알티베이스)에 세션 INSERT/DELETE 안 함
#
# CDS 예약 시각(START_TIME) — 기본은 먼 미래 고정값(203712312359):
#   bash run_tests.sh cds --start-now       # 실행 시각 + ${CDS_START_TIME_OFFSET_MIN}분(기본 60)
#   ★ 오프셋은 양수여야 한다. 0이나 음수면 K1/K5 가입 직후 만료 예약이 실행돼
#     018(K1) 의 가입 판정이 실패한다 — 슈트가 거부한다.
#   --upm / --sbi / --sbi-wait / --session 은 반대로 강제로 켠다.
#   별칭: --no-http / --no-noti 도 --no-sbi 로 받는다(예전 이름).
#
#   ★ PDB 는 이 플래그로 못 끈다 — Suite Setup 이 무조건 붙는다.
#     접속 문자열이 없으면 전문 TC 까지 포함해 슈트 전체가 서지 않는다.
#
# 환경 지정 (2번째 인자):
#   bash run_tests.sh nag              # dev (기본) — config/env/dev.py 를 읽는다
#   bash run_tests.sh nag stg          # config/env/stg.py 적용
#   bash run_tests.sh all prd          # PG_ALLOW_PRD=1 필요
#   bash run_tests.sh all 192.168.1.1  # IP 직접 지정 (dev.py + PG_HOST 오버라이드)
#   노드별 대상 번호(MDN)는 config/env/<env>.py 의 NAG_MDN / PCF_MDN / LRS_MDN /
#   CDS_MDN·CDS_NEW_MDN / RTS_MDN 에서 정한다.
#
# 단일 TC 실행:
#   robot --test "TC-NAG-010*"   tests/nag/
#   robot --test "TC-LRS-006*"   tests/lrs/
#   robot --test "TC-UPM-005*"   tests/upm/
#   robot --test "TC-NWDAF-001*" tests/nwdaf/
#
# 변수 지정:
#   robot --test "TC-CDS-028*" --variable CDS_ACTIVE_MDN:01090010002 tests/cds/

TARGET=${1:-smoke}
EXTRA_ARGS=()
DB_SEED=1

# CDS 슈트의 곁가지 연동을 켜고 끄는 플래그 → --variable 로 변환한다.
# 기본값은 cds_variables.robot 이 쥔다(둘 다 ${TRUE}). 여기서는 **준 것만** 덮는다.
TOGGLE_VARS=()

for arg in "${@:2}"; do
    case "${arg}" in
        --log-msg)      export PG_LOG_MSG=1 ;;
        # UPM — TC-CDS-003(1X)의 Subs-Info(0x07/0x08) 구간.
        # 끄면 Suite Setup 이 UPM(${UPM_PG_PORT})에 접속조차 하지 않는다.
        --no-upm)       TOGGLE_VARS+=(--variable CDS_UPM_VERIFY:False) ;;
        --upm)          TOGGLE_VARS+=(--variable CDS_UPM_VERIFY:True) ;;
        # PCF SBI — 도구가 PCF 역할로 여는 SBI Noti 수신 서버(${CDS_NOTI_PORT}/${RTS_NOTI_PORT}).
        # 끄면 Listen 도 접속 대기도 안 한다 → h2 패키지 없이도 슈트가 돈다.
        # (전송은 HTTP/2 평문이다. 프로토콜 얘기는 HttpNotiServer.py 를 볼 것)
        # CDS/RTS 둘 다 같은 플래그로 켜고 끈다 — 대상 슈트가 안 쓰는 변수는 무시된다.
        --no-sbi|--no-http|--no-noti)
                        TOGGLE_VARS+=(--variable SNOTI_PCF_NOTI:False) ;;
        --sbi|--http|--noti)
                        TOGGLE_VARS+=(--variable SNOTI_PCF_NOTI:True) ;;
        # UPM FTP — PG 가 0x0c(Subs-Sync-Response)의 fileinfo 로 파일을 밀어줄 때
        # 도구가 FTP 서버 역할로 받는다(pyftpdlib 필요). 끄면 pyftpdlib 없이도 슈트가 돈다.
        --no-ftp)       TOGGLE_VARS+=(--variable UPM_FTP_ENABLE:False) ;;
        --ftp)          TOGGLE_VARS+=(--variable UPM_FTP_ENABLE:True) ;;
        # 같은 수신 서버를 FTP(pyftpdlib) 대신 SFTP(paramiko)로 띄운다 —
        # PG 설정 USE_SFTP_04=Y 대비, ⚠ 미검증(SftpServerHelper.py 참조).
        --sftp)         TOGGLE_VARS+=(--variable UPM_FTP_USE_SFTP:True) ;;
        --no-sftp)      TOGGLE_VARS+=(--variable UPM_FTP_USE_SFTP:False) ;;
        --no-upm-cfg)   TOGGLE_VARS+=(--variable UPM_FTP_FROM_PG_CFG:False) ;;
        --upm-cfg)      TOGGLE_VARS+=(--variable UPM_FTP_FROM_PG_CFG:True) ;;
        # 사전 확인 — 잔존 데이터가 있을 때의 처리 방식.
        # 기본은 report(리포트만 하고 진행)라 평소에는 아무것도 줄 필요가 없다.
        --no-precheck)     TOGGLE_VARS+=(--variable CDS_PRECHECK:False) ;;
        --precheck-report|--precheck-warn)
                           TOGGLE_VARS+=(--variable CDS_PRECHECK_MODE:report) ;;
        --precheck-fail)   TOGGLE_VARS+=(--variable CDS_PRECHECK_MODE:fail) ;;
        --precheck-ask)    TOGGLE_VARS+=(--variable CDS_PRECHECK_MODE:ask) ;;
        # 종료 시 정리 — Suite Teardown 에서 DELETE. 기본 켜짐.
        # CDS/RTS 공용 플래그다 — 대상 슈트가 안 쓰는 변수는 무시된다.
        --no-cleanup)   TOGGLE_VARS+=(--variable CDS_CLEANUP_ON_TEARDOWN:False --variable RTS_CLEANUP_ON_TEARDOWN:False) ;;
        --cleanup)      TOGGLE_VARS+=(--variable CDS_CLEANUP_ON_TEARDOWN:True --variable RTS_CLEANUP_ON_TEARDOWN:True) ;;
        # CDS Suite Setup 의 미처리 예약(STATUS N) 완료(E) 처리를 끈다/켠다.
        --no-rsv-close) TOGGLE_VARS+=(--variable CDS_RSV_CLOSE_PENDING:False) ;;
        --rsv-close)    TOGGLE_VARS+=(--variable CDS_RSV_CLOSE_PENDING:True) ;;
        # 예약 시각을 실행 시각 기준으로 (K1/K5/Y9/SS/ST). 오프셋은 변수로 조정한다.
        --start-now)       TOGGLE_VARS+=(--variable CDS_START_TIME_MODE:now) ;;
        --start-fixed)     TOGGLE_VARS+=(--variable CDS_START_TIME_MODE:fixed) ;;
        # 세션 사전 적재 — T_SMF_SESSION_INFO 에 5G 세션 1건을 넣는다(멱등).
        # 없으면 PG 가 알림 상대를 못 찾는다.
        --no-session)   TOGGLE_VARS+=(--variable CDS_SESSION_CREATE:False) ;;
        --session)      TOGGLE_VARS+=(--variable CDS_SESSION_CREATE:True) ;;
        # 세션 INSERT/DELETE 를 DB1/DB2 각각 따로 끄기 (PROFILE/SERVICE 는 영향 없음).
        # DB2 는 PDB_CONNSTR_2 가 없으면 이 값과 무관하게 항상 건너뛴다.
        --no-session-db1)  TOGGLE_VARS+=(--variable CDS_SESSION_DB1:False) ;;
        --session-db1)     TOGGLE_VARS+=(--variable CDS_SESSION_DB1:True) ;;
        --no-session-db2)  TOGGLE_VARS+=(--variable CDS_SESSION_DB2:False) ;;
        --session-db2)     TOGGLE_VARS+=(--variable CDS_SESSION_DB2:True) ;;
        # PCF SBI 를 켜 두되 PG 가 붙기를 기다리지 않는다(Listen 만 하고 바로 시작).
        --no-sbi-wait|--no-http-wait|--no-noti-wait)
                        TOGGLE_VARS+=(--variable CDS_NOTI_WAIT_CONNECT:False) ;;
        --sbi-wait|--http-wait|--noti-wait)
                        TOGGLE_VARS+=(--variable CDS_NOTI_WAIT_CONNECT:True) ;;
        # PG 프로세스 기동 보장(SSH) — Suite Setup 이 .RUN 파일을 touch 하는 것.
        # 계정 정보(${PG_SSH_USER})가 없으면 이 플래그와 무관하게 원래 건너뛴다.
        # nag/lrs/cds/rts 공용 플래그다 — 대상 슈트가 안 쓰면 그대로 무시된다.
        --no-ssh-ensure)   TOGGLE_VARS+=(--variable PG_SSH_ENSURE:False) ;;
        --ssh-ensure)      TOGGLE_VARS+=(--variable PG_SSH_ENSURE:True) ;;
        # 시작 전 pfmCLI 상태 표·Active 확인(Wait PG Processes Active, NWDAF 제외 전 슈트)을 끈다.
        --no-proc-check)   TOGGLE_VARS+=(--variable PG_PROC_CHECK:False) ;;
        --proc-check)      TOGGLE_VARS+=(--variable PG_PROC_CHECK:True) ;;
        # Suite Setup 의 PG 프로세스 재기동(stopMP → startMP, 기본 켬)을 끈다 — touch 만 한다.
        --no-proc-restart) TOGGLE_VARS+=(--variable PG_PROC_RESTART:False) ;;
        --proc-restart)    TOGGLE_VARS+=(--variable PG_PROC_RESTART:True) ;;
        # NAG 슈트가 PG BarodNoti.cfg 에서 NAG/PCF 포트를 읽는 것을 끈다(기본 포트 사용).
        --no-remote-config) TOGGLE_VARS+=(--variable REMOTE_CONFIG_ENABLED:False) ;;
        --no-bnoti-cfg)    TOGGLE_VARS+=(--variable BNOTI_CFG_PATH:) ;;
        # 실행 전 DB 설정 시드(setup/db_seed.robot, config/db_seed/<env>.sql).
        --no-db-seed)      DB_SEED=0 ;;
        --db-seed-check)   TOGGLE_VARS+=(--variable DB_SEED_CHECK_ONLY:True) ;;
        --no-db-seed-ssh)  TOGGLE_VARS+=(--variable DB_SEED_SSH_ENABLE:False) ;;
        --db-seed-ssh)     TOGGLE_VARS+=(--variable DB_SEED_SSH_ENABLE:True) ;;
        *)              EXTRA_ARGS+=("${arg}") ;;
    esac
done

TS=$(date +%Y%m%d_%H%M%S)
mkdir -p results
OUT=$(mktemp -d "results/${TS}_XXXXXX") || exit 2

# 2번째 인자: 환경명(dev|stg|prd|local) 또는 IP
# 인자가 없거나 IP 만 주면 dev 로 보고 config/env/dev.py 를 읽는다 — dev 의 실제
# 값(노드별 대상 번호 NAG_MDN/…/RTS_MDN, PDB, UPM FTP 등)은 그 파일이 쥔다.
# (예전에는 인자 없이 돌리면 dev.py 를 안 읽어 *_variables.robot 기본값이 쓰였다)
DEV_ENV_FILE="config/env/dev.py"
VAR_OVERRIDE=()
if [ -f "${DEV_ENV_FILE}" ]; then
    VAR_OVERRIDE=("--variablefile" "${DEV_ENV_FILE}")
fi
ENV_NAME="dev"
if [ -n "${EXTRA_ARGS[0]}" ]; then
    case "${EXTRA_ARGS[0]}" in
        dev|stg|prd|local)
            ENV_NAME="${EXTRA_ARGS[0]}"
            ENV_FILE="config/env/${ENV_NAME}.py"
            if [ ! -f "${ENV_FILE}" ]; then
                echo "★ 환경 파일이 없습니다: ${ENV_FILE}" >&2
                exit 2
            fi
            VAR_OVERRIDE=("--variablefile" "${ENV_FILE}")
            EXTRA_ARGS=("${EXTRA_ARGS[@]:1}")
            ;;
        [0-9]*)
            # 각 노드 HOST 는 ${PG_HOST} 를 상속하므로 하나만 넘기면 된다.
            # dev.py 는 그대로 읽고 PG_HOST 만 덮는다(--variable 이 --variablefile 을 이긴다).
            ENV_NAME="host=${EXTRA_ARGS[0]}"
            VAR_OVERRIDE+=("--variable" "PG_HOST:${EXTRA_ARGS[0]}")
            EXTRA_ARGS=("${EXTRA_ARGS[@]:1}")
            ;;
    esac
fi

echo "══════════════════════════════════════"
echo " TARGET : ${TARGET}"
echo " ENV    : ${ENV_NAME}"
echo " OUTPUT : ${OUT}"
echo " LOG_MSG: ${PG_LOG_MSG:-0}"
if [ ${#TOGGLE_VARS[@]} -gt 0 ]; then
    echo " TOGGLE : ${TOGGLE_VARS[*]}"
fi
echo "══════════════════════════════════════"

# ── 골디락스 ODBC 드라이버 탐색 경로 ──────────────────────────────
# CDS 슈트의 PDB 조회가 여기 걸린다. 드라이버 본체는 접속 문자열의 DRIVER= 절대경로로
# 로드되지만, **문자셋 변환 라이브러리(libgoldilockscvtUHC_64.so)는 런타임에 이름만으로
# dlopen** 되므로 탐색 경로에 없으면 못 연다. 그러면 접속은 성립하는데 SELECT 가 전부
# 실패한다 — 증상은 ('HY000', 'The driver did not supply an error!') 다.
#
# ★ Python 안에서 os.environ 으로 넣어 봐야 소용없다. glibc 가 프로세스 시작 시점에
#   LD_LIBRARY_PATH 를 읽어 두므로 **robot 을 띄우기 전에** 설정돼 있어야 한다.
#   그래서 여기다.
#
# 이미 설정돼 있으면 건드리지 않는다. 경로가 다르면 GOLDILOCKS_HOME 을 먼저 export 할 것.
: "${GOLDILOCKS_HOME:=/PG/goldilocks_home}"
if [ -d "${GOLDILOCKS_HOME}/lib" ]; then
    export GOLDILOCKS_HOME
    case ":${LD_LIBRARY_PATH}:" in
        *":${GOLDILOCKS_HOME}/lib:"*) ;;
        *) export LD_LIBRARY_PATH="${GOLDILOCKS_HOME}/lib:${LD_LIBRARY_PATH}" ;;
    esac
fi

case "${ENV_NAME}" in
    host=*) SEED_ENV="dev" ;;
    *)      SEED_ENV="${ENV_NAME}" ;;
esac
SEED_FILE="config/db_seed/${SEED_ENV}.sql"
# Resolve once before seeding. Both Robot processes consume the same snapshot.
CONFIG_SNAPSHOT="${OUT}/runtime-config.json"
python3 libraries/RuntimeConfig.py "${CONFIG_SNAPSHOT}" "${TARGET}" "${SEED_FILE}" \
    "${VAR_OVERRIDE[@]}" "${TOGGLE_VARS[@]}" "${EXTRA_ARGS[@]}"
CONFIG_RC=$?
if [ "${CONFIG_RC}" -ne 0 ]; then
    echo "Configuration resolution failed; DB seed and tests were not started." >&2
    exit "${CONFIG_RC}"
fi
VAR_OVERRIDE=(--variablefile "libraries/RuntimeConfig.py:${CONFIG_SNAPSHOT}")
SEED_MODE=()
if python3 -c 'import json,sys; sys.exit(not json.load(open(sys.argv[1]))["RUNTIME_CONFIG_DRYRUN"])' "${CONFIG_SNAPSHOT}"; then
    SEED_MODE=(--dryrun)
fi

# ── 실행 전 DB 설정 시드 ──────────────────────────────────────────
# 본 실행과 같은 환경 파일·변수를 넘겨 접속 문자열 우선순위를 맞춘다. 위의
# LD_LIBRARY_PATH 설정 뒤여야 한다(골디락스 문자셋 라이브러리).
# 시드 파일은 환경별이다 — config/db_seed/<env>.sql. IP 직접 지정은 dev 로 본다.
# 파일이 없으면(prd/local 등) DB 에 접속하지 않고 건너뛴다.
if [ "${DB_SEED}" = "1" ]; then
    echo "▶ DB 설정 시드 확인 (${SEED_FILE})"
    python3 -m robot \
        --outputdir "${OUT}/db_seed" \
        --loglevel DEBUG \
        --console dotted \
        "${SEED_MODE[@]}" \
        "${VAR_OVERRIDE[@]}" \
        setup/db_seed.robot
    SEED_RC=$?
    if [ ${SEED_RC} -ne 0 ]; then
        echo "" >&2
        echo "★ DB 설정 시드가 실패해 본 실행을 하지 않습니다 (rc=${SEED_RC})." >&2
        echo "  로그: ${OUT}/db_seed/log.html" >&2
        echo "  시드 없이 돌리려면 --no-db-seed 를 붙이십시오." >&2
        exit ${SEED_RC}
    fi
    echo ""
fi

BASE_CMD=(python3 -m robot
    --outputdir "${OUT}"
    --loglevel DEBUG
    "${VAR_OVERRIDE[@]}"
    "${EXTRA_ARGS[@]}"
)

case "${TARGET}" in
    nag)        "${BASE_CMD[@]}" tests/nag/ ;;
    pcf)        "${BASE_CMD[@]}" --exclude NOTpcf tests/nag/nag_tests.robot ;;
    lrs)        "${BASE_CMD[@]}" tests/lrs/ ;;
    upm)        "${BASE_CMD[@]}" tests/upm/ ;;
    nwdaf)      "${BASE_CMD[@]}" tests/nwdaf/ ;;
    cds)        "${BASE_CMD[@]}" tests/cds/ ;;
    rts)        "${BASE_CMD[@]}" tests/rts/ ;;
    cms)        "${BASE_CMD[@]}" tests/cms/ ;;
    sras)       "${BASE_CMD[@]}" tests/sras/ ;;
    sad)        "${BASE_CMD[@]}" tests/sad/ ;;
    all)        "${BASE_CMD[@]}" tests/ ;;
    smoke)      "${BASE_CMD[@]}" --include smoke tests/ ;;
    negative)   "${BASE_CMD[@]}" --include negative tests/ ;;
    validation) "${BASE_CMD[@]}" --include validation tests/ ;;
    lte)        "${BASE_CMD[@]}" --include lte tests/ ;;
    5g)         "${BASE_CMD[@]}" --include 5g tests/ ;;
    *)          "${BASE_CMD[@]}" --include "${TARGET}" tests/ ;;
esac

RC=$?
echo ""
echo "▶ 리포트: ${OUT}/report.html"
echo "▶ 로그:   ${OUT}/log.html"
exit ${RC}
