"""
SshHelper.py — PG 프로세스 .RUN 파일 touch 헬퍼 (SSH)
=====================================================

Suite Setup 이 슈트가 의존하는 PG 프로세스가 죽어 있으면 .RUN 파일을
touch 해 깨운다. 대상 프로세스 이름은 각 노드 콜플로우 문서의
"PG 프로세스 목록" 표를 따른다(예: docs/callflow/cds_callflow.md).

임의 명령 한 줄도 실행한다(`run_remote_command`) — DB 시드가 INSERT 를 한 건이라도
했을 때 setup/db_seed.robot 이 ${DB_SEED_SSH_CMDS}(dev: stopMP app → startMP app)를
차례로 보낸다(PG 가 설정을 다시 읽게 하는 용도).

PG 설정 파일을 읽어 오기도 한다(`read_remote_cfg`) — NAG 슈트가 BarodNoti.cfg
[Barod.IF] 에서 NAG/PCF 포트를 읽는다(2026-11-20).

[접속 방식이 둘이다 — 2026-11-04]
  · .RUN touch(`ensure_pg_process_running`)·cfg 읽기(`read_remote_cfg`) — 시스템 `ssh`
    를 subprocess 로 부른다. 추가 pip 설치가 없다(아래 askpass 절).
  · 원격 명령(`run_remote_command`, stopMP/startMP, `restart_pg_processes`) — **paramiko** 로
    붙는다(사용자 지정).
    종료코드·stdout·stderr 를 채널에서 직접 받는다. paramiko 는 **지연 임포트**한다 —
    시드 후속 명령을 안 쓰면(INSERT 0건 / 명령 비어 있음 / --no-db-seed-ssh) 없어도 된다.
    인증·호스트 키 정책은 시스템 ssh 경로와 맞췄다(키 우선, 없으면 PG_PWD_SSH,
    호스트 키는 묻지 않고 받음).

[비밀번호 인증 — sshpass 없이 SSH_ASKPASS 로 자동 주입한다, 2026-10-07]
  실행 환경이 **폐쇄망이라 sshpass 같은 패키지를 새로 설치하기 까다롭다**
  (사용자 확인). 그런데 `ssh` 는 비밀번호를 stdin 이 아니라 `/dev/tty` 에서
  직접 읽는다(보안 설계) — 그래서 `echo password | ssh ...` 식 파이핑은
  안 먹힌다. `sshpass` 는 가짜 pty 로 그 지점을 가로채는 전용 도구인데,
  **같은 효과를 패키지 설치 없이** 내는 방법이 OpenSSH 자체에 내장돼 있다 —
  `SSH_ASKPASS` 환경변수다. ssh 가 비밀번호가 필요할 때 그 경로의 실행파일을
  불러 결과(stdout)를 비밀번호로 쓴다. 여기서는 그 "실행파일"을 짧은 셸
  스크립트로 즉석에서 만든다(설치가 아니라 파일 하나 생성).
    1) 임시 스크립트(`echo "$PG_SSH_ASKPASS_SECRET"`)를 만들어 실행권한을 준다
    2) `SSH_ASKPASS=<그 스크립트>`, `SSH_ASKPASS_REQUIRE=force`(OpenSSH 8.4+,
       2020년 릴리스라 어지간한 배포판엔 있다) 를 환경변수로 준다
    3) `stdin=DEVNULL` + `start_new_session=True`(setsid) 로 자식을 제어
       터미널에서 떼어 `/dev/tty` 를 못 열게 만든다 — 8.4 미만 구버전도
       (DISPLAY 가 있고 tty 가 없으면 askpass로 간다는 옛 규칙까지) 같이
       만족시키는 안전망이다. `DISPLAY` 가 없으면 더미값을 채운다(실제 X
       서버는 필요 없다, 체크만 통과시키는 값).
  사용이 끝나면 스크립트 파일은 바로 지운다.
  키 인증(key_file)에는 이 과정이 전혀 없다 — 원래도 sshpass 가 필요 없었다.

[비밀번호 — Robot 키워드 인자로 받지 않는다]
  인자로 넘기면 log.html 의 Arguments 에 평문으로 남는다(PdbHelper.py
  가 접속 문자열을 인자로 안 받는 것과 같은 이유). 그래서 비밀번호는
  Python 이 환경변수 PG_PWD_SSH(구 이름 PG_SSH_PASSWORD 폴백)에서 직접 읽는다 — Robot 쪽에는
  절대 넘어오지 않는다. 그 값은 askpass 스크립트에도 **리터럴로 박지
  않고** 별도 환경변수(PG_SSH_ASKPASS_SECRET) 참조로만 넘긴다 — 스크립트
  파일 내용 자체는 비밀이 아니다. 키 인증(key_file)이 있으면 키를 우선한다.

[호스트 키 확인은 생략한다]
  `-o StrictHostKeyChecking=no`로 새 호스트 키를 묻지 않고 그냥 받는다 —
  테스트 도구용 일회성 접속이라 대화형 프롬프트가 뜨면 그대로 멈춘다.
  키 인증 경로는 추가로 `-o BatchMode=yes`도 줘서, 키가 안 맞아도
  비밀번호 프롬프트로 빠지지 않고 즉시 실패하게 한다.

[설정 안 함과 실패를 구분한다 — 2026-10-07]
  ★ 예전에는 어떤 이유든 실패하면 전부 삼키고 조용히 넘어갔다("기동 보장은
    편의 기능이지 전제조건이 아니다"). 그런데 그러면 CDS201 등이 실제로
    안 떠 있는 채로 TC 가 돌아가 9999/Connection reset 같은 증상으로
    엉뚱하게 헤매게 된다("조용히 넘어갈 문제가 아니다" — 사용자 확인).
    그래서 지금은 **둘을 구분**한다:
      · ${PG_SSH_USER} 가 비어 있음 / ${PG_SSH_ENSURE}=${FALSE}
        → 이 기능을 **쓰지 않기로 한 선택**이다. 조용히 건너뛴다(예외 없음).
      · 쓰기로 했는데(계정 있음) ssh 가 없거나, 접속·명령이 실패함
        → **PdbError 류와 같은 성격의 실패**다. `SshEnsureError`
        를 올린다. 이 함수를 부르는 `Ensure PG Process Running` 이
        Suite Setup 안에서 호출되므로, 예외가 그대로 Setup 을 실패시켜
        **그 슈트의 TC 가 한 건도 돌지 않는다**(Robot 의 기본 동작 — 따로
        Fatal Error 를 쓸 필요가 없다).
"""
import os
import re
import shlex
import shutil
import socket
import stat
import subprocess
import tempfile
import time

