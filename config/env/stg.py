"""stg 환경 — 검증계.

환경값(PG_HOST · TOOL_HOST · PDB_CONNSTR · SUBS_MDN/MIN_*)은 **반드시** 적는다 —
resources/variables.robot 에 기본값이 없다. 그 밖에는 resources/*_variables.robot
기본값과 **다른 값만** 적는다. 덮을 수 있는 값의 전체 목록은 config/env/dev.py 주석 참조.

TODO: 아래 값을 실제 stg 환경 값으로 교체할 것. 현재는 자리표시자다.
"""

# ── PDB 접속 (CDS · RTS · 시드 공용) ─────────────────────────────
# 완성된 ODBC 문자열을 통째로 준다 — 도구가 조립하지 않는다(예전 CDS_DB_KIND/DSN/
# HOST/... 조립 변수는 제거됐다). 비밀번호(PWD)는 파일에 적지 않는다 — 환경변수 PG_PWD_PDB_1 (DB2 는 PG_PWD_PDB_2).
#   DSN 방식      : 'DSN=PDB;UID=pdb;'
#   DSN-less 방식 : 'DRIVER=<.so 절대경로>;HOST=...;PORT=...;UID=...;CHARSET=UHC;'
#PDB_CONNSTR = 'DRIVER=/goldilocks_home/lib/libgoldilockscs-ul64.so;HOST=100.100.150.33;PORT=23110;UID=pdb;CHARSET=UHC;'   # PWD 는 환경변수 PG_PWD_PDB_1
PDB_CONNSTR = 'DSN=GOLD_GLOBAL_SS;UID=gold_ss;CHARSET=UHC;'   # PWD 는 환경변수 PG_PWD_PDB_1

PG_PROC_RESTART = False

PG_HOST = '60.30.133.120'      # TODO: stg PG IP
TOOL_HOST = '60.30.133.121'    # 도구가 도는 호스트 — PG 가 되돌아 접속하는 주소 (CDS_SESSION_*_ADDR 가 이 값을 쓴다)
PG_SSH_USER        = 'pg'

# DB 시드가 INSERT 를 1건 이상 했을 때 PG 서버에 SSH 로 차례로 실행할 명령
# (명령 사이 DB_SEED_SSH_GAP 대기). 비우면 건너뛴다 — variables.robot 참조.
# PG 가 새로 넣은 설정 행을 다시 읽게 app 을 내렸다 올린다.
# ★ dev 는 끔 — 명령 목록은 남겨 두었으니 한 번만 돌리려면 --db-seed-ssh 로 켠다.
DB_SEED_SSH_ENABLE = False
DB_SEED_SSH_CMDS   = ['stopMP app', 'startMP app']
DB_SEED_SSH_GAP    = '5s'

########################################################################################################

# PG.CDS 
CDS_DST_SYS_ID       = 'PG001'
CDS_MDN              = '01099010001'     # CDS 기본 가입자
CDS_NEW_MDN          = '01099010002'     # CDS D3 번호변경 신규 번호
CDS_MIN              = CDS_MDN[1:]
CDS_NEW_MIN          = CDS_NEW_MDN[1:]
CDS_SESSION_IMSI     = '45005' + CDS_MIN
CDS_SESSION_IMSI_NEW = '45005' + CDS_NEW_MIN
SBI_NOTI_PORT        = 11301


# PG.RDS 
RTS_MDN              = CDS_MDN           # RTS 로밍 데이터 차단 (${RTS_TEST_MDN}) — 11자리 유지


# PG.NAG (PB.BNOTI)
NAG_MDN              = '01099011001'   # HFC 가입
NAG_MDN_NO_HFC       = '01099011002'   # HFC 미가입 
NAG_MDN_NO_SESSION   = '01099011003'   # 세션 없음
NAG_MIN              = NAG_MDN[1:]          # db_seed/dev.sql 세션 MSISDN 등에 쓴다
NAG_MIN_NO_HFC       = NAG_MDN_NO_HFC[1:]
NAG_MOBILE_IP        = '2001:0d88:131f:0000::/64'   # NAG LTE 세션 IMSI 45005+1090020001


# PG.PCF
PCF_MDN              = NAG_MDN         


# PG.LRS
LRS_MDN              = CDS_MDN        
LRS_SERVER_HOST      = TOOL_HOST           # LRS -> tool PCF listener (dev: 192.168.15.142)
LRS_SERVER_PORT      = 8890                # LRS-PCF prerequisite for NAG; also used by LRS suite


