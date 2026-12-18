*** Settings ***
Documentation
...    NWDAF 인터페이스 변수 (접속 정보 / Header / TLV TAG / 테스트 데이터)
...
...    방향: NWDAF → PG (Notification 주력, 응답 사실상 없음)
...    Body 구조: COMMON1 + (pcefQoSCtrl|enodebQoSCtl) + COMMON2 를
...               전체 MULTI_MESSAGE(0xFF) TLV 로 감싼다.

*** Variables ***

# ════════════════════════════════════════════
# NWDAF PG 접속 정보 (클라이언트 모드)
# TODO: 실환경 NWDAF 서비스 IP/Port 확인 후 교체
# ════════════════════════════════════════════
${NWDAF_HOST}             ${PG_HOST}
${NWDAF_PORT}             10305       # PG_V2.cfg NW_QOS_PORT
# 10305 를 여는 PG 프로세스 — NWQOS.vGL(Goldilocks) 빌드 G_NWQosMain. A_NWQOS201 은 Altibase 용(Standby).
# Suite Setup 이 pfmCLI 상태를 보고하고 Active 인지 확인한다(touch·재기동은 안 함, 2026-12-18).
${NWDAF_PROCESS}          G_NWQOS201
${NWDAF_TIMEOUT}          10
# 규격: Health Check Timeout 30초 (PG가 30초 이내에 Request 송신). 여유 5초 포함.
${NWDAF_HEALTHCHECK_TIMEOUT}    35

# ════════════════════════════════════════════
# NWDAF Header — Message Type (Byte0 하위 3bit)
# ════════════════════════════════════════════
${NWDAF_MT_REQ}           ${1}        # 0b001 Request
${NWDAF_MT_RESP}          ${4}        # 0b100 Response
${NWDAF_MT_NOTI}          ${2}        # 0b010 Notification ← NWDAF 주력

# ════════════════════════════════════════════
# NWDAF Service Id (Header Byte1-2)
# 규격이 QOS_CONTROL_TYPE=0x01(가입자 단위) 하나만 정의하므로 0x0305 주 사용.
# ════════════════════════════════════════════
${NWDAF_SID_SUBSCRIBER}   ${773}      # 0x0305 가입자 단위 QoS 제어

# ════════════════════════════════════════════
# PCEF_TYPE (TAG 0x0D) — 규격 1.1
# QoSHDR 묶음 분기에 사용. QOS_HDR(0x3A) flag 값과 동일.
#
# ※ 배타적 enum 이 아니라 **비트마스크**다 (PG 참조 구현이 `pcef_type & 0x02` 로 검사).
#   조합값이 유효하다 — LTE DPI 케이스는 PGW|DPI = 0x03.
# ════════════════════════════════════════════
${NWDAF_PCEF_PGW}         ${1}        # 0x01 P-GW / SMF → pcefQoSCtrl
${NWDAF_PCEF_DPI}         ${2}        # 0x02 DPI        → dpiQoSCtrl
${NWDAF_PCEF_DPI2}        ${4}        # 0x04 DPI (규격 QOS_HDR 목록 두 번째 DPI)
${NWDAF_PCEF_APRS}        ${8}        # 0x08 APRS
${NWDAF_PCEF_ENB}         ${16}       # 0x10 eNB        → enodebQoSCtl
${NWDAF_PCEF_PGW_DPI}     ${3}        # 0x01|0x02 P-GW + DPI (LTE DPI QoS 추가)

# ════════════════════════════════════════════
# QOS_CONTROL_TYPE (TAG 0x0E) — 규격 1.2
# ════════════════════════════════════════════
${NWDAF_QCT_SUBSCRIBER}   ${1}        # 0x01 가입자 단위 (현재 규격 정의된 유일 값)

# ════════════════════════════════════════════
# NETWORK (TAG 0x1F) — 규격 4.1
#
# ※ PG 수신부는 0x01/0x02/0x03 만 받는다. 그 외 값이면
#   "Unknown NetType" 을 남기고 return nfwError 로 전문을 버린다.
#   규격 표에 있는 2G(0x00) 도 거부 대상이다 — 아래 ${NWDAF_NET_2G} 사용 시 주의.
# ════════════════════════════════════════════
${NWDAF_NET_2G}           ${0}        # 0x00 ※ PG 수신부가 거부(nfwError). TC 활성화 금지
${NWDAF_NET_WCDMA}        ${1}        # 0x01
${NWDAF_NET_LTE}          ${2}        # 0x02
${NWDAF_NET_5G}           ${3}        # 0x03

# ════════════════════════════════════════════
# CONTROL_UNIT (TAG 0x40, numeric) — 규격 4.2
#
# 값은 규격 그대로 1~6 의미값만 둔다. 실제 wire 인코딩(ASCII '1' vs 바이너리 0x01)은
# TlvHelper.CONTROL_UNIT_AS_ASCII 스위치가 결정한다 — 값과 인코딩을 분리.
# ════════════════════════════════════════════
${NWDAF_CU_CELL}          ${1}
${NWDAF_CU_ENODEB}        ${2}
${NWDAF_CU_SECTOR}        ${3}
${NWDAF_CU_NODEB}         ${4}
${NWDAF_CU_RNC}           ${5}
${NWDAF_CU_WMSC}          ${6}

