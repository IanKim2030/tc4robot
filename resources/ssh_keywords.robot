*** Settings ***
Documentation
...    PG 서버의 프로세스 `.RUN` 파일을 touch 해 기동을 보장하는 키워드.
...
...    [배경] 각 노드 콜플로우 문서의 "PG 프로세스 목록" 절 — 전문은 정상으로
...    오가는데 뒤쪽 프로세스가 죽어 있으면 응답은 SC 를 주고 PDB/알림 판정만
...    조용히 실패한다. Suite Setup 에서 슈트가 의존하는 프로세스를 미리
...    touch 해 두면 이 문제를 줄일 수 있다.
...
...    [계정 정보] 코드에 절대 비밀번호를 넣지 않는다 — 예전에 SSH 비밀번호가
...    평문으로 커밋됐다가 git 히스토리에 남은 사고 전례가 있다
...    (docs/ENVIRONMENTS.md "자격증명" 절). ${PG_SSH_USER} 만 변수로 두고,
...    비밀번호는 환경변수 PG_PWD_SSH 로만 받는다 — SshHelper.py 가
...    Python 안에서 직접 읽으므로 Robot 키워드 인자로도, log.html 에도
...    남지 않는다. 키 인증을 쓰려면 ${PG_SSH_KEY_FILE} 을 채운다(키 우선).
...
...    [건너뛰는 조건 — "안 쓰기로 한 것"] 아래 중 하나면 SSH 자체를 시도하지
...    않고 조용히 넘어간다(예외 없음).
...      · ${PG_SSH_ENSURE} = ${FALSE} (run_tests.sh --no-ssh-ensure)
...      · ${PG_SSH_USER} 가 비어 있음 (계정 정보 미설정)
...
...    [그 외는 전부 실패로 본다 — 2026-10-07] ${PG_SSH_USER} 를 채워 **쓰기로
...    한 뒤**에는 조용히 넘어가지 않는다. `ssh` 명령이 없거나, 접속·인증·명령
...    실행이 실패하면 `SshHelper.SshEnsureError` 가 올라온다. 이 키워드는 각
...    슈트의 **Suite Setup**에서 불리므로, 이 예외가 그대로 Setup 을 실패시켜
...    **그 슈트의 TC 가 한 건도 돌지 않는다** — CDS201 등이 실제로 안 떠 있는
...    채로 TC 가 돌아가 9999/Connection reset 같은 증상으로 헤매는 것을 막기
...    위함이다(조용히 넘어갈 문제가 아니라는 사용자 확인). `--no-ssh-ensure`
...    로 이 기능 자체를 끄는 것과는 다르다.
...
...    (SshHelper.py 는 파이썬 SSH 라이브러리가 아니라 시스템 `ssh` 를
...    subprocess 로 그대로 부른다 — OS 명령이라 pip 설치가 없다. 비밀번호
...    인증도 sshpass 없이 OpenSSH 의 SSH_ASKPASS 로 자동 주입한다 — 폐쇄망
...    에서 패키지 추가 설치가 어려워서다.)
Library    ${CURDIR}/../libraries/SshHelper.py    WITH NAME    Ssh
Library    ${CURDIR}/../libraries/RuntimeConfig.py    WITH NAME    Runtime


*** Keywords ***

Ensure PG Process Running
    [Documentation]
    ...    ${processes} 로 받은 프로세스 이름마다 ${PG_SSH_RUN_DIR}/<이름>.RUN 을
    ...    touch 한다(예: CDS201 → /PG/BIN/PDB_RUN/CDS201.RUN).
    ...
    ...    각 노드 콜플로우 문서의 "PG 프로세스 목록" 표에 있는 이름을 그대로 쓴다
    ...    (예: docs/callflow/nag_callflow.md, docs/callflow/cds_callflow.md,
    ...    docs/callflow/pcf_callflow.md). 표에 `.RUN` 경로가 없는 노드(UPM/NWDAF)는
    ...    아직 확인되지 않았으므로 이 키워드를 부르지 않는다 — 지어내지 않는다.
    ...
    ...    순서: ${PG_PROC_RESTART}(기본 ${TRUE})면 먼저 같은 프로세스를 하나씩 재기동하고
    ...    (Restart PG Processes — 슈트마다 DB 연결을 새로 맺게), **그 다음에** touch 한다.
    ...    ★ 순서가 중요하다(2026-12-18): CDS201 은 기동 초기화 끝에 자기 .RUN 을 지운다
    ...      (CDS.vGL/CCdsMain.cpp RunFile::Remove — CDS 주문 채널이 붙어야 다시 만든다).
    ...      G_BNOTI201 은 CDS201.RUN 이 없으면 Inactive 라 NAG/PCF Hello 에 9999 를 준다.
    ...      touch 뒤에 재기동하면 파일이 사라져 NAG 슈트가 전부 9999 로 실패했다.
    ...    재기동했으면 touch 뒤 ${PG_PROC_RESTART_SETTLE} 만큼 더 쉰다 — G_BNOTI201 이 .RUN 을
    ...    다시 보는 주기(약 5초)를 기다린다.
    ...    끝으로 상태 표(STATUS/PID/RE-CNT/기동 시각)를 남기고 모두 Active 인지 확인한다
    ...    (Wait PG Processes Active) — 하나라도 아니면 Suite Setup 이 실패해 TC 가 돌지 않는다.
    [Arguments]    @{processes}
    IF    not ${PG_SSH_ENSURE}
        RETURN
    END
    ${restarted}=    Restart PG Processes    @{processes}
    Ssh.Ensure Pg Process Running    ${PG_HOST}    ${PG_SSH_USER}    ${PG_SSH_RUN_DIR}
    ...    ${processes}    key_file=${PG_SSH_KEY_FILE}
    IF    $restarted
        Sleep    ${PG_PROC_RESTART_SETTLE}
    END
    Wait PG Processes Active    @{processes}