# PG.BSUBS <-> UPM
UPM_MDN              = '01090050001'   # UPM FTP 업로드용 가입자 번호
UPM_MIN              = UPM_MDN[1:]     # db_seed/dev.sql 세션 MSISDN 등에 쓴다
UPM_BRANCH_NAME      = 'SS'
# UPM FTP/SFTP 계정 — PG(BSUBS)는 PG_V2.cfg 의 USER_ID_nn/PASSWORD_nn 을 **쓰지 않고** 소스
# (BSUBS.vGL/BsubsEnv.cpp)에 하드코딩된 계정으로 로그인한다. [COMMON] SYSTEM_TYPE 과 슬롯
# (SYSTEM_ID_01 만 *_01, 나머지 *_02)으로 고르며 dev(SYSTEM_TYPE=IN, UPM-R2=SYSTEM_ID_05)는
# IN_*_02 = upm. (2026-12-18 확인: PG 로그인 시도 user=upm)
# 그래서 계정은 cfg 에서 맞출 수 없고 여기서 준다. 비밀번호는 저장소에 두지 않는다 —
# 환경변수 PG_PWD_UPM_FTP 에 같은 하드코딩 값을 넣는다.
UPM_FTP_USER         = 'upm'
# 아래 PORT / REMOTE_PATH / USE_SFTP 는 Suite Setup 이 PG_V2.cfg [BSUBS] 의 SYSTEM_ID_nn=UPM_SYS_ID
# 항목으로 덮어쓴다(--no-upm-cfg 일 때만 이 값을 그대로 쓴다). UPM_SYS_ID 로 항목을 고른다.
UPM_FTP_PORT         = 2222
UPM_FTP_HOME_DIR     = '/PG/USER/kky/FTP'
#UPM_SYS_ID           = 'UPM-R1'    # FTP SYSID
#UPM_FTP_REMOTE_PATH  = '/UPM-R1'
#UPM_FTP_USE_SFTP     = False # or True
UPM_SYS_ID           = 'UPM-R2'    # SFTP SYSID
UPM_FTP_REMOTE_PATH  = '/UPM-R2'
UPM_FTP_USE_SFTP     = True   # or True


# PG.NWQOS <-> NWDAF
NWDAF_MDN            = '01090040001'          # NWDAF QoS 알림 (${NWDAF_TEST_MDN}) — NAG 세션 선등록과 같은 번호
NWDAF_MIN            = NWDAF_MDN[1:]
NWDAF_MDN_5G         = '01090040002'          # NWDAF 5G QoS 알림 (${NWDAF_TEST_MDN_5G}) — NAG 세션 선등록과 같은 번호
NWDAF_MIN_5G         = NWDAF_MDN_5G[1:]


# PG.CMS
# PG.CMS <-> CMSWEB (도구가 CMSWEB 서버) — tests/cms/SPEC.md
# 포트·세션키·타임아웃은 기동 시 PG_V2.cfg [CMS] 에서 읽는다(config/remote_settings.json).
# SFTP 계정은 PG.CMS 가 쓰는 CMSWEB 계정과 같아야 한다(dev: pg, 2026-11-24 사용자 확인).
# 비밀번호는 파일에 적지 않는다 — 다운로드(시뮬레이터 SFTP)용 PG_PWD_CMS_SFTP,
# SC 수신(업로드)용 PG_PWD_CMS_SFTP_UPLOAD, FIN 확인(도구 호스트 실제 sshd 의 pg)용 PG_PWD_CMS_FIN_SSH.
CMS_SFTP_USER      = 'pg'
# SC(NWDAF) 전달 수신 — PG 가 [CMS] SC_PATH 로 올리는 파일이 이 실제 디렉터리에 쌓인다(사용자 지정 2026-11-24).
# 비밀번호는 PG_PWD_CMS_SFTP_UPLOAD. 실제 sshd FIN 확인 비밀번호는 PG_PWD_CMS_FIN_SSH.
CMS_SC_SFTP_USER   = 'cmsweb'
# SC 업로드 판정 — 'file': SC 서버 SC_PATH 의 파일을 본다 / 'log': PG.CMS201 로그(CMS_LOG)의 Put 줄을 본다.
# stg SC 서버는 받은 파일을 바로 처리해 치우므로 'log'.
CMS_SC_VERIFY      = 'log'
#CMS_LOG            = '/LOG/RT/SESSION.CMS201.01.*'   # 기본값과 다르면 채운다
CMS_SC_UPLOAD_DIR  = '/PG/USER/kky/ROBOT/cmsweb/upload'
# PCF Noti 로그 판정(옛 TC-024, TC 삭제 2026-12-08 — 키워드는 남김) — PG.ZONE 로그(141 확인 2026-12-02). 골디락스 쪽 G_ZONE201 이 T_CMSWEB_ZONE 을 처리한다(A_ZONE201 로그엔 줄 없음).
# 날짜별 파일(SESSION.G_ZONE201.01.YYYYMMDD, FILE_LOG_KEEP_DAYS=5)이라 자정을 넘겨도 찾도록 글롭으로 둔다.
# [LOG] LOG_LEVEL=-3(DEBUG) 이라 송신 줄(## Z <DATE>)이 남는다.
CMS_ZONE_LOG       = '/LOG/RT/SESSION.G_ZONE201.01.*'