_SSH_TIMEOUT = 15          # subprocess 전체 타임아웃(초) — 접속 타임아웃보다 여유를 둔다
_SSH_CONNECT_TIMEOUT = 10  # ssh -o ConnectTimeout
_ASKPASS_ENV = 'PG_SSH_ASKPASS_SECRET'  # 비밀번호를 담는 환경변수 — askpass 스크립트가 참조
_SSH_PORT = 22
_PWD_ENV = 'PG_PWD_SSH'             # 비밀번호 환경변수 (2026-11-04 이름 변경)
_PWD_ENV_LEGACY = 'PG_SSH_PASSWORD' # 구 이름 — 기존 셸 설정을 깨지 않기 위한 폴백

_paramiko = None


def _ssh_password():
    """SSH 비밀번호 — PG_PWD_SSH, 없으면 구 이름 PG_SSH_PASSWORD. 둘 다 없으면 ''."""
    return os.environ.get(_PWD_ENV) or os.environ.get(_PWD_ENV_LEGACY, '')


class SshEnsureError(Exception):
    """PG 프로세스 기동 보장 실패 — ${PG_SSH_USER} 를 설정해 **쓰기로 한 뒤**의 실패만

    해당한다(설정을 안 한 경우는 예외가 아니라 조용한 skip 이다). Suite Setup
    에서 이 예외가 올라가면 그 슈트의 TC 는 한 건도 돌지 않는다 — 의도된 동작이다.
    """


def _build_ssh_command(key_file):
    """ssh argv 를 만든다. 키 인증이면 `-i`/`BatchMode=yes` 를 더한다."""
    ssh_cmd = [
        'ssh',
        '-o', 'StrictHostKeyChecking=no',
        '-o', 'ConnectTimeout=%d' % _SSH_CONNECT_TIMEOUT,
    ]
    if key_file:
        return ssh_cmd + ['-i', key_file, '-o', 'BatchMode=yes']
    return ssh_cmd + ['-o', 'PubkeyAuthentication=no']


def _write_askpass_script():
    """비밀번호를 ${PG_SSH_ASKPASS_SECRET} 에서 읽어 echo 하는 스크립트를 만든다.

    비밀번호 리터럴은 파일에 안 남는다 — 환경변수 참조만 담는다. 호출부가
    실행 뒤 반드시 지워야 한다(일회성 파일).
    """
    fd, path = tempfile.mkstemp(prefix='pg_ssh_askpass_', suffix='.sh')
    with os.fdopen(fd, 'w') as f:
        f.write('#!/bin/sh\necho "$%s"\n' % _ASKPASS_ENV)
    os.chmod(path, stat.S_IRWXU)  # 0700 — 본인만 읽기/쓰기/실행
    return path


