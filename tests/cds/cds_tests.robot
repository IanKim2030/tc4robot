*** Settings ***
Documentation
...    CDS 인터페이스 기능 검증 (TCP 고정길이 48B, 클라이언트 듀얼 소켓)
...
...    [테스트 대상]
...    테스트 도구(CDS / 능동 Connector) → PG.CDS 접속
...    Schannel(${CDS_SCH_PORT}) / Rchannel(${CDS_RCH_PORT}) 2개 outbound 소켓
...
...    [Suite 소켓 정책]
...    Suite Setup    : Suite CDS Connect — **의존 PG 프로세스 Active 확인**(아니면 TC 미수행)
...                     → 연결 → ConnectionRequest(0001/0003) + ACK 검증
...                     → 두 소켓 생존 확인 → PDB 접속 → **잔존 데이터 사전 확인**
...                     → **미처리 예약(T_5G_RESERVED_JOB STATUS N) 완료(E) 처리**
...                     → **세션 2건 사전 적재** → UPM 접속
...                     → PCF SBI 수신 서버 Listen (**접속은 기다리지 않는다**)
...                       (접속은 TC 가 아니다)
...    Test Setup     : CDS Test Setup — 소켓 생존 확인(하나라도 닫히면 Suite 중단)
...                     + **PCF SBI 수신 상태 리셋**(모든 TC). 알림을 판정하는 TC 는
...                       일부지만, 리셋을 그 TC 안에서만 하면 앞선 TC 가 유발한
...                       알림이 남아 자기 결과로 오인된다.
...    Suite Teardown : Suite CDS Disconnect — Release(0005/0007) + ACK(0006/0008) 검증 후 종료
...                     (해제도 TC 가 아니다. 슈트가 끝나면 반드시 수행돼야 한다)
...    각 TC          : ${CDS_SCH_SOCK}/${CDS_RCH_SOCK} 공유 사용 (TC별 연결/해제 없음)
...
...    포트/SYSTEM_ID 는 cds_variables.robot 기본값(9200/9201, PG01).
...    환경별로 다르면 config/env/<env>.py 에서 오버라이드한다.
...
...    [TC 번호 체계]
...      TC-CDS-001       : ProcessState 상태확인 (0013/0014)
...      TC-CDS-002 ~ 017 : Download Command (0015~0018) — 즉시 반영 업무 코드
...                         (008 ~ 010 은 007 C1 의 netId 변형: 0011 / 0010 / 1001)
...                         (011 ~ 014 는 007 C1 의 devceType 변형: W / L / S / N)
...                         (016 ~ 017 은 015 G1 의 produGenType 변형: 01 / 03)
...      TC-CDS-018 ~ 020 : Download Command — 쿠폰 계열
...                         018 K1 가입 → 019 K2 해지 / 020 K1 가입 → RDS 만료
...      TC-CDS-021       : Download Command — 번호변경(D3)
...      TC-CDS-022 ~ 023 : 변경된 번호로 해지(Z1) → 원래 번호로 재가입(A1) — HFC 구간의 전제
...      TC-CDS-024 ~ 027 : Download Command — **HFC 가입 상태**의 C1/G1/D3 (024 1X → 025 C1 → 026 G1 → 027 D3)
...      TC-CDS-028       : Download Command — 해지(Z1), 정리 (체인의 끝)
...
...    [PDB 조회] `db` 태그가 붙은 TC 는 전문 흐름(SC)에 더해 PDB 반영까지 판정한다.
...    판정 대상은 대부분 가입자 테이블(T_5G_SUBS_*)이고, 쿠폰 가입(018)만
...    예약 큐(T_5G_RESERVED_JOB) 적재를 **한 건 더** 본다.
...      002 A1 신규가입 : PROFILE 1건 + SERVICE 2건(DATA_USAGE_LEVEL / _2) — 모두 1
...      003 1X HFC가입  : SERVICE(SVC_ID=ZONE_SVC_D, SVC_TYPE=D, JOB_CODE=1X) 1건 이상
...                        + **UPM Subs-Info(0x07) 수신 → 0x08 응답** (구 TC-UPM-301)
...                        + **PCF SBI Noti 1건 수신** (Cell List — 가입자 Noti 는 안 나온다)
...      ★ SBI Noti 판정은 **A1(002) / Z1(022, 028)를 뺀 전 TC** 에 붙어 있다.
...        그 둘만 PG 가 PCF 로 알림을 보내지 않는다(@{CDS_NOTI_EXEMPT_CODES}).
...      004 1Y HFC해지  : SERVICE(SVC_ID=ZONE_SVC_D) 0건
...                        + **UPM Subs-Info(0x07) 수신 → 0x08 응답** (1X 와 같은 구간)
...                        + **PCF SBI Noti 1건 수신** (BSUBS→SNOTI→PCF)
...      005 I2 부가신청 : SERVICE(YOUNG_HARM_INFO_BLOCK, N, I2, 56, LIMIT=Y) 1건 이상
...      006 I3 부가해지 : SERVICE(SVC_ID=YOUNG_HARM_INFO_BLOCK) 0건
...      007 C1 기기변경 : 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE=C1 집계
...      008~010 C1 netId 변형 : 위와 같음 (netId=${CDS_NETWORK_0011} / ${CDS_NETWORK_0010} / ${CDS_NETWORK_1001})
...      011~014 C1 devceType 변형 : 위와 같음 (devceType=W / L / S / N)
...      015 G1 정보변경 : 위와 같음 (JOB_CODE=G1)
...      016~017 G1 produGenType 변형 : 위와 같음 (produGenType=01 / 03)
...      018 K1 쿠폰가입 : SERVICE(R17, N, K1, 113, LIMIT=1, LIMIT_VALID_TIME, CNUM=핀) 1건 이상
...                        + RESERVED_JOB(JOB_CODE=K3, 핀) 1건 이상
...      019 K2 쿠폰해지 : 018 의 핀으로 SERVICE(R17, CNUM) 0건
...      020 K1 쿠폰만료 : 자기 핀으로 가입시킨 뒤 **PG.RDS 가 지울 때까지 기다려** 0건
...                        도구가 만료 전문을 보내지 않는 유일한 TC 다 (slow 태그)
...      021 D3 번호변경 : 007 과 같은 전후 비교 (옛 번호 기준 → 새 번호 + JOB_CODE=D3)
...      022 Z1 / 028 Z1 가입해지 : PROFILE / SERVICE(SVC_ID 무관) 모두 0건
...      023 A1 재가입   : 022 으로 변경 번호를 해지한 뒤 원래 번호(${CDS_MDN})로 다시 가입 — 002 와 같은 PDB 3건 판정
...      "1건 이상"은 건수를 못 박지 않는다는 뜻이다 — 존·부가 서비스가 여러 건일 수 있다.
...      전후 비교형(007~017/021)은 `Command Download Flow` **앞**에서 기준선을 먼저 뜬다.
...      ★ 예약 큐에 적재되는 JOB_CODE 는 인입 코드와 다르다 — K1 이 K3 로 들어간다.
...        인입 코드로 조회하면 한 건도 나오지 않는다.
...        그 K3 는 **도구가 보내는 전문이 아니다** — 쿠폰 만료 시각이 되면 PG.RDS 가
...        이 예약 큐를 보고 스스로 만든다. 슈트는 예약이 걸린 것까지만 판정한다.
...      ★ K2 의 판정은 `MDN + R17 + CNUM` 삭제다 — 해지·만료·취소가 서로 구분되지
...        않으므로 **핀으로만 자기 결과를 가려낸다**(${CDS_COUPON_PIN_K1}).
...      ★ 시간 컬럼은 전문의 START_TIME 에서 나온다 — PDB 의 필드 정의 테이블
...        T_5G_CDS_ORDER_CFG 에서 START_TIME 의 별칭(SUBTITLE)이 LIMIT_VALID_TIME 이다.
...          018 : LIMIT_VALID_TIME = START_TIME + '00'   14자리 (${CDS_LIMIT_VALID_TIME})
...      ★ START_TIME 은 먼 미래(${CDS_START_TIME})다. 실행 시각 기준으로 잡으려면
...        `--start-now`(= CDS_START_TIME_MODE:now) — Suite Setup 이 **실행 시각 +
...        ${CDS_START_TIME_OFFSET_MIN}분**(기본 60)으로 START_TIME·LIMIT_VALID_TIME 을
...        **셋을 한꺼번에** 다시 계산한다.
...        오프셋이 0 이하면 거부한다 — 가입하자마자 만료돼 018 가 실패한다.
...
...    [사전 확인] Suite Setup 이 PDB 접속 직후, 세션 적재보다 **먼저** 한다.
...      두 대상 번호(${CDS_MDN} / ${CDS_NEW_MDN})에 앞선 실행의 행이 남아 있는지 센다.
...        SELECT COUNT(*) FROM T_5G_RESERVED_JOB  WHERE MDN IN (기본, D3후)
...        SELECT COUNT(*) FROM T_5G_SUBS_SERVICE  WHERE MDN IN (기본, D3후)
...        SELECT COUNT(*) FROM T_5G_SUBS_PROFILE  WHERE MDN IN (기본, D3후)
...      슈트는 002(A1)로 가입자를 **새로 만드는 것**을 전제로 돈다. 행이 남아 있으면
...      "1건 이상" 판정은 잔존 행을 자기 결과로 착각하고, "0건" 판정은 그 때문에
...      실패하며, 쿠폰 계열은 핀이 겹쳐 앞 실행의 행을 지운 것으로 오인한다.
...      · **네 표의 건수는 0이든 아니든 항상 콘솔에 찍는다.**
...      · 합계가 0이 아니어도 ${CDS_PRECHECK_MODE} 기본값(report)이면 **그대로 진행**한다.
...        WARN 을 한 줄 남겨 무엇이 흔들릴 수 있는지 알린다.
...          report(기본) 리포트만 하고 진행
...          fail         Fatal Error 로 중단 (--precheck-fail)
...          ask          대화창으로 계속/중단 (--precheck-ask, 화면이 있을 때만)
...        ★ ask 는 Tkinter 창이라 **화면이 없으면 못 쓴다** — 그래서 기본이 아니다.
...          대화창 선택지는 '중단' 이 먼저다(선택 없이 기본값을 돌려주는 환경에서
...          안전한 쪽으로 떨어지게 하려는 것).
...        ★ 알 수 없는 값이 오면 report 로 간주하고 진행한다 — 오타로 슈트가 서지 않는
...          것이 더 나쁘다.
...      · **세션 표는 세기만 하고 판단에 넣지 않는다** — Suite Setup 이 직접 심는
...        것이라 0이 아닌 것이 정상이다. 상태를 같이 보여 준다.
...      · 끄려면: bash run_tests.sh cds --no-precheck
...
...    [세션 사전 적재] Suite Setup 이 사전 확인 직후 한 번 한다.
...      CDS 전문을 보내기 전에 대상 가입자의 5G 세션이 T_SMF_SESSION_INFO 에 있어야
...      한다 — PG.SNOTI 가 이 표를 보고 알림 상대를 정하기 때문이다. 세션이 없으면
...      전문이 SC 로 처리되고 가입자 테이블에도 반영되지만 **PCF 로는 아무것도 나가지
...      않아** TC-CDS-003 의 Noti 판정이 전문과 무관한 이유로 실패한다.
...      · **이 슈트에서 유일하게 PDB 에 쓰는 자리다**(나머지는 전부 SELECT).
...        autocommit 이 꺼져 있어 commit 하지 않으면 다음 조회의 rollback 이 지운다.
...      · **두 건을 심는다.** 기본 번호(${CDS_MDN})와 D3 이후 번호(${CDS_NEW_MDN}) 각각이다 —
...        021(D3)이 번호를 바꾸면 022(Z1)가 새 번호로 전문을 보내므로, 그 번호에도
...        세션이 없으면 D3·Z1 의 알림이 조용히 안 나간다.
...      · 멱등이다 — 같은 SM_POLICY_ID 가 있으면 넣지 않는다. 그래서 두 세션은
...        **SM_POLICY_ID 가 서로 달라야 한다**(같으면 둘째가 건너뛰어진다).
...        Teardown 이 지우지 않으므로 **행은 남는다.**
...      · 환경마다 갈리는 값은 변수로 뺐다: ${CDS_SESSION_IMSI} / ${CDS_SESSION_IP} /
...        ${CDS_SESSION_SM_POLICY_ID} / ${CDS_SESSION_PCF_ADDR}. MDN·MIN 은 전문이
...        쓰는 ${CDS_MDN}/${CDS_MIN} 을 그대로 써서 가입자가 어긋나지 않게 한다.
...        2번 세션은 같은 이름에 _NEW 가 붙은 짝이 있고 MDN·MIN 은 ${CDS_NEW_MDN}/
...        ${CDS_NEW_MIN} 을 쓴다.
...      · ★ 2번 세션의 SM_POLICY_ID·IP_ADDR·IMSI 는 1번에서 **기계적으로 파생시킨
...        자리 채우기**다(길이만 맞췄다). PG 가 세션을 찾는 키이므로 실환경 값으로
...        반드시 덮을 것 — config/env/<env>.py.
...      · ★ RES_URI/UDR_NOTI_URI 의 주소(${CDS_SESSION_PCF_ADDR})가 **PG 가 붙어 올
...        곳**이다. 틀리면 Suite Setup 의 PCF SBI 접속 대기가 그대로 타임아웃된다.
...      끄려면: bash run_tests.sh cds --no-session
...
...    [UPM 연동] TC-CDS-003(1X) / TC-CDS-004(1Y) 두 TC 가 해당한다. `upm` 태그.
...      HFC 전문은 CDS 에서 끝나지 않는다 — PG.BSUBS 가 UPM 으로 Subs-Info(0x07)를
...      밀고 UPM 이 0x08 로 답해야 완결된다. **가입(1X)뿐 아니라 해지(1Y)도 탄다**
...      (해지도 Cell 정보를 정리해야 한다). UPM 슈트의 TC-UPM-301 이 그 구간인데
...      1X 를 보낼 방법이 없어 주석 처리돼 있었고, 트리거를 쥔 이 슈트로 옮겨 왔다.
...      그래서 **CDS 슈트가 UPM 포트(${UPM_PG_PORT})에도 의존한다** — PDB 와 마찬가지로
...      Suite Setup 에서 붙으므로 UPM 이 안 뜨면 슈트 전체가 서지 않는다.
...      CDS 전문만 돌리려면: bash run_tests.sh cds --no-upm
...      (robot 을 직접 부르면 --variable CDS_UPM_VERIFY:False — UPM 접속 자체를 건너뛴다)
...
...    [PCF Noti 수신] A1(002) / Z1(022, 028)를 뺀 전 TC 가 해당한다. `noti` 태그.
...      SA(5G) 가입자는 PG 가 PCF 로 **SBI Noti** 를 보낸다. 도구가 PCF 역할로
...      ${CDS_NOTI_PORT} 를 Listen 해 **BSUBS→PCF Cell List 한 건**을 받는다
...      (UPM 0x08 응답 뒤). 전문(SC)·PDB 로는 안 보이는 구간이다.
...      · **알림이 안 나가는 업무 코드는 A1 / Z1 둘뿐이다.**
...        나머지 전 코드는 SBI Noti 가 나가므로 각 TC 가 `Verify SBI Noti Sent` 로
...        도착을 판정한다. 예외 목록은 @{CDS_NOTI_EXEMPT_CODES} 하나가 쥔다 —
...        목록이 바뀌면 **cds_variables.robot 의 그 변수만** 고치면 된다.
...      · 1X 는 예외가 아니다. SDM 발 가입자 통보는 안 나가지만(PG.SDM 이 1X/1Y 에
...        RBUS NOTI 를 안 보낸다) **SNOTI 를 BSUBS 가 깨운다** — TC-CDS-003 이 그
...        Cell List 를 직접 판정한다.
...      · **알림을 만드는 프로세스는 코드 + HFC 가입 상태로 갈린다**(2026-08-19).
...          1) 1X / 1Y                  → 무조건 BSUBS
...          2) HFC 가입 + D3/C1/G1/Z1   → BSUBS
...          3) 그 외 전부                → SDM
...        수신만으로는 경로를 구분할 수 없으므로(둘 다 SNOTI 에서 합류해 같은 SBI 로
...        나간다) `Expected Noti Route` 가 예상 경로를 계산해 실패 메시지에 싣는다.
...        상태는 ${CDS_HFC_SUBSCRIBED} 가 쥐고 003 이 켜고 004 가 끈다.
...        ★ 007/015/021 는 004(1Y)가 먼저 해지해 버려 SDM 경유로 판정된다. 규칙 2 의 BSUBS 분기는
...          024(1X 재가입) 뒤의 025/026/027(C1/G1/D3)이 탄다 — 전부 007/015/021 의 HFC 가입판.
...        ★ 007/015/021(C1/G1/D3)는 BSUBS 알림(HFC 가입 상태에서만)과 SDM 알림(코드와
...          무관하게 무조건, PG.SDM 의 doNoti() — SDM_5G/SubsProcessing.cpp, 2026-08-28
...          확인)이 **서로 배타적이지 않다.** 그래서 언젠가 HFC **가입** 상태에서 이
...          코드를 보내면 SBI Noti 가 두 번(SDM 경유 1번 + BSUBS 경유 1번) 온다 —
...          `Verify SBI Noti Sent` 는 "1건 이상"만 보므로 그래도 통과한다.
...      · 한 TC 가 전문을 두 번 보내면 준비 전문도 알림을 유발한다
...        → `since=` 로 본 전문 이후 도착분만 보게 해야 한다.
...      · 프로토콜은 **HTTP/2 평문(h2c)** 이다 → `pip install h2` 필요.
...        표준 http.server 로는 못 받는다(HttpNotiServer.py 가 처리).
...      · **PG 가 이 주소로 보내도록 설정돼 있어야 한다.** 포트가 다르면 변수에서 맞출 것.
...      · **LTE 가입자면 아무것도 안 온다** — SBI 가 아니라 RBUS 다.
...      · 실 PG 의 :path 가 확인되지 않아 ${CDS_NOTI_PATH_*} 는 비어 있다(경로 무시).
...        채우면 그때부터 종류별로 구분해 판정한다.
...      · **Suite Setup 은 Listen 만 열고 바로 시작한다 — 접속을 기다리지 않는다.**
...        PG 는 상시 붙어 있는 것이 아니라 보낼 알림이 생겼을 때 비로소 다이얼한다
...        (세션의 RES_URI/UDR_NOTI_URI 를 보고 붙는다). 전문을 보내기 전에는 붙을
...        이유가 없으므로 기다려 봐야 타임아웃만 난다.
...        → **알림이 실제로 왔는지는 1X 를 보낸 TC-CDS-003 이 판정한다**
...          (${CDS_NOTI_WAIT} 동안 대기).
...      · 못 받으면 실패 메시지에 **그 TC 동안의 링크 상태**가 붙는다. 감시 스레드가
...        따로 돌며 표본을 뜨기 때문이다 — disconnects_since 가 0이 아니면 전문이
...        아니라 링크가 끊겼던 것이다.
...      끄는 손잡이가 둘이고 층이 다르다.
...        --no-sbi        (= --variable SNOTI_PCF_NOTI:False — RTS 와 공용)
...                        Listen 도 판정도 안 한다. h2 패키지 없이도 돈다
...        --sbi-wait      (= --variable CDS_NOTI_WAIT_CONNECT:True)
...                        예전처럼 접속까지 기다렸다 시작한다(상시 접속 환경용)
...        플래그는 run_tests.sh 전용이다 — robot 을 직접 부르면 --variable 로 준다.
...
...    [TC 간 의존성] 슈트 전체가 002(A1 신규가입)로 만든 가입자 하나를 이어 쓴다.
...      002 A1 신규가입  : 이후 모든 TC 의 대상 가입자를 만든다
...      018 K1 → 019 K2  : 같은 핀(${CDS_COUPON_PIN_K1})의 쿠폰 가입 → 해지 쌍
...      020 K1 만료      : 자기 핀(${CDS_COUPON_PIN_K3})으로 **TC 안에서** 가입까지 만든다
...      021 D3 번호변경  : 성공하면 ${CDS_ACTIVE_MDN} 을 ${CDS_NEW_MDN} 으로 갱신
...      022/028 Z1 해지 : 가입자 자체를 해지 (체인의 끝). PDB 에서 사라졌는지까지 본다
...    해지 TC(019)를 단독 실행하면 짝이 되는 가입이 없어 "0건"으로 그냥 통과한다 —
...    삭제 판정이 `MDN + R17 + CNUM` 으로만 걸려, 원래 없었던 것과 구분되지 않는다.
...    020 은 그 함정을 피하려고 가입을 자기가 만든다. 핀도 019 과 달리 쓴다.
...
...    D3 를 건너뛰거나 실패하면 ${CDS_ACTIVE_MDN} 이 기본값(${CDS_MDN})으로 남아
...    022 가 원래 번호를 대상으로 동작한다 — 단독 실행도 그대로 된다.
...    특정 번호를 지정하려면: --variable CDS_ACTIVE_MDN:01090010002