# ════════════════════════════════════════════
# STATUS (TAG 0x0C, string) — 규격 2.3 부하 등급
# ════════════════════════════════════════════
${NWDAF_STATUS_NORMAL}    0
${NWDAF_STATUS_MINOR}     1
${NWDAF_STATUS_MAJOR}     2
${NWDAF_STATUS_CRITICAL}  3

# ════════════════════════════════════════════
# QUICK_SUPPORT (TAG 0x3B, string) — 규격 2.5
# ════════════════════════════════════════════
${NWDAF_QUICK_NOW}        0           # 즉시제어
${NWDAF_QUICK_AFTER}      1           # update 수신 후 제어

# ════════════════════════════════════════════
# SUPPORT_TYPE (TAG 0x41) — 규격 3.2
# ════════════════════════════════════════════
${NWDAF_SUPPORT_APPLY}    ${1}        # 제어
${NWDAF_SUPPORT_RELEASE}  ${2}        # 해지

# ════════════════════════════════════════════
# ARP_QCI_FLAG (TAG 0x3F) — 규격 3.3
# ════════════════════════════════════════════
${NWDAF_ARPQCI_ARP}       ${0}
${NWDAF_ARPQCI_QCI}       ${1}
${NWDAF_ARPQCI_BOTH}      ${2}

# ════════════════════════════════════════════
# ENB_ARP (TAG 0x3C) — 규격 3.4
# ════════════════════════════════════════════
${NWDAF_ENB_ARP_BAND_35}   ${12}      # Band 3->5/1 (=Band 5)
${NWDAF_ENB_ARP_BAND_153}  ${13}      # Band 1/5->3 (=Band 1)

# ════════════════════════════════════════════
# ARP_CAPABILITY / ARP_VULNERABILITY / USER_RATIO 공통 (0=Enable, 1=Disable)
# ════════════════════════════════════════════
${NWDAF_ENABLE}           ${0}
${NWDAF_DISABLE}          ${1}

# ════════════════════════════════════════════
# NWDAF 테스트 데이터
# TODO: 실환경 PG/PDB 와 매칭되는 값으로 교체
# ════════════════════════════════════════════
${NWDAF_MIN}                   ${SUBS_MIN_LTE}
${NWDAF_MDN}                   ${SUBS_MDN_LTE}
${NWDAF_MIN_5G}                ${SUBS_MIN_5G}
${NWDAF_MDN_5G}                ${SUBS_MDN_5G}
${NWDAF_PGW_IP}                ${NET_PGW_IP}
${NWDAF_CELL_ID}               ${NET_CELL_ID}
${NWDAF_QOS_POLICY}            QoS200K
${NWDAF_QOS_POLICY_400K}       QoS400K_NoGBR
${NWDAF_QOS_POLICY_NOQOS}      NoQoS_NoGBR
${NWDAF_QCI}                   ${9}
${NWDAF_QCI_ALT}               ${6}        # QCI 값 변형 검증용
${NWDAF_TIMER}                 ${300}      # 초 단위 (5분)
${NWDAF_TIMER_UNUSED}          ${0}        # 규격 2.4 '0=미사용'
${NWDAF_CATEGORY}              A           # dpiQoSCtrl CATEGORY (참조 구현은 'A'~'F' 6쌍)
${NWDAF_DPI_TEST_TIMER}        ${250}      # PG 참조 구현 예시값
${NWDAF_RCT_3M_USAGE}          ${500}      # KB
${NWDAF_RCT_1M_USAGE}          ${150}      # KB
${NWDAF_DN_USAGE}              ${1000}     # KB
${NWDAF_USING_USER}            ${200}
${NWDAF_CELL_AVG_USAGE}        ${500}      # KB
${NWDAF_HEAVY_USER}            ${50}
${NWDAF_USER_USAGE}            ${50000}    # KB (Heavy+Medium+Light 합)