def _run_ssh(host, user, remote_cmd, key_file, timeout, what):
    """remote_cmd 를 ssh 한 세션으로 실행하고 CompletedProcess 를 돌려준다.

    ssh 가 없거나, 실행 자체가 실패하거나, 종료코드가 0 이 아니면 `SshEnsureError`.
    what 은 실패 메시지 머리말이다(예: 'PG 프로세스 기동 보장').
    """
    if not shutil.which('ssh'):
        raise SshEnsureError('ssh 명령을 찾을 수 없습니다 — %s 을(를) 할 수 없습니다.' % what)

    argv = _build_ssh_command(key_file) + ['%s@%s' % (user, host), remote_cmd]

    env = dict(os.environ)
    askpass_path = None
    if not key_file:
        # 비밀번호 인증 — sshpass 없이 SSH_ASKPASS 로 자동 주입한다(모듈 docstring 참조).
        askpass_path = _write_askpass_script()
        env[_ASKPASS_ENV] = _ssh_password()
        env['SSH_ASKPASS'] = askpass_path
        env['SSH_ASKPASS_REQUIRE'] = 'force'
        env.setdefault('DISPLAY', ':0')  # 구버전 OpenSSH 호환용 더미값, 실제 X 서버 불필요

    try:
        try:
            result = subprocess.run(
                argv, env=env, timeout=timeout,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                stdin=subprocess.DEVNULL, start_new_session=True,
            )
        except Exception as e:
            raise SshEnsureError('%s 실패 — %s' % (what, e))
    finally:
        if askpass_path:
            try:
                os.remove(askpass_path)
            except OSError:
                pass

    if result.returncode != 0:
        raise SshEnsureError(
            '%s 실패(종료코드 %d) — %s'
            % (what, result.returncode, result.stderr.decode(errors='replace').strip())
        )
    return result


def ensure_pg_process_running(host, user, run_dir, processes, key_file=''):
    """user 가 비어 있으면(=이 기능을 안 쓰기로 한 것) 아무 것도 안 하고 돌아온다.

    user 가 있는데(=쓰기로 한 것) 실패하면 `SshEnsureError` 를 올린다 — 호출부
    (Suite Setup)를 그대로 실패시켜 TC 가 돌지 않게 하려는 의도다.
    """
    if not user:
        print('[SSH] PG_SSH_USER 미설정 — PG 프로세스 기동 보장을 건너뜁니다')
        return

    # 파일마다 개별 접속하지 않고 한 세션에서 전부 touch 한다. `;` 로 이어서
    # 하나가 실패해도(권한 등) 나머지는 계속 시도한다 — 단, 전체 결과가 하나라도
    # 실패했는지는 ssh 세션 exit code 로 가늠한다(완벽하진 않지만
    # 실패를 숨기지 않는 쪽을 택했다).
    remote_cmd = '; '.join(
        'touch %s/%s.RUN' % (run_dir, name) for name in processes
    )
    _run_ssh(host, user, remote_cmd, key_file, _SSH_TIMEOUT, 'PG 프로세스 기동 보장')
    for name in processes:
        print('[SSH] touch %s/%s.RUN' % (run_dir, name))


# pfmCLI 상태 조회 — 비대화형 exec 는 .profile 을 읽지 않으므로 먼저 source 한다
# (`vp` 는 대화형 alias `date;pfmCLI -i 01 -p` 라 그대로는 못 쓴다).
_PFM_STATUS_CMD = '. $HOME/.profile >/dev/null 2>&1; pfmCLI -i 01 -p'
_PFM_ACTIVE = 'Active'


def parse_pfm_rows(text):
    """`pfmCLI -p` 출력에서 {프로세스 이름: {status, recnt, pid}} 를 만든다.

    행 모양(EXIT 칸은 Active 면 비어 있다):
      `SESSION  R_SDM601  000002  SD 021113  1  Active        Y  0  777660`
      `SESSION  BSUBS201  000002  BD 024001  1  Exit    N     Y  0       0`
    → 두 번째 칸이 이름, 일곱 번째 칸이 STATUS, 끝에서 두 번째가 RE-CNT, 마지막이 PID.
    머리글·로그인 안내처럼 이 모양이 아닌 줄은 건너뛴다.
    """
    rows = {}
    for line in (text or '').splitlines():
        cols = line.split()
        if len(cols) < 7 or not cols[5].isdigit() or not cols[2].isdigit():
            continue
        tail = cols[7:]
        rows[cols[1]] = {
            'status': cols[6],
            'recnt': tail[-2] if len(tail) >= 2 and tail[-2].isdigit() else '-',
            'pid': tail[-1] if tail and tail[-1].isdigit() and tail[-1] != '0' else '-',
        }
    return rows


def parse_pfm_status(text):
    """`pfmCLI -p` 출력에서 {프로세스 이름: STATUS} 만 뽑는다(parse_pfm_rows 참조)."""
    return {n: r['status'] for n, r in parse_pfm_rows(text).items()}