Resource    ../../resources/variables.robot
Resource    ../../resources/cds_variables.robot
Resource    ../../resources/common_keywords.robot
Resource    ../../resources/cds_keywords.robot


Suite Setup      Suite CDS Connect
Suite Teardown   Suite CDS Disconnect
Test Setup       CDS Test Setup

*** Test Cases ***

# 접속(0001~0004)과 소켓 생존 확인은 Suite Setup(`Suite CDS Connect`)에서 수행한다.
# Setup 이 실패하면 슈트가 서지 않으므로 별도 TC 로 재확인할 필요가 없다.

# ════════════════════════════════════════════════════════════════
# 프로세스 상태 확인 (0013/0014)
# ════════════════════════════════════════════════════════════════

TC-CDS-001 상태확인 - ProcessStateReuqest(0013) S/R채널 각각 → ACK(0014)
    [Documentation]
    ...    요구/ACK 는 각 채널 내에서 완결 (규격 2.4)
    ...    Schannel: 요구(0013) → ACK(0014) / Rchannel: 요구(0013) → ACK(0014)
    ...    각 ACK 의 Process State=Normal(1) 확인
    [Tags]    cds    process-state    smoke
    # Schannel 내 요구 → ACK
    Send Process State Request    ${CDS_SCH_SOCK}
    ${state_s}=    Receive And Validate Process State Ack    ${CDS_SCH_SOCK}
    Process State Should Be Normal    ${state_s}
    # Rchannel 내 요구 → ACK
    Send Process State Request    ${CDS_RCH_SOCK}
    ${state_r}=    Receive And Validate Process State Ack    ${CDS_RCH_SOCK}
    Process State Should Be Normal    ${state_r}