# ── datalength(과대 길이) negative TC 전용 (TC-NWDAF-034~037) ──
# PG 소스 확정값(SCMQosDefine.hpp: LEN_CATEGORY=29, LEN_QOS_POLICY=50, LEN_QCI=3)
# 보다 크게 잡되, 128(0x80) 미만으로 유지한다. CNWQosGateway.cpp::ParsingPacket 이
# 1바이트 길이 필드를 `length = *p`(signed char → short)로 읽어서, 0x80 이상을 보내면
# 음수로 부호 확장되어 포인터가 되감기고 전문 전체가 깨진다(실측: TC-NWDAF-034 로
# LEN_QOS_POLICY_OVERSIZED=200(0xC8)을 보냈더니 truncate 경고 로그도 안 찍히고
# `Unknown TAG(00) Packet ignore!`로 귀결됨 — length=-56 이 되어 두 방어 분기를 다
# 비껴간 것). 우리가 보려는 건 "버퍼 초과 시 안전하게 잘리는지"이지 이 부호 확장
# 버그가 아니므로 128 미만으로 유지한다.
${NWDAF_LEN_QOS_POLICY_OVERSIZED}    ${100}   # LEN_QOS_POLICY(50) 초과, 0x80 미만
${NWDAF_LEN_CATEGORY_OVERSIZED}      ${64}    # LEN_CATEGORY(29) 초과, 0x80 미만 — 원래 pack_string 가변
${NWDAF_LEN_QCI_OVERSIZED}           ${64}    # LEN_QCI(3) 초과, 0x80 미만
${NWDAF_PEER_CLOSE_WAIT}             ${1}     # 초. 송신 후 PG 가 끊을 시간을 잠깐 준다

# ════════════════════════════════════════════
# NWDAF TLV TAG (규격 4개 섹션에서 쓰는 태그만 정의)
# ════════════════════════════════════════════
# COMMON1 (1절, 필수)
${NWDAF_TAG_MIN}                ${1}      # 0x01 string
${NWDAF_TAG_MDN}                ${2}      # 0x02 string
${NWDAF_TAG_CREATE_DATE}        ${8}      # 0x08 string 'YYYYMMDD'
${NWDAF_TAG_CREATE_TIME}        ${9}      # 0x09 string 'HHmmss'
${NWDAF_TAG_PCEF_TYPE}          ${13}     # 0x0D uint8  0x01=PGW, 0x10=eNB
${NWDAF_TAG_QOS_CONTROL_TYPE}   ${14}     # 0x0E uint8  0x01=가입자
${NWDAF_TAG_PGW_IP_ADDRESS}     ${15}     # 0x0F string
${NWDAF_TAG_RCT_3M_USAGE}       ${56}     # 0x38 uint32 KB
${NWDAF_TAG_RCT_1M_USAGE}       ${57}     # 0x39 uint32 KB

# pcefQoSCtrl / dpiQoSCtrl (PCEF_TYPE 비트 0x01 / 0x02)
${NWDAF_TAG_QOS_HDR}            ${58}     # 0x3A uint8 flag (0x01=PGW, 0x02/0x04=DPI, 0x08=APRS, 0x10=eNB)
${NWDAF_TAG_QOS_POLICY}         ${16}     # 0x10 string (고정길이 NUL 패딩)
${NWDAF_TAG_STATUS}             ${12}     # 0x0C string '0'~'3'
${NWDAF_TAG_CATEGORY}           ${12}     # 0x0C ※ STATUS 와 동일 TAG. dpiQoSCtrl 안에서 반복 등장
${NWDAF_TAG_TIMER}              ${32}     # 0x20 pcef/dpi=uint32 sec(BE), enb=string sec
${NWDAF_TAG_QUICK_SUPPORT}      ${59}     # 0x3B string '0'|'1'
${NWDAF_LEN_QOS_POLICY}         ${16}     # TODO: PG 의 LEN_QOS_POLICY 실값 확인 (최소 13)

# enodebQoSCtl (3절, PCEF_TYPE=0x10)
${NWDAF_TAG_QCI}                ${17}     # 0x11 uint8
${NWDAF_TAG_ENB_ARP}            ${60}     # 0x3C uint8 12|13
${NWDAF_TAG_ARP_QCI_FLAG}       ${63}     # 0x3F uint8 0|1|2
${NWDAF_TAG_SUPPORT_TYPE}       ${65}     # 0x41 uint8 1|2
${NWDAF_TAG_ARP_CAPABILITY}     ${66}     # 0x42 uint8 0|1
${NWDAF_TAG_ARP_VULNERABILITY}  ${67}     # 0x43 uint8 0|1

# COMMON2 (4절, 필수)
${NWDAF_TAG_CELL_ID}            ${11}     # 0x0B string '123456:0'
${NWDAF_TAG_USING_USER}         ${26}     # 0x1A uint32 동시 가입자 수
${NWDAF_TAG_NETWORK}            ${31}     # 0x1F uint32 0|1|2|3 (4B value)
${NWDAF_TAG_DN_USAGE}           ${49}     # 0x31 uint32 KB
${NWDAF_TAG_HEAVY_USER}         ${50}     # 0x32 uint32
${NWDAF_TAG_CELL_AVG_USAGE}     ${53}     # 0x35 uint32 KB
${NWDAF_TAG_USER_USAGE}         ${54}     # 0x36 uint32 KB
${NWDAF_TAG_USER_RATIO}         ${55}     # 0x37 uint8 0|1
${NWDAF_TAG_CONTROL_UNIT}       ${64}     # 0x40 uint8 1..6

# Body wrapper
${NWDAF_TAG_MULTI_MESSAGE}      ${255}    # 0xFF