Restart PG Processes
    [Documentation]
    ...    ${processes} 를 하나씩 stopMP → Exit 확인 → startMP → 새 PID 로 Active 확인 으로 재기동한다.
    ...    오래 떠 있던 프로세스가 PDB 링크 단절 뒤 회복하지 못한 채 Active 로 남는 일이 있어서다
    ...    (2026-12-17 R_SDM601·G_ZONE201 — docs/shared/PG_INCIDENTS.md). 실패하면 Suite Setup 이
    ...    실패해 TC 가 돌지 않는다. 한 Suite 안에서 이미 재기동한 이름은 다시 내리지 않는다.
    ...    하나라도 재기동했으면 ${PG_PROC_RESTART_SETTLE} 만큼 쉰다(리스너·DB 접속 여유).
    ...    건너뛰는 조건: ${PG_SSH_ENSURE}=${FALSE}, ${PG_PROC_RESTART}=${FALSE}(--no-proc-restart),
    ...    ${PG_SSH_USER} 비어 있음(prd 환경 파일에는 없다).
    ...    → 재기동한 이름 목록(없으면 빈 목록).
    [Arguments]    @{processes}
    IF    not ${PG_SSH_ENSURE} or not ${PG_PROC_RESTART}
        RETURN    ${{[]}}
    END
    ${done}=    Ssh.Restart Pg Processes    ${PG_HOST}    ${PG_SSH_USER}    ${processes}
    ...    key_file=${PG_SSH_KEY_FILE}    timeout=${PG_PROC_RESTART_WAIT}    interval=${PG_PROC_RESTART_INTERVAL}
    ...    status_cmd=${PG_PFM_STATUS_CMD}    suite=${SUITE NAME}
    IF    $done
        Sleep    ${PG_PROC_RESTART_SETTLE}
    END
    RETURN    ${done}

Wait PG Processes Active
    [Documentation]
    ...    ${processes} 가 모두 pfmCLI STATUS=Active 인지 확인한다. 아니면 ${PG_PROC_INTERVAL}
    ...    간격으로 ${PG_PROC_WAIT} 까지 다시 본다. 끝내 Active 가 아니면 이름과 상태
    ...    (예: BSUBS201=Exit)를 담아 실패한다 — Suite Setup 에서 부르므로 TC 가 돌지 않는다.
    ...
    ...    `.RUN` touch(Ensure PG Process Running)는 신호일 뿐이라, 기동하다 곧바로 죽는
    ...    프로세스는 그것만으로 알 수 없다(2026-12-17 BSUBS201 → UPM 10506 refused).
    ...    건너뛰는 조건: ${PG_SSH_ENSURE}=${FALSE}, ${PG_PROC_CHECK}=${FALSE}
    ...    (--no-proc-check), ${PG_SSH_USER} 비어 있음.
    ...    ${timeout} 으로 대기 시간을 바꾼다.
    [Arguments]    @{processes}    ${timeout}=${PG_PROC_WAIT}
    IF    not ${PG_SSH_ENSURE} or not ${PG_PROC_CHECK}
        RETURN
    END
    Ssh.Wait Pg Processes Active    ${PG_HOST}    ${PG_SSH_USER}    ${processes}
    ...    key_file=${PG_SSH_KEY_FILE}    timeout=${timeout}    interval=${PG_PROC_INTERVAL}
    ...    status_cmd=${PG_PFM_STATUS_CMD}

Load NAG Ports From BNOTI Cfg
    [Documentation]    CLI > 환경 파일 > PG cfg > 노드 기본값 순으로 확정한 포트를 적용한다.
    ${ports}=    Runtime.Resolve Nag Ports
    Set Suite Variable    ${NAG_PG_PORT}    ${ports}[NAG_PG_PORT]
    Set Suite Variable    ${PCF_PG_PORT}    ${ports}[PCF_PG_PORT]