# ════════════════════════════════════════════════════════════════
# DownLoad Command (0015~0018)
# ════════════════════════════════════════════════════════════════

TC-CDS-002 A1 (신규가입)
    [Documentation]
    ...    0015(A1 신규) 송신 → 0016 ACK(SC) → 0017 Result 수신 → 0018 ResultACK 송신
    ...    규격 A1 이 요구하는 17개 필드는 cds_variables.robot 기본값으로 전달된다
    ...    (Body 는 코드와 무관하게 항상 327B).
    ...    ※ 단말·망 필드(${CDS_NETWORK} 등)가 비어 있으면 공백으로 나가고 PG 는 그래도
    ...       SC 를 준다. 실환경 값을 채워야 실제 검증이 된다.
    ...
    ...    [성공 판단 기준] 전문 흐름(SC)만으로는 판정하지 않는다. PDB 조회 3건이
    ...    **모두 1** 이어야 성공이다 — PG.SDM 이 가입자 테이블에 실제로 반영했는지를 본다.
    ...      SELECT COUNT(*) FROM T_5G_SUBS_PROFILE WHERE MDN='${CDS_MDN}'
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE WHERE MDN='${CDS_MDN}' AND SVC_ID='DATA_USAGE_LEVEL'
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE WHERE MDN='${CDS_MDN}' AND SVC_ID='DATA_USAGE_LEVEL_2'
    ...    반영이 비동기라 ${CDS_DB_WAIT} 동안 재조회한다.
    ...    ※ PDB 접속 문자열(${PDB_CONNSTR})이 비어 있으면 이 TC 뿐 아니라 슈트 전체가
    ...       서지 않는다(Suite Setup 에서 접속한다). config/env/<env>.py 에 채울 것.
    [Tags]    cds    command    validation    db
    Command Download Flow    ${CDS_CODE_A1}
    Verify Subscriber Provisioned In PDB    ${CDS_MDN}
    