_PS_MARK = '__TC4ROBOT_PS__'
_MONTHS = {m: '%02d' % i for i, m in enumerate(
    'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(), 1)}


def parse_ps_lstart(text):
    """`ps -eo pid=,lstart=` 출력 → {pid: 'MM-DD HH:MM:SS'} (기동 시각)."""
    started = {}
    for line in (text or '').splitlines():
        cols = line.split()   # 777443 Thu Dec 17 19:40:43 2026
        if len(cols) >= 5 and cols[0].isdigit() and cols[2] in _MONTHS:
            started[cols[0]] = '%s-%02d %s' % (_MONTHS[cols[2]], int(cols[3]), cols[4])
    return started


def format_pfm_table(names, rows, started, title):
    """대상 프로세스의 STATUS/PID/RE-CNT/기동 시각 표. 없는 이름은 NOT FOUND."""
    lines = [title, '  %-12s %-9s %-9s %-6s %s' % ('PROCESS', 'STATUS', 'PID', 'RE-CNT', 'STARTED')]
    for n in names:
        r = rows.get(n, {'status': 'NOT FOUND', 'pid': '-', 'recnt': '-'})
        mark = '' if r['status'] == _PFM_ACTIVE else '   <-- Active 아님'
        lines.append('  %-12s %-9s %-9s %-6s %s%s' % (
            n, r['status'], r['pid'], r['recnt'], started.get(r['pid'], '-'), mark))
    return '\n'.join(lines)


def _console(msg):
    """콘솔과 log.html 에 함께 남긴다. Robot 밖(단위 테스트)에서는 print."""
    try:
        from robot.api import logger
        logger.info(msg, also_console=True)
    except ImportError:
        print(msg)


def _to_secs(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        from robot.utils import timestr_to_secs   # '30s', '1 min' 같은 Robot 시간 문자열
        return float(timestr_to_secs(value))


def wait_pg_processes_active(host, user, processes, key_file='', timeout=30, interval=3,
                             status_cmd=_PFM_STATUS_CMD):
    """processes 가 모두 pfmCLI STATUS=Active 가 될 때까지 기다린다.

    `.RUN` touch 는 기동 신호일 뿐이라 프로세스가 기동하다 곧바로 죽어도 알 수 없다
    (2026-12-17 BSUBS201 Exit → CDS Suite Setup 이 UPM 10506 Connection refused).
    그래서 소켓을 열기 전에 실제 상태를 본다. timeout 안에 모두 Active 가 아니면
    Active 가 아닌 이름과 상태를 담아 `SshEnsureError` 를 올린다 — Suite Setup 이
    실패해 TC 가 돌지 않는다. user 가 비어 있으면 건너뛴다(ensure 와 같은 규칙).

    대상 프로세스마다 STATUS/PID/RE-CNT/기동 시각(ps lstart) 표를 콘솔·log.html 에
    남긴다 — 첫 확인과 마지막(성공·실패) 확인에서. 그 사이 재확인은 한 줄만 남긴다.
    """
    if not user:
        print('[SSH] PG_SSH_USER 미설정 — PG 프로세스 상태 확인을 건너뜁니다')
        return {}
    names = [str(n) for n in processes]
    waited = _to_secs(timeout)
    deadline = time.time() + waited
    step = max(_to_secs(interval), 0.1)
    cmd = '%s; echo %s; ps -eo pid=,lstart= 2>/dev/null' % (status_cmd, _PS_MARK)
    start = time.time()
    tries = 0
    while True:
        tries += 1
        out = run_remote_command(host, user, cmd, key_file=key_file, timeout=30)
        pfm, _, ps = out.partition(_PS_MARK)
        rows = parse_pfm_rows(pfm)
        bad = {n: rows.get(n, {}).get('status', 'NOT FOUND') for n in names
               if rows.get(n, {}).get('status') != _PFM_ACTIVE}
        last = not bad or time.time() >= deadline
        if tries == 1 or last:
            title = '[PG] 프로세스 상태 — %s@%s %s (확인 %d회, %.0f초 경과)' % (
                user, host, time.strftime('%H:%M:%S'), tries, time.time() - start)
            _console(format_pfm_table(names, rows, parse_ps_lstart(ps), title))
        else:
            _console('[PG] 대기 중(+%.0f초) — %s' % (
                time.time() - start, ', '.join('%s=%s' % kv for kv in sorted(bad.items()))))
        if not bad:
            _console('[PG] 프로세스 Active 확인 — %s' % ', '.join(names))
            return {n: rows[n]['status'] for n in names}
        if last:
            detail = ', '.join('%s=%s' % kv for kv in sorted(bad.items()))
            raise SshEnsureError(
                'PG 프로세스가 Active 가 아닙니다(%s@%s, %s초 대기): %s — '
                'PG 호스트에서 기동 실패 원인을 확인하십시오(docs/shared/PG_INCIDENTS.md). '
                '확인을 끄려면 --no-proc-check'
                % (user, host, waited, detail))
        time.sleep(step)


# stopMP/startMP — 비대화형 exec 라 .profile 을 먼저 읽는다. 둘 다 잘못된 이름에도 종료코드 0 을
# 돌려주므로(141 확인: "Invalid Process ID -> X", rc=0) 성공 여부는 pfmCLI 상태로만 판정한다.
_PFM_STOP_CMD = '. $HOME/.profile >/dev/null 2>&1; stopMP -p'
_PFM_START_CMD = '. $HOME/.profile >/dev/null 2>&1; startMP -p'

# Suite 마다 한 번만 재기동한다 — NAG 통합 슈트처럼 한 Suite 안에서 Ensure 를 두 번 부르는 경우
# (NAG 경로 → PCF 경로)에 같은 프로세스를 다시 내리지 않는다. 키는 호출부가 주는 Suite 이름.
_restarted_by_suite = {}


def _pfm_row(host, user, name, key_file, status_cmd):
    rows = parse_pfm_rows(run_remote_command(host, user, status_cmd, key_file=key_file, timeout=30))
    return rows.get(name)


def _poll_pfm(host, user, name, key_file, status_cmd, done, timeout, interval):
    """done(row) 이 참이 될 때까지 pfmCLI 를 다시 본다 → (성공 여부, 마지막 행)."""
    deadline = time.time() + timeout
    while True:
        row = _pfm_row(host, user, name, key_file, status_cmd)
        if row is not None and done(row):
            return True, row
        if time.time() >= deadline:
            return False, row
        time.sleep(interval)


def restart_pg_processes(host, user, processes, key_file='', timeout=10, interval=1,
                         status_cmd=_PFM_STATUS_CMD, stop_cmd=_PFM_STOP_CMD,
                         start_cmd=_PFM_START_CMD, suite=''):
    """processes 를 하나씩 stopMP → Exit 확인 → startMP → Active·새 PID 확인 으로 재기동한다.

    오래 떠 있던 프로세스가 PDB 링크 단절 뒤 제대로 회복하지 못한 채 Active 로 남는 일이
    있어(2026-12-17: R_SDM601 autocommit off, G_ZONE201 ReconnectPdb 실패 — PG_INCIDENTS.md)
    슈트 시작 때 새로 띄워 DB 연결을 새로 맺게 한다.

    Exit 를 기다리지 않고 startMP 를 보내면 재기동이 먹지 않을 수 있다(PID 그대로, 12-17 확인).
    프로세스마다 stop+start 를 합쳐 timeout 초만 확인한다(기본 10초). 그 안에 새 PID 로 Active 가
    안 되면 경고만 남기고 다음 프로세스로 넘어간다 — 실패 판정은 뒤이은 최종 Active 확인
    (Wait PG Processes Active)이 한다. 처음부터 Active 가 아니면 stop 없이 start 만 한다.
    pfmCLI 목록에 없는 이름도 실패다. user 가 비어 있으면 건너뛴다(ensure 와 같은 규칙).
    suite 가 주어지면 그 Suite 에서 이미 재기동한 이름은 건너뛴다.
    → 실제로 재기동한 이름 목록.
    """
    if not user:
        print('[SSH] PG_SSH_USER 미설정 — PG 프로세스 재기동을 건너뜁니다')
        return []
    wait = _to_secs(timeout)
    step = max(_to_secs(interval), 0.1)
    done_here = _restarted_by_suite.setdefault(suite, set()) if suite else set()
    names = [str(n) for n in processes]
    todo = [n for n in names if n not in done_here]
    if not todo:
        return []
    restarted = []
    for name in todo:
        t0 = time.time()
        row = _pfm_row(host, user, name, key_file, status_cmd)
        if row is None:
            raise SshEnsureError('PG 프로세스 %s 가 pfmCLI 목록에 없습니다(%s@%s) — 이름을 확인하십시오'
                                 % (name, user, host))
        old_pid = row['pid']
        deadline = t0 + wait   # 프로세스마다 stop+start 를 합쳐 wait 초만 확인한다
        if row['status'] == _PFM_ACTIVE:
            run_remote_command(host, user, '%s %s 2>&1; true' % (stop_cmd, name),
                               key_file=key_file, timeout=30)
            ok, row = _poll_pfm(host, user, name, key_file, status_cmd,
                                lambda r: r['status'] != _PFM_ACTIVE,
                                max(deadline - time.time(), 0), step)
            if not ok:
                _console('[PG] ⚠ 재기동 %s — stopMP 뒤 %s초 안에 내려가지 않음(STATUS=%s PID=%s). '
                         'startMP 는 보낸다 — 최종 Active 확인에서 다시 본다'
                         % (name, wait, row and row['status'], row and row['pid']))
        run_remote_command(host, user, '%s %s 2>&1; true' % (start_cmd, name),
                           key_file=key_file, timeout=30)
        ok, row = _poll_pfm(host, user, name, key_file, status_cmd,
                            lambda r: r['status'] == _PFM_ACTIVE and r['pid'] not in ('-', old_pid),
                            max(deadline - time.time(), 0), step)
        if not ok:
            # 여기서 Suite 를 멈추지 않는다 — 뒤이은 Wait PG Processes Active(${PG_PROC_WAIT})가
            # 끝내 Active 가 아닌 프로세스를 잡아 실패시킨다(2026-12-18, 재기동 확인 10초로 단축).
            _console('[PG] ⚠ 재기동 %s — %s초 안에 새 PID 로 Active 확인 못 함(STATUS=%s PID=%s, 이전 PID=%s) '
                     '— 최종 Active 확인으로 넘김'
                     % (name, wait, row and row['status'], row and row['pid'], old_pid))
            done_here.add(name)
            continue
        _console('[PG] 재기동 %s — PID %s → %s (%.0f초)' % (name, old_pid, row['pid'], time.time() - t0))
        done_here.add(name)
        restarted.append(name)
    return restarted


def parse_cfg_section(text, section, duplicates=None):
    """INI 비슷한 PG cfg 텍스트에서 [section] 의 key=value 를 dict 로 돌려준다.

    `#` 뒤는 주석으로 버린다(값 뒤 인라인 주석 포함 — `Port.NAG=8012 # ...`).
    키·값 양끝 공백은 지운다. 섹션 이름은 정확히 일치해야 한다(대소문자 구분).
    같은 키가 여러 번 나오면 마지막 값이 남는다. duplicates(dict)를 주면 키마다
    나온 값을 순서대로 모아 준다 — 호출부가 값이 엇갈리는지 판단한다.
    """
    out, cur = {}, None
    for raw in text.splitlines():
        line = raw.split('#', 1)[0].strip()
        if not line:
            continue
        if line.startswith('[') and line.endswith(']'):
            cur = line[1:-1].strip()
            continue
        if cur == section and '=' in line:
            k, v = line.split('=', 1)
            out[k.strip()] = v.strip()
            if duplicates is not None:
                duplicates.setdefault(k.strip(), []).append(v.strip())
    return out


def read_remote_cfg(host, user, path, section, keys, key_file='', optional=()):
    """PG 서버의 cfg 파일(path)을 ssh 로 `cat` 해 [section] 의 keys 값을 dict 로 돌려준다.

    접속은 `.RUN` touch 와 같은 시스템 ssh 경로다(paramiko 불필요, 비밀번호는 PG_PWD_SSH).
    user 가 비어 있으면 호출부가 미리 건너뛰어야 한다 — 여기까지 오면 설정 누락이라 실패다.
    파일을 못 읽거나, 섹션·키가 없거나, 값이 비어 있으면 `SshEnsureError`.
    ★ 키가 없을 때 기본값으로 조용히 넘어가지 않는다 — 예전 DynamicVars 가 틀린 키를 찾다
      폴백만 타고 있었는데 값이 같아서 아무도 몰랐던 전례가 있다(docs/ENVIRONMENTS.md).
      예외: optional 에 든 키는 없거나 비어도 실패하지 않고 결과에서 빠진다 — PG 자신이
      기본값을 쓰는 키(예: [CMS] CMS_SFTP_PORT 없으면 22)만 카탈로그가 이렇게 표시한다.
    """
    what = 'cfg 읽기(%s@%s:%s)' % (user, host, path)
    if not user:
        raise SshEnsureError('PG_SSH_USER 가 비어 있어 %s 을(를) 할 수 없습니다.' % what)
    result = _run_ssh(host, user, 'cat %s' % shlex.quote(path), key_file, _SSH_TIMEOUT, what)
    seen = {}
    values = parse_cfg_section(result.stdout.decode(errors='replace'), section, seen)
    # 같은 키가 다른 값으로 여러 번 있으면 **마지막 값**을 쓴다 — PG(NLCConfig)와 같다.
    # 근거: 2026-11-24 [CMS] 에 CMSWEB_ADDR/CMS_SFTP_PORT 가 옛 값 아래 새 값으로 덧붙여진
    # 상태에서 CmsMain 기동 로그가 새(마지막) 값을 찍었다. 헷갈리지 않게 경고만 남긴다.
    for k in keys:
        if len(set(seen.get(k, []))) > 1:
            print('[SSH] ⚠ %s [%s] %s 가 여러 번 있습니다 (%s) — PG 와 같이 마지막 값 %s 를 씁니다'
                  % (path, section, k, ' / '.join(seen[k]), seen[k][-1]))
    optional = set(optional or ())
    missing = [k for k in keys if not values.get(k) and k not in optional]
    if missing:
        raise SshEnsureError('%s — [%s] 에 키가 없거나 값이 비어 있습니다: %s'
                             % (what, section, ', '.join(missing)))
    picked = {k: values[k] for k in keys if values.get(k)}
    for k, v in picked.items():
        print('[SSH] %s [%s] %s=%s' % (path, section, k, v))
    for k in keys:
        if k not in picked:
            print('[SSH] %s [%s] %s 없음 — PG 기본값을 쓴다' % (path, section, k))
    return picked


_UPM_ID_RE = re.compile(r'^SYSTEM_ID_(\d+)$')


def find_upm_ftp_target(text, sys_id, section='BSUBS', common_section='COMMON'):
    """PG_V2.cfg 텍스트에서 BSUBS 의 UPM FTP 타겟 목록과 sys_id 에 해당하는 항목을 고른다.

    BSUBS(`BSUBS.vGL/BsubsEnv.cpp`)가 읽는 방식 그대로다:
      · [BSUBS] PEER_CNT 개만 읽는다 — SYSTEM_ID_01 .. SYSTEM_ID_<PEER_CNT>.
      · 항목마다 SYSTEM_ID/IP/PORT/REMOTE_PATH/LOCAL_PATH_nn 을 cfg 에서 읽는다.
      · USER_ID_nn / PASSWORD_nn 은 **읽지 않는다** — 계정은 소스 하드코딩이고,
        [COMMON] SYSTEM_TYPE(SS/DS/TB/그 외)과 슬롯으로 고른다: 첫 항목(SYSTEM_ID_01)은
        *_01 계정, 나머지는 *_02 계정.
      · USE_SFTP_nn = Y 면 SFTP, N 이면 FTP.
    비밀번호 값은 돌려주지 않는다(cfg 에 있어도 BSUBS 가 안 쓰고, 화면에 남기지 않는다).
    """
    sec = parse_cfg_section(text, section)
    common = parse_cfg_section(text, common_section)
    peer_cnt = int(sec.get('PEER_CNT') or 0)
    entries = []
    for key in sec:
        m = _UPM_ID_RE.match(key)
        if not m:
            continue
        n = m.group(1)
        idx = int(n)
        entries.append({
            'index': idx, 'tag': n, 'system_id': sec[key],
            'ip': sec.get('IP_' + n, ''), 'port': sec.get('PORT_' + n, ''),
            'remote_path': sec.get('REMOTE_PATH_' + n, ''),
            'local_path': sec.get('LOCAL_PATH_' + n, ''),
            'use_sftp': sec.get('USE_SFTP_' + n, '').upper() == 'Y',
            'use_sftp_raw': sec.get('USE_SFTP_' + n, ''),
            'cfg_user': sec.get('USER_ID_' + n, ''),
            'slot': '01' if idx == 1 else '02',
            'active': 1 <= idx <= peer_cnt,
        })
    entries.sort(key=lambda e: e['index'])
    picked = [e for e in entries if e['system_id'] == sys_id]
    return {
        'section': section, 'peer_cnt': peer_cnt,
        'system_type': common.get('SYSTEM_TYPE', ''),
        'entries': entries, 'target': picked[-1] if picked else None,
    }


def format_upm_ftp_targets(info, sys_id, where):
    """find_upm_ftp_target 결과를 화면용 표로 만든다(비밀번호 없음)."""
    lines = ['[UPM] PG FTP 타겟 — %s [%s] PEER_CNT=%s SYSTEM_TYPE=%s'
             % (where, info['section'], info['peer_cnt'], info['system_type'] or '?'),
             '    IDX SYSTEM_ID        IP               PORT   MODE  REMOTE_PATH       LOCAL_PATH        BSUBS계정  비고']
    for e in info['entries']:
        mark = '  ▶' if e['system_id'] == sys_id else '   '
        note = [] if e['active'] else ['PEER_CNT 초과 → BSUBS 가 안 읽음']
        if e['cfg_user']:
            note.append('cfg USER_ID=%s (BSUBS 미사용)' % e['cfg_user'])
        lines.append('%s %-3s %-16s %-16s %-6s %-5s %-17s %-17s %-10s %s' % (
            mark, e['tag'], e['system_id'], e['ip'], e['port'],
            'SFTP' if e['use_sftp'] else 'FTP', e['remote_path'], e['local_path'],
            '%s_*_%s' % (info['system_type'] or '?', e['slot']), ' / '.join(note)))
    return '\n'.join(lines)


def read_upm_ftp_target(host, user, path, sys_id, section='BSUBS', common_section='COMMON',
                        key_file=''):
    """PG 서버의 PG_V2.cfg 를 읽어 sys_id 의 UPM FTP 타겟을 돌려주고 표를 화면에 찍는다.

    sys_id 항목이 없거나, PEER_CNT 밖이라 BSUBS 가 읽지 않거나, IP/PORT/USE_SFTP 가
    비어 있으면 SshEnsureError — PG 가 도구로 파일을 보낼 수 없는 설정이다.
    """
    what = 'cfg 읽기(%s@%s:%s)' % (user, host, path)
    if not user:
        raise SshEnsureError('PG_SSH_USER 가 비어 있어 %s 을(를) 할 수 없습니다.' % what)
    result = _run_ssh(host, user, 'cat %s' % shlex.quote(path), key_file, _SSH_TIMEOUT, what)
    info = find_upm_ftp_target(result.stdout.decode(errors='replace'), sys_id, section,
                               common_section)
    _console(format_upm_ftp_targets(info, sys_id, '%s@%s:%s' % (user, host, path)))
    t = info['target']
    if t is None:
        raise SshEnsureError('%s — [%s] 에 SYSTEM_ID_nn=%s 항목이 없습니다 (있는 것: %s). '
                             'PG 가 이 sys-id 로는 파일을 보내지 않습니다.'
                             % (what, section, sys_id,
                                ', '.join(e['system_id'] for e in info['entries']) or '없음'))
    if not t['active']:
        raise SshEnsureError('%s — SYSTEM_ID_%s=%s 가 PEER_CNT=%s 밖이라 BSUBS 가 읽지 않습니다.'
                             % (what, t['tag'], sys_id, info['peer_cnt']))
    missing = [k for k, v in (('IP', t['ip']), ('PORT', t['port']),
                              ('USE_SFTP', t['use_sftp_raw'])) if not v]
    if missing:
        raise SshEnsureError('%s — SYSTEM_ID_%s=%s 의 %s 가 비어 있습니다.'
                             % (what, t['tag'], sys_id, ', '.join(k + '_' + t['tag'] for k in missing)))
    if t['use_sftp_raw'].upper() not in ('Y', 'N'):
        raise SshEnsureError('%s — USE_SFTP_%s=%s 는 Y(SFTP) 또는 N(FTP) 이어야 합니다.'
                             % (what, t['tag'], t['use_sftp_raw']))
    out = dict(t)
    out['port'] = int(t['port'])
    out['system_type'] = info['system_type']
    out['peer_cnt'] = info['peer_cnt']
    return out


def _load_paramiko():
    """paramiko 를 한 번만 임포트해 캐시한다. 없으면 안내 메시지로 실패."""
    global _paramiko
    if _paramiko is None:
        try:
            import paramiko
        except ImportError:
            raise SshEnsureError(
                '원격 명령(stopMP/startMP)에는 paramiko 패키지가 필요합니다 — '
                'pip install paramiko. 시드 후속 명령을 쓰지 않으려면 --no-db-seed-ssh.'
            )
        _paramiko = paramiko
    return _paramiko


def run_remote_command(host, user, command, key_file='', timeout=60, port=_SSH_PORT):
    """command 한 줄을 paramiko 로 실행하고 stdout 을 돌려준다 (DB 시드 후속 명령용).

    ensure_pg_process_running 과 달리 user 가 비어 있으면 **실패**다 — 이 함수는
    호출부(setup/db_seed.robot)가 "명령이 설정돼 있다"고 판단한 뒤에만 부르므로,
    여기까지 와서 계정이 없으면 설정 누락이다. 종료코드 0 이 아니면 `SshEnsureError`.

    key_file 이 있으면 키 인증, 없으면 환경변수 PG_PWD_SSH 로 비밀번호 인증이다
    (비밀번호는 Robot 인자로 받지 않는다 — 모듈 docstring 참조). timeout 은 명령
    출력을 기다리는 시간(초)이다 — 그 사이 아무 출력도 종료도 없으면 실패한다.
    비대화형 exec 이라 원격 `.profile` 은 읽지 않는다(시스템 ssh 와 같다).
    """
    what = '원격 명령(%s@%s: %s)' % (user, host, command)
    if not user:
        raise SshEnsureError(
            'PG_SSH_USER 가 비어 있어 원격 명령을 실행할 수 없습니다 — '
            'config/env/<env>.py 에 PG_SSH_USER 를 넣으십시오: %s' % command
        )
    paramiko = _load_paramiko()

    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())  # = StrictHostKeyChecking=no
    auth = {'key_filename': key_file} if key_file else {
        'password': _ssh_password(),
        'look_for_keys': False, 'allow_agent': False,   # = PubkeyAuthentication=no
    }
    try:
        try:
            client.connect(host, port=int(port), username=user,
                           timeout=_SSH_CONNECT_TIMEOUT,
                           banner_timeout=_SSH_CONNECT_TIMEOUT,
                           auth_timeout=_SSH_CONNECT_TIMEOUT, **auth)
            stdin, stdout, stderr = client.exec_command(command, timeout=float(timeout))
            # 입력은 보내지 않으므로 연결이 살아 있을 때 EOF 를 보내 둔다. 열어 두면
            # ChannelStdinFile.__del__ 이 인터프리터 종료 시점(모듈이 이미 None)에 EOF 를
            # 보내려다 'Exception ignored ... NoneType object is not callable' 을 찍는다.
            stdin.close()
            out = stdout.read().decode(errors='replace').strip()
            err = stderr.read().decode(errors='replace').strip()
            rc = stdout.channel.recv_exit_status()
        except socket.timeout:
            raise SshEnsureError('%s 실패 — %s초 동안 응답이 없습니다(timeout)' % (what, timeout))
        except Exception as e:
            raise SshEnsureError('%s 실패 — %s: %s' % (what, type(e).__name__, e))
    finally:
        client.close()

    if rc != 0:
        raise SshEnsureError('%s 실패(종료코드 %d) — %s' % (what, rc, err or out))
    return out