# PG.SRAS <-> SRAS/NMC (도구가 SRAS 클라이언트) — tests/sras/SPEC.md
# 포트·MODE·DNN·DB 선택은 기동 시 PG_V2.cfg [SRAS]/[COMMON] 에서 읽는다(config/remote_settings.json).
SRAS_PKG_ID          = '01'          # SRAS201 의 PKG_ID(141 확인 2026-12-02) — WORK_ID 의 T_GLOBAL_VAL PACKAGE_ID 01
SRAS_MDN_BASE        = '0109006'     # 시험 MDN 대역 0109006xxxx — 슈트가 이 대역의 세션·NOTI 행을 지운다


# PG.SAD (OAM pfmCMD 로 세션 Detach) — tests/sad/SPEC.md
# 1002 시험 MIN 대역 — 슈트가 이 대역 MDN(01090070000~01090070500)의 T_SESSION_INFO 행을 지운다
SAD_MIN_FIRST        = '1090070000'
SAD_MIN_LAST         = '1090070500'
# 1003 시험 MIN 대역 — 파일 목록 Detach. 슈트가 이 대역 MDN(01090071000~01090071999)의 T_SESSION_INFO 행을 지운다
SAD_1003_MIN_FIRST   = '1090071000'
SAD_1003_MIN_LAST    = '1090071999'
# 1004 시험 MIN 대역 — 파일 목록 Detach(비 ims). 슈트가 이 대역 MDN(01090072000~01090072999)의 T_SESSION_INFO 행을 지운다
SAD_1004_MIN_FIRST   = '1090072000'
SAD_1004_MIN_LAST    = '1090072999'
# 1005 시험 MIN 대역 — SMF 세션(5G) → T_PCF_SESSION_NOTI. 슈트가 MDN 01090073xxx 의 SMF 세션·노티 행을 지운다
SAD_1005_MIN_FIRST   = '1090073000'
SAD_1005_MIN_LAST    = '1090073999'
# 1006 시험 MIN 대역 — 목록 파일 → SMF 세션(5G) → T_PCF_SESSION_NOTI. 슈트가 MDN 01090074xxx 의 SMF 세션·노티 행을 지운다
SAD_1006_MIN_FIRST   = '1090074000'
SAD_1006_MIN_LAST    = '1090074999'
SAD_PKG_ID           = '01'          # SAD201 의 PKG_ID — WORK_ID 의 T_GLOBAL_VAL PACKAGE_ID 01


# PG.SUBS
# ── 가입자 데이터 (공용 축) ──────────────────────────────────────
# 위 노드별 번호의 기본값이 상속하는 값. 노드별로 갈리면 위 *_MDN 을 쓴다.
# ★ 필수 — variables.robot 에 기본값이 없다(환경값은 환경 파일에만 둔다).
SUBS_MDN_LTE         = '01020300553'   # NAG/PCF/LRS/NWDAF 기본
SUBS_MIN_LTE         = '1020300553'
SUBS_MDN_5G          = '01093742433'
SUBS_MIN_5G          = '1093742433'
# SUBS_MDN_NO_HFC      = '00000000000'   # HFC 미가입 → code 402
# SUBS_MDN_NO_SESSION  = '99999999999'   # 세션 없음 → code 403