TC-CDS-003 1X (HFC가입) - CDS 전문 + UPM Subs-Info + PDB
    [Documentation]
    ...    0015(1X HFC 서비스 가입) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...
    ...    **1X 는 CDS 에서 끝나지 않는다.** PG.BSUBS 가 이어서 UPM 으로
    ...    Subs-Info-Request(0x07)를 밀고, UPM 이 Cell 정보를 담아 0x08 로 답해야
    ...    흐름이 완결된다. 그래서 이 TC 는 **세 구간을 한 번에** 본다.
    ...
    ...      1) CDS    : 0015 → 0016(SC) → 0017 → 0018
    ...      2) PG.SDM : T_CDS_ORDER_HIST → T_5G_SUBS_SERVICE
    ...      3) PDB    : 존 서비스 반영 확인
    ...      4) UPM    : PG.BSUBS → 0x07 수신 → 0x08(result-code=${UPM_RC_SUCCESS}) 응답
    ...                  (구 TC-UPM-301. UPM 슈트에는 1X 를 보낼 방법이 없어 트리거를
    ...                   쥔 이쪽으로 옮겼다 — 거기서는 주석 처리돼 있다)
    ...      5) PCF    : 도구가 PCF 역할로 SBI Listen — BSUBS→PCF Cell List 1건 수신
    ...                  (SNOTI→PCF 가입자 Noti 는 1X/1Y 에서 나가지 않는다 — 아래 ★)
    ...
    ...    [성공 판단 기준]
    ...      · UPM 0x07 의 mdn / branch-name / event-timestamp 형식이 유효하고
    ...        tid·service-id 가 있으며, mdn 이 1X 를 보낸 가입자(${CDS_MDN})와 같을 것
    ...      · PDB 에 존 서비스 행이 **1건 이상** 있을 것
    ...        SELECT COUNT(*) FROM T_5G_SUBS_SERVICE
    ...         WHERE MDN='${CDS_MDN}' AND SVC_ID='ZONE_SVC_D' AND SVC_TYPE='D' AND JOB_CODE='1X'
    ...
    ...      · BSUBS→PCF Cell List Noti 가 ${CDS_NOTI_WAIT} 안에 도착하고 본문에 ${CDS_MDN} 이 있을 것
    ...
    ...    ★ 0x08 응답을 보내는 것까지가 이 TC 의 일이다. 안 보내면 PG 가 UPM 응답을
    ...      기다리다 재시도로 넘어가 **뒤따르는 TC 의 PDB 판정이 흔들린다.**
    ...    ★ **SNOTI→PCF 가입자 Noti 는 기다리지 않는다** — PG.SDM 이 1X/1Y 에 대해서는
    ...      RBUS NOTI 를 보내지 않아 SNOTI 가 깨지 않기 때문이다. 오지 않는 알림을
    ...      기다리면 전문이 멀쩡해도 TC 가 실패한다. 근거는 docs/callflow/cds_callflow.md#cds-1x.
    ...    ★ Cell List 판정은 `since` 로 0x08 응답 **이후 도착분**만 본다. 경로 필터
    ...      (${CDS_NOTI_PATH_CELL})가 비어 있어 "무엇이든 왔는가" 만 보는 상태라,
    ...      0x08 보다 먼저 도착한 알림이 있으면 그걸 집어 통과해 버리기 때문이다.
    ...      실 PG 경로가 확인되면 그 변수를 채울 것.
    ...    ★ **PCF SBI 알림이 왔는지는 이 TC 가 판정한다.** Suite Setup 은 Listen 만
    ...      열고 접속을 기다리지 않는다 — PG 는 보낼 알림이 생겼을 때 비로소 붙기
    ...      때문이다. 여기서 ${CDS_NOTI_WAIT} 동안 기다려 도착으로 판정한다.
    ...      ${SNOTI_PCF_NOTI}=${FALSE}(--no-sbi) 면 이 단계를 통째로 건너뛴다.
    ...    ★ 이 판정은 **SA(5G) 가입자 전제**다 — LTE 는 SBI 가 아니라 RBUS 라
    ...      아무것도 안 들어온다(tests/cds/SPEC.md).
    ...    ※ 구간별로 끌 수 있다(끄면 접속·Listen 자체를 하지 않는다).
    ...       --variable CDS_UPM_VERIFY:False    --variable SNOTI_PCF_NOTI:False
    [Tags]    cds    command    validation    db    upm    noti
    # 수신 상태 리셋은 Test Setup(`CDS Test Setup`)이 **모든 TC 에서** 한다.
    Command Download Flow    ${CDS_CODE_1X}    addr=${CDS_ADDR}
    Verify Zone Service Subscribed In PDB    ${CDS_MDN}
    # 이후 D3/C1/G1/Z1 의 알림 경로가 BSUBS 로 바뀐다(HFC 가입 상태)
    Set HFC Subscribed    ${TRUE}
    # SNOTI → PCF 가입자 정보 변경 통보는 여기서 검증하지 않는다.
    # 1X/1Y 는 PG.SDM 이 RBUS NOTI 를 보내지 않아 SNOTI 가 깨지 않고, 따라서 그
    # 알림이 애초에 나가지 않는다(docs/callflow/cds_callflow.md#cds-1x). 다른 업무 코드에 대해
    # 이 구간을 보게 되면 그때 ${CDS_NOTI_PATH_SUBS} 와 함께 살린다.
    #
    # Cell List 는 아래 0x08 응답 **뒤에** 나가므로, 그 이후 도착분만 보도록
    # 기준 시각을 먼저 뜬다 — 경로 필터가 비어 있어 아무 알림이나 집기 때문이다.
    ${since}=    Noti Timestamp
    Verify UPM Subs Info Notified    mdn=${CDS_MDN}
    # BSUBS → PCF Cell List (0x08 로 준 Cell 정보가 PCF 로 나간다)
    Verify PCF Noti Received    label=Cell List (BSUBS→PCF)
    ...    path=${CDS_NOTI_PATH_CELL}    body=${CDS_MDN}    since=${since}


TC-CDS-004 1Y (HFC해지)
    [Documentation]
    ...    0015(1Y HFC 서비스 해지) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...
    ...    [성공 판단 기준] 세 구간을 본다.
    ...      1) PDB : TC-CDS-003 이 넣은 존 서비스가 **0건**이어야 한다.
    ...         SELECT COUNT(*) FROM T_5G_SUBS_SERVICE WHERE MDN='${CDS_MDN}' AND SVC_ID='ZONE_SVC_D'
    ...         SVC_TYPE·JOB_CODE 를 걸지 않는다 — 어떤 형태로든 남아 있으면 해지가 덜 된 것이다.
    ...      2) UPM : PG.BSUBS → Subs-Info-Request(0x07) 수신 → 0x08 응답.
    ...         **1Y 도 1X 와 같이 UPM 을 탄다** — 해지도 Cell 정보를 정리해야 하기 때문이다.
    ...
    ...    ★ 0x08 응답을 보내는 것까지가 이 TC 의 일이다(003 과 같다). 안 보내면 PG 가
    ...      UPM 응답을 기다리다 재시도로 넘어가 **뒤따르는 TC 의 PDB 판정이 흔들린다.**
    ...      3) PCF : BSUBS → SNOTI → PCF SBI Noti 도착. 1Y 도 **알림이 나간다** —
    ...         SDM 이 RBUS NOTI 를 보내지 않을 뿐 BSUBS 가 SNOTI 를 깨운다(규칙 1).
    ...         0x08 응답 뒤에 나가므로 `since` 로 그 이후 도착분만 본다.
    ...    ※ --variable CDS_UPM_VERIFY:False (--no-upm) 면 2)를 건너뛴다.
    [Tags]    cds    command    validation    db    upm    noti
    Command Download Flow    ${CDS_CODE_1Y}
    Verify Zone Service Released In PDB    ${CDS_MDN}
    # 이후 D3/C1/G1/Z1 의 알림 경로가 SDM 으로 돌아간다(HFC 미가입 상태)
    Set HFC Subscribed    ${FALSE}
    # 알림은 0x08 응답 **뒤에** 나가므로 그 이후 도착분만 보도록 기준 시각을 먼저 뜬다
    # (003 과 같은 구조 — 경로 필터가 비어 있어 아무 알림이나 집기 때문이다).
    ${since}=    Noti Timestamp
    # PG.BSUBS → UPM Subs-Info(0x07) 수신 → 0x08 응답 (1X 와 같은 구간)
    Verify UPM Subs Info Notified    mdn=${CDS_MDN}
    # BSUBS → SNOTI → PCF SBI Noti
    Verify SBI Noti Sent    ${CDS_CODE_1Y}    since=${since}

TC-CDS-005 I2 (부가서비스신청)
    [Documentation]
    ...    0015(I2 부가서비스신청) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...
    ...    [성공 판단 기준] 아래 5개 조건을 모두 만족하는 행이 **1건 이상**이어야 성공이다.
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE
    ...       WHERE MDN='${CDS_MDN}' AND SVC_TYPE='N' AND JOB_CODE='I2'
    ...             AND "LIMIT"='Y' AND SVC_ID='YOUNG_HARM_INFO_BLOCK'
    [Tags]    cds    command    validation    db    noti
    Command Download Flow    ${CDS_CODE_I2}
    Verify Addon Service Subscribed In PDB    ${CDS_MDN}
    Verify SBI Noti Sent    ${CDS_CODE_I2}

TC-CDS-006 I3 (부가서비스해지)
    [Documentation]
    ...    0015(I3 부가서비스해지) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...
    ...    [성공 판단 기준] TC-CDS-005 가 넣은 부가서비스가 **0건**이어야 성공이다.
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE
    ...       WHERE MDN='${CDS_MDN}' AND SVC_ID='YOUNG_HARM_INFO_BLOCK'
    [Tags]    cds    command    validation    db    noti
    Command Download Flow    ${CDS_CODE_I3}
    Verify Addon Service Released In PDB    ${CDS_MDN}
    Verify SBI Noti Sent    ${CDS_CODE_I3}

TC-CDS-007 C1 (기기변경)
    [Documentation]
    ...    0015(C1 기기변경) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...    C1 은 MDN 이 바뀌지 않고 단말만 바뀌므로 new_min 과 단말 모델코드를 넘긴다.
    ...    C1 분기는 min ← mdn 을 강제하고 new_mdn 을 선언하지 않는다(CdsHelper).
    ...
    ...    [성공 판단 기준] 기존 서비스가 **하나도 빠짐없이 C1 으로 다시 쓰였는지**를 본다.
    ...      수행 전: SELECT SVC_ID, COUNT(*) ... WHERE MDN=?                   GROUP BY SVC_ID
    ...      수행 후: SELECT SVC_ID, COUNT(*) ... WHERE MDN=? AND JOB_CODE='C1' GROUP BY SVC_ID
    ...    두 집계가 SVC_ID 별로 완전히 같아야 성공이다.
    [Tags]    cds    command    validation    db    noti
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}


TC-CDS-008 C1 (기기변경) - 네트워크 ID 0011
    [Documentation]
    ...    TC-CDS-007 과 같은 C1 을 netId(NETWORK_ID) 만 ${CDS_NETWORK_0011} 로 바꿔 보낸다.
    ...    기본값(${CDS_NETWORK}) 외의 망 플래그(WCDMA CDMA WiBro LTE 5G 순)에서도 C1 이 반영되는지 본다.
    ...    ※ 4자리 값이라 8B 필드에 공백 4칸이 붙어 나간다(기본값 10011 은 5자리 + 공백 3칸).
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    ...    ※ netId 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    netid
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    network=${CDS_NETWORK_0011}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}

TC-CDS-009 C1 (기기변경) - 네트워크 ID 0010
    [Documentation]
    ...    TC-CDS-008 과 같고 netId 만 ${CDS_NETWORK_0010} 이다.
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    [Tags]    cds    command    validation    db    noti    netid
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    network=${CDS_NETWORK_0010}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}

TC-CDS-010 C1 (기기변경) - 네트워크 ID 1001
    [Documentation]
    ...    TC-CDS-008 과 같고 netId 만 ${CDS_NETWORK_1001} 이다.
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    [Tags]    cds    command    validation    db    noti    netid
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    network=${CDS_NETWORK_1001}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}

TC-CDS-011 C1 (기기변경) - 단말 유형 W
    [Documentation]
    ...    TC-CDS-007 과 같은 C1 을 devceType(UE_DEVICE_TYPE)만 ${CDS_DEVICE_TYPE_W}(3G) 로 바꿔 보낸다.
    ...    devceType 은 W=3G L=LTE N=NSA S=SA (Null=LTE), 기본값(${CDS_DEVICE_TYPE})은 L 이다.
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    ...    ※ devceType 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    device-type
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    device_type=${CDS_DEVICE_TYPE_W}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}

TC-CDS-012 C1 (기기변경) - 단말 유형 L
    [Documentation]
    ...    TC-CDS-007 과 같은 C1 을 devceType(UE_DEVICE_TYPE)만 ${CDS_DEVICE_TYPE_L}(LTE) 로 바꿔 보낸다.
    ...    devceType 은 W=3G L=LTE N=NSA S=SA (Null=LTE), 기본값(${CDS_DEVICE_TYPE})은 L 이다.
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    ...    ※ devceType 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    device-type
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    device_type=${CDS_DEVICE_TYPE_L}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}

TC-CDS-013 C1 (기기변경) - 단말 유형 S
    [Documentation]
    ...    TC-CDS-007 과 같은 C1 을 devceType(UE_DEVICE_TYPE)만 ${CDS_DEVICE_TYPE_S}(SA) 로 바꿔 보낸다.
    ...    devceType 은 W=3G L=LTE N=NSA S=SA (Null=LTE), 기본값(${CDS_DEVICE_TYPE})은 L 이다.
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    ...    ※ devceType 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    device-type
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    device_type=${CDS_DEVICE_TYPE_S}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}

TC-CDS-014 C1 (기기변경) - 단말 유형 N
    [Documentation]
    ...    TC-CDS-007 과 같은 C1 을 devceType(UE_DEVICE_TYPE)만 ${CDS_DEVICE_TYPE_N}(NSA) 로 바꿔 보낸다.
    ...    devceType 은 W=3G L=LTE N=NSA S=SA (Null=LTE), 기본값(${CDS_DEVICE_TYPE})은 L 이다.
    ...
    ...    [성공 판단 기준] TC-CDS-007 과 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계.
    ...    ※ devceType 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    device-type
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_C1}    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    ...    device_type=${CDS_DEVICE_TYPE_N}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_C1}


TC-CDS-015 G1 (정보변경)
    [Documentation]
    ...    0015(G1 정보변경) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...
    ...    G1 은 바뀐 정보(OS 버전)를 실어 보낸다.
    ...
    ...    [성공 판단 기준] TC-CDS-007(C1)과 같은 방식이다 — 수행 전 SVC_ID 별 행 수와
    ...    수행 후 JOB_CODE='G1' 집계가 같아야 성공이다.
    [Tags]    cds    command    validation    db    noti
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_G1}    os_ver=${CDS_NEW_OS_VER}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_G1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_G1}

TC-CDS-016 G1 (정보변경) - 3G(01)
    [Documentation]
    ...    TC-CDS-015 와 같은 G1 을 produGenType(PRODUCT_GEN_TYPE)만 ${CDS_PROD_TYPE_01}(3G) 로 바꿔 보낸다.
    ...    produGenType 은 01=3G 02=LTE 03=5G, 기본값(${CDS_PROD_TYPE})은 02 다.
    ...
    ...    [성공 판단 기준] TC-CDS-015 와 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='G1' 집계.
    ...    ※ produGenType 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    prod-gen-type
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_G1}    os_ver=${CDS_NEW_OS_VER}
    ...    product_type=${CDS_PROD_TYPE_01}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_G1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_G1}

TC-CDS-017 G1 (정보변경) - 5G(03)
    [Documentation]
    ...    TC-CDS-015 와 같은 G1 을 produGenType(PRODUCT_GEN_TYPE)만 ${CDS_PROD_TYPE_03}(5G) 로 바꿔 보낸다.
    ...    produGenType 은 01=3G 02=LTE 03=5G, 기본값(${CDS_PROD_TYPE})은 02 다.
    ...
    ...    [성공 판단 기준] TC-CDS-015 와 같다 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='G1' 집계.
    ...    ※ produGenType 값 자체가 PDB 에 어떻게 남는지는 판정하지 않는다.
    [Tags]    cds    command    validation    db    noti    prod-gen-type
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    Command Download Flow    ${CDS_CODE_G1}    os_ver=${CDS_NEW_OS_VER}
    ...    product_type=${CDS_PROD_TYPE_03}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_G1}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_G1}


# ════════════════════════════════════════════════════════════════
# 쿠폰 / 옵션 계열 — Y9 / K1~K6 / SS / ST
#
# 전문 필드 집합은 CDS 시뮬레이터 GenCds.py 의 gen() 분기에서 뽑았고(2026-08-10 대조),
# PDB 판정 기준은 같은 날 지정된 표를 따른다.
#
# 판정은 앞의 코드들과 같은 **가입자 서비스 테이블**(T_5G_SUBS_SERVICE)이 주다.
# 다만 K1 은 가입과 동시에 만료 예약이 걸리므로 **예약 큐**(T_5G_RESERVED_JOB)
# 적재를 한 건 더 본다.
#
# ★ 예약 큐에 적재되는 JOB_CODE 는 인입 코드와 다르다 — K1 이 K3 로 들어간다.
#   K3 는 CDS 인입이 아니라 만료 시각에 PG.RDS 가 스스로 만드는 것이다.
# ★ K2 의 판정 기준은 MDN+R17+CNUM 삭제다. 해지·만료·취소가 서로 구분되지 않으므로
#   핀(${CDS_COUPON_PIN_K1})으로만 자기 결과를 가려낸다.
# ★ ${CDS_START_TIME} 이 과거면 가입하자마자 만료 예약이 실행돼 서비스 행이 사라진다
#   → 가입 판정(018)이 이유 없이 실패한다(cds_variables.robot 참조).
# ════════════════════════════════════════════════════════════════

TC-CDS-018 K1 (Data(Time) 쿠폰 가입)
    [Documentation]
    ...    0015(K1) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...    필드: mdn / limit / start_time / coupon_type / coupon_pin / coupon_category
    ...
    ...    [성공 판단 기준] 조회 2건이 **모두** 만족돼야 성공이다.
    ...      1. 서비스 저장 — 1건 이상
    ...         SELECT COUNT(*) FROM T_5G_SUBS_SERVICE
    ...          WHERE MDN='${CDS_MDN}' AND SVC_ID='${CDS_DB_SVC_COUPON}' AND SVC_TYPE='${CDS_DB_SVC_TYPE_N}'
    ...                AND JOB_CODE='${CDS_CODE_K1}'
    ...                AND "LIMIT"='${CDS_DB_LIMIT_K1}' AND LIMIT_VALID_TIME='${CDS_LIMIT_VALID_TIME}'
    ...                AND CNUM='${CDS_COUPON_PIN_K1}'
    ...      2. 예약 큐 적재 — 1건 이상 (JOB_CODE='${CDS_DB_RSV_JOB_K1}', 만료 예약)
    ...
    ...    CNUM 이 쿠폰 핀이 들어가는 컬럼이다. TIME_PERIOD_ID 는 판정 조건이 아니다(WHERE 절에서 뺐다).
    ...    ※ ${CDS_COUPON_CATEGORY} 가 T/P 가 아니면 Syncer 가 Invalid 로 걸러 **예약을
    ...       넣지 않는다** — 전문 흐름은 SC 로 통과하고 조회 2번째에서만 실패한다.
    ...
    ...    이 쿠폰은 TC-CDS-019(K2)이 같은 핀으로 해지해 정리한다.
    [Tags]    cds    command    validation    db    coupon    noti
    Command Download Flow    ${CDS_CODE_K1}
    ...    start_time=${CDS_START_TIME}            coupon_type=${CDS_COUPON_TYPE}
    ...    coupon_pin=${CDS_COUPON_PIN_K1}         coupon_category=${CDS_COUPON_CATEGORY}
    Verify Coupon Service Subscribed In PDB
    ...    ${CDS_MDN}    ${CDS_CODE_K1}    ${CDS_DB_LIMIT_K1}    ${CDS_COUPON_PIN_K1}
    Verify Reserved Job Created In PDB    ${CDS_MDN}    ${CDS_DB_RSV_JOB_K1}    ${CDS_COUPON_PIN_K1}
    Verify SBI Noti Sent    ${CDS_CODE_K1}


TC-CDS-019 K2 (Data(Time) 쿠폰 해지)
    [Documentation]
    ...    0015(K2) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...    필드: mdn / limit / coupon_pin
    ...
    ...    [성공 판단 기준] TC-CDS-018(K1)가 넣은 쿠폰 행이 **0건**이어야 성공이다.
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE
    ...       WHERE MDN='${CDS_MDN}' AND SVC_ID='${CDS_DB_SVC_COUPON}' AND CNUM='${CDS_COUPON_PIN_K1}'
    ...
    ...    ※ 0건은 "해지됐다"와 "원래 없었다"를 구분하지 못한다 — TC-CDS-018 가 같은 핀으로
    ...       먼저 도는 것을 전제로 한다. 단독 실행하면 그냥 통과한다.
    [Tags]    cds    command    validation    db    coupon    noti
    Command Download Flow    ${CDS_CODE_K2}    coupon_pin=${CDS_COUPON_PIN_K1}
    Verify Coupon Service Released In PDB    ${CDS_MDN}    ${CDS_COUPON_PIN_K1}
    Verify SBI Noti Sent    ${CDS_CODE_K2}





TC-CDS-020 K1 (Data(Time) 쿠폰 만료)
    [Documentation]
    ...    **도구가 만료 전문을 보내지 않는 유일한 TC 다.** 쿠폰을 하나 가입시켜 두고
    ...    PG.RDS 가 유효기간이 지난 예약을 집어 지울 때까지 기다린다.
    ...    만료 코드(K3)는 CDS 로 인입되는 전문이 아니다 — K1 가입 때 예약 큐
    ...    (T_5G_RESERVED_JOB, JOB_CODE=${CDS_DB_RSV_JOB_K1})에 걸린 것을 RDS 가 만든다.
    ...
    ...    **이 TC 는 자기 전제를 직접 만든다.** 만료될 쿠폰이 없으면 삭제 판정이
    ...    "원래 없었다"로 그냥 통과하기 때문이다. 그래서 앞에 K1 을 전용 핀
    ...    (${CDS_COUPON_PIN_K3})으로 보내 쿠폰을 만들어 둔다. 이 선행 송신은 검증
    ...    대상이 아니라 준비 동작이지만, 실패하면 뒤의 판정이 무의미해지므로
    ...    가입과 예약 적재까지 확인하고 넘어간다.
    ...
    ...    ★ 이 TC 의 K1 만 START_TIME 을 **현재 시각 기준**으로 보낸다(다른 TC 는 먼 미래인
    ...      ${CDS_START_TIME}). 만료를 보려면 유효기간이 이미 찬 쿠폰이어야 하기
    ...      때문이다. 값은 `Current CDS Start Time` 이 만들고, 같은 값을 LIMIT_VALID_TIME
    ...      판정에도 그대로 쓴다 — 조회 때 다시 부르면 분이 넘어가는 순간 어긋난다.
    ...
    ...      그 대가로 **가입 확인 단계에 경합이 있다.** START_TIME 이 이미 지나 있으면
    ...      RDS 가 가입 확인보다 먼저 지워버릴 수 있다. 그러면 이 TC 는 가입 확인에서
    ...      실패한다(만료 자체는 정상 동작이다).
    ...      → 그때는 ${CDS_K3_START_OFFSET_MIN}(분)을 1~2 로 올려 여유를 준다.
    ...        전문 형식이 분까지만 담아서 조정 단위가 분이다.
    ...        --variable CDS_K3_START_OFFSET_MIN:2 로 한 번만 바꿔 볼 수도 있다.
    ...
    ...    [성공 판단 기준] 만료된 뒤 그 핀의 쿠폰 행이 **0건**이어야 성공이다.
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE
    ...       WHERE MDN='${CDS_MDN}' AND SVC_ID='${CDS_DB_SVC_COUPON}' AND CNUM='${CDS_COUPON_PIN_K3}'
    ...    K2(해지)와 **판정 기준이 완전히 같다** — 둘을 서로 구분하지 못한다.
    ...    그래서 핀을 나눠 쓴다(${CDS_COUPON_PIN_K1} / ${CDS_COUPON_PIN_K3}).
    ...
    ...    ★ **느리다.** 전문 반영이 아니라 RDS 폴링을 기다리므로 최대
    ...      ${CDS_EXPIRE_WAIT} 걸린다. 빼려면 --exclude slow.
    [Tags]    cds    command    validation    db    coupon    noti    slow
    # 준비: 만료될 쿠폰을 K1 으로 가입시킨다 (START_TIME = 현재 시각 ± 오프셋)
    ${start_time}    ${valid_time}=    Current CDS Start Time    ${CDS_K3_START_OFFSET_MIN}
    Log    [TC-020] K1 START_TIME=${start_time} → LIMIT_VALID_TIME=${valid_time}
    ${since}=    Noti Timestamp
    Command Download Flow    ${CDS_CODE_K1}
    ...    start_time=${start_time}                coupon_type=${CDS_COUPON_TYPE}
    ...    coupon_pin=${CDS_COUPON_PIN_K3}         coupon_category=${CDS_COUPON_CATEGORY}
    Verify Coupon Service Subscribed In PDB
    ...    ${CDS_MDN}    ${CDS_CODE_K1}    ${CDS_DB_LIMIT_K1}    ${CDS_COUPON_PIN_K3}
    ...    limit_valid_time=${valid_time}
    Verify Reserved Job Created In PDB    ${CDS_MDN}    ${CDS_DB_RSV_JOB_K1}    ${CDS_COUPON_PIN_K3}
    Verify SBI Noti Sent    ${CDS_CODE_K1}    since=${since}
    # 검증: 여기서는 아무것도 보내지 않는다. RDS 가 지울 때까지 기다리기만 한다.
    Verify Coupon Service Released In PDB    ${CDS_MDN}    ${CDS_COUPON_PIN_K3}
    ...    wait=${CDS_EXPIRE_WAIT}    interval=${CDS_EXPIRE_WAIT_INTERVAL}


# ════════════════════════════════════════════════════════════════
# 번호변경 → 해지 (체인의 끝)
# ════════════════════════════════════════════════════════════════

TC-CDS-021 D3 (번호변경)
    [Documentation]
    ...    0015(D3 번호변경) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...    성공하면 가입자의 현재 번호가 new_mdn 으로 바뀌므로 ${CDS_ACTIVE_MDN} 을 갱신한다.
    ...    이후 TC-CDS-022(Z1)가 이 값을 대상으로 동작한다.
    ...
    ...    [성공 판단 기준] C1/G1 과 같은 전후 비교인데 **번호가 바뀌는 것이 다르다.**
    ...      수행 전: MDN = 바뀌기 전 번호(${CDS_ACTIVE_MDN})
    ...      수행 후: MDN = 바뀐 번호(${CDS_NEW_MDN}) AND JOB_CODE='D3'
    ...    옛 번호의 서비스가 새 번호로 그대로 옮겨졌는지를 보는 셈이다.
    [Tags]    cds    command    validation    db    noti
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_ACTIVE_MDN}
    Command Download Flow    ${CDS_CODE_D3}    new_mdn=${CDS_NEW_MDN}    new_min=${CDS_NEW_MIN}
    Set Suite Variable    ${CDS_ACTIVE_MDN}    ${CDS_NEW_MDN}
    Verify Service Counts Preserved In PDB    ${CDS_NEW_MDN}    ${CDS_CODE_D3}    ${before}
    Verify SBI Noti Sent    ${CDS_CODE_D3}

TC-CDS-022 Z1 (가입해지) - 번호변경 후 변경된 번호
    [Documentation]
    ...    021(D3)로 바뀐 번호(${CDS_ACTIVE_MDN})로 0015(Z1) 송신 → 0016 ACK → 0017 Result → 0018 ResultACK
    ...    HFC 구간(024~027)에 들어가기 전에 가입자를 **한 번 정리**하고, 023(A1)로 원래 번호(${CDS_MDN})에 다시 가입시킨다.
    ...    이때 HFC 는 미가입(004 가 해지) 이라 알림은 SDM 경로, Z1 은 SBI Noti 예외 코드다.
    ...
    ...    [성공 판단 기준] TC-CDS-028 와 같다 — PROFILE / SERVICE(SVC_ID 무관) 모두 **0건**.
    ...    ※ 0건은 "원래 없었다"와 구분되지 않는다 — 021 로 가입자가 있는 상태에서 도는 것을 전제로 한다.
    [Tags]    cds    command    validation    db
    Command Download Flow    ${CDS_CODE_Z1}    mdn=${CDS_ACTIVE_MDN}
    Verify Subscriber Removed From PDB    ${CDS_ACTIVE_MDN}

TC-CDS-023 A1 (신규가입) - 원래 번호로 재가입
    [Documentation]
    ...    022(Z1)으로 변경 번호를 정리한 뒤 **원래 번호(${CDS_MDN})** 로 0015(A1) 송신 → 0016 ACK → 0017 Result → 0018 ResultACK
    ...    HFC 구간(024~027)이 쓸 가입자를 ${CDS_MDN} 으로 다시 만든다. 이 TC 부터 대상은 ${CDS_MDN} 이다.
    ...    ${CDS_ACTIVE_MDN} 은 건드리지 않는다(021 가 바꾼 값 그대로 — 027 D3 가 갱신하고 028 Z1 이 그 값을 정리한다).
    ...
    ...    [성공 판단 기준] TC-CDS-002 와 같다 — PROFILE 1건 + SERVICE(DATA_USAGE_LEVEL / _2) 각 1건.
    [Tags]    cds    command    validation    db
    Command Download Flow    ${CDS_CODE_A1}    mdn=${CDS_MDN}    min=${CDS_MIN}
    Verify Subscriber Provisioned In PDB    ${CDS_MDN}


# ════════════════════════════════════════════════════════════════
# HFC 가입 상태에서 C1 / G1 / D3 (TC-CDS-024 ~ 027)
#
# 007/015/021 는 004(1Y)가 HFC 를 해지한 **뒤**에 돌아 SDM 경로만 탄다.
# 여기서는 HFC 를 다시 가입시킨 상태에서 같은 코드를 보내 **BSUBS 분기(규칙 2)**
# 와 PG.BSUBS → UPM 왕복을 본다.
#   C1 / G1 : 0x0d Info-Change-Request → 0x0e   (UPM TC-311 이 못 돌던 구간)
#   D3      : 0x05 Subs-Change-Request → 0x06   (UPM TC-321 이 못 돌던 구간)
# 대상은 ${CDS_MDN} — 022(Z1)로 변경 번호를 정리하고 023(A1)로 원래 번호에 다시 가입시킨 상태다.
# 027(D3)는 ${CDS_MDN} → ${CDS_NEW_MDN} 으로 다시 번호를 바꾼다. 028(Z1)가 바뀐 번호를 정리한다.
# ════════════════════════════════════════════════════════════════

TC-CDS-024 1X (HFC 재가입 - C1/G1/D3 선행)
    [Documentation]
    ...    TC-CDS-025 ~ 027 의 전제를 만든다 — ${CDS_MDN} 을 HFC **가입** 상태로 되돌린다.
    ...    TC-CDS-003 과 같은 판정이다(PDB 존 서비스 1건 이상 + UPM 0x07 → 0x08).
    ...    성공하면 ${CDS_HFC_SUBSCRIBED} 를 켜 이후 알림 경로를 BSUBS 로 본다.
    ...    ※ 앞선 1Y(004)로 해지돼 있어야 가입이 받아들여진다. 단독 실행하면 기가입 상태에 따라 달라진다.
    [Tags]    cds    command    validation    db    upm    noti
    Command Download Flow    ${CDS_CODE_1X}    mdn=${CDS_MDN}    addr=${CDS_ADDR}
    Verify Zone Service Subscribed In PDB    ${CDS_MDN}
    Set HFC Subscribed    ${TRUE}
    ${since}=    Noti Timestamp
    Verify UPM Subs Info Notified    mdn=${CDS_MDN}
    Verify PCF Noti Received    label=Cell List (BSUBS→PCF)
    ...    path=${CDS_NOTI_PATH_CELL}    body=${CDS_MDN}    since=${since}

TC-CDS-025 C1 (기기변경) - HFC 가입 상태
    [Documentation]
    ...    HFC 가입 상태에서 0015(C1) 송신 → 0016 ACK → 0017 Result → 0018 ResultACK
    ...
    ...    [성공 판단 기준] 세 구간을 모두 본다.
    ...      1) PDB : TC-CDS-007 과 같은 전후 비교 — 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='C1' 집계
    ...      2) UPM : PG.BSUBS → Info-Change-Request(0x0d, code-type=06) 수신 → 0x0e 응답
    ...      3) PCF : SBI Noti 도착 (SDM 경유 + BSUBS 경유가 겹칠 수 있어 "1건 이상"만 본다)
    ...    ★ 0x0e 를 돌려주는 것까지가 이 TC 의 일이다(안 주면 PG 재시도로 뒤 TC 가 흔들린다).
    ...    ※ --variable CDS_UPM_VERIFY:False (--no-upm) 면 2)를 건너뛴다.
    [Tags]    cds    command    validation    db    upm    noti
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    ${since}=    Noti Timestamp
    Command Download Flow    ${CDS_CODE_C1}    mdn=${CDS_MDN}
    ...    new_min=${CDS_NEW_MIN}    device_model=${CDS_NEW_DEVICE_MODEL}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_C1}    ${before}
    Verify UPM Info Change Notified    mdn=${CDS_MDN}
    Verify SBI Noti Sent    ${CDS_CODE_C1}    since=${since}

TC-CDS-026 G1 (정보변경) - HFC 가입 상태
    [Documentation]
    ...    HFC 가입 상태에서 0015(G1) 송신 → 0016 ACK → 0017 Result → 0018 ResultACK
    ...    G1 은 바뀐 정보(OS 버전)를 싣는다.
    ...
    ...    [성공 판단 기준] TC-CDS-025(C1)와 같은 세 구간이다.
    ...      1) PDB : 수행 전 SVC_ID 별 행 수 == 수행 후 JOB_CODE='G1' 집계
    ...      2) UPM : Info-Change-Request(0x0d) 수신 → 0x0e 응답
    ...      3) PCF : SBI Noti 도착
    [Tags]    cds    command    validation    db    upm    noti
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    ${since}=    Noti Timestamp
    Command Download Flow    ${CDS_CODE_G1}    mdn=${CDS_MDN}    os_ver=${CDS_NEW_OS_VER}
    Verify Service Counts Preserved In PDB    ${CDS_MDN}    ${CDS_CODE_G1}    ${before}
    Verify UPM Info Change Notified    mdn=${CDS_MDN}
    Verify SBI Noti Sent    ${CDS_CODE_G1}    since=${since}

TC-CDS-027 D3 (번호변경) - HFC 가입 상태
    [Documentation]
    ...    HFC 가입 상태에서 0015(D3) 송신 → 0016 ACK → 0017 Result → 0018 ResultACK
    ...    ${CDS_MDN} → ${CDS_NEW_MDN} 으로 번호를 바꾸고 ${CDS_ACTIVE_MDN} 을 바뀐 번호로 갱신한다
    ...    (이후 028 Z1 의 대상).
    ...
    ...    [성공 판단 기준] 세 구간을 본다.
    ...      1) PDB : TC-CDS-021 와 같은 전후 비교 — 옛 번호 서비스 행 수 == 새 번호의 JOB_CODE='D3' 집계
    ...      2) UPM : PG.BSUBS → Subs-Change-Request(0x05, code-type=04, mdn=옛 번호, new-mdn=새 번호)
    ...               수신 → 0x06 응답
    ...      3) PCF : SBI Noti 도착
    ...    ※ --variable CDS_UPM_VERIFY:False (--no-upm) 면 2)를 건너뛴다.
    [Tags]    cds    command    validation    db    upm    noti
    ${before}=    Capture Service Counts Per SVC_ID    ${CDS_MDN}
    ${since}=    Noti Timestamp
    Command Download Flow    ${CDS_CODE_D3}    mdn=${CDS_MDN}    new_mdn=${CDS_NEW_MDN}    new_min=${CDS_NEW_MIN}
    Set Suite Variable    ${CDS_ACTIVE_MDN}    ${CDS_NEW_MDN}
    Verify Service Counts Preserved In PDB    ${CDS_NEW_MDN}    ${CDS_CODE_D3}    ${before}
    Verify UPM Subs Change Notified    mdn=${CDS_MDN}    new_mdn=${CDS_NEW_MDN}
    Verify SBI Noti Sent    ${CDS_CODE_D3}    since=${since}

TC-CDS-028 Z1 (가입해지 - 정리)
    [Documentation]
    ...    0015(Z1 해지) 송신 → 0016 ACK(SC) → 0017 Result → 0018 ResultACK
    ...    규격 Z1 필드 15개(A1 에서 min·addSvc 를 뺀 집합)를 기본값으로 전달한다.
    ...    ※ 해지 대상은 ${CDS_ACTIVE_MDN} — TC-CDS-021(D3)이 번호를 바꿨으면 바뀐 번호,
    ...       D3 를 건너뛰었거나 실패했으면 원래 번호(${CDS_MDN})다.
    ...    가입자 자체를 없애므로 이 체인의 마지막에 둔다.
    ...
    ...    [성공 판단 기준] TC-CDS-002 와 같은 이유로 전문 흐름(SC)만으로는 판정하지
    ...    않는다. 다만 **방향이 반대다** — PDB 조회 2건이 **모두 0** 이어야 성공이고,
    ...    행이 남아 있으면 실패다.
    ...      SELECT COUNT(*) FROM T_5G_SUBS_PROFILE WHERE MDN='${CDS_ACTIVE_MDN}'
    ...      SELECT COUNT(*) FROM T_5G_SUBS_SERVICE WHERE MDN='${CDS_ACTIVE_MDN}'
    ...    서비스는 SVC_ID 를 가리지 않는다 — 해지라면 어떤 서비스도 남으면 안 된다.
    ...    반영이 비동기라 ${CDS_DB_WAIT} 동안 재조회한다.
    ...    ※ 0건은 "지워졌다"와 "원래 없었다"를 구분하지 못한다. 이 TC 는 앞선
    ...       TC-CDS-002(A1 신규가입)가 실제로 넣은 뒤에 도는 것을 전제로 한다.
    [Tags]    cds    command    validation    db
    Command Download Flow    ${CDS_CODE_Z1}    mdn=${CDS_ACTIVE_MDN}
    Verify Subscriber Removed From PDB    ${CDS_ACTIVE_MDN}

# 접속 해제(0005~0008)는 Suite Teardown(`Suite CDS Disconnect`)에서 수행한다.
# 슈트가 끝나면 반드시 해야 하는 일이라 TC 로 두면 실패·필터 시 건너뛰게 된다.
