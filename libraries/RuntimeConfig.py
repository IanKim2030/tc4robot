"""Resolve one configuration snapshot before DB seeding and regression execution."""
import json
import os
from pathlib import Path
import re
import sys

from robot.conf import RobotSettings
from robot.run import RobotFramework
from robot.utils import split_args_from_name_or_path
from robot.variables.scopes import GlobalVariables

import SshHelper

_ROOT = Path(__file__).resolve().parent.parent

# A catalog entry may carry "targets": [...]. It is then read only for those runner
# targets and for `all` (which runs every suite), so other runs — single nodes and
# tag targets such as smoke — never depend on its keys. A direct Robot CLI run of
# that suite resolves the entry itself (resolve_settings with its own target).


def _entry_applies(entry: dict, target: str) -> bool:
    targets = entry.get('targets')
    return not targets or target == 'all' or target in targets


def _load_resource_variables(variables, path: str) -> None:
    """Apply a resource file's Variables section without overwriting.

    RF 7 exposes ``robot.running.ResourceFile`` and ``set_from_variable_section``;
    RF 6 and older only have ``ResourceFileBuilder`` and ``set_from_variable_table``.
    The test host still runs an older RF, so both are supported.
    """
    try:
        from robot.running import ResourceFile
        section = ResourceFile.from_file_system(path).variables
    except ImportError:
        from robot.running.builder import ResourceFileBuilder
        section = ResourceFileBuilder().build(path).variables
    setter = getattr(variables, 'set_from_variable_section', None)
    if setter is None:
        setter = variables.set_from_variable_table
    setter(section)


def get_variables(snapshot: str) -> dict:
    """Load the private, per-run JSON snapshot as a Robot variable file."""
    return json.loads(Path(snapshot).read_text(encoding='utf-8'))


def _resolve(options: dict, target: str, reader=None, sources=None) -> dict:
    """Resolve the snapshot. When ``sources`` is a dict it receives name -> origin text."""
    if sources is None:
        sources = {}
    variables = GlobalVariables(RobotSettings({}))
    names = set()
    for spec in options.get('variablefile', []):
        path, args = split_args_from_name_or_path(spec)
        for name, _ in variables.set_from_file(path, args):
            # RF 6 returns decorated names ('${X}'); RF 7 returns bare ones ('X').
            if name[:2] in ('${', '@{', '&{') and name.endswith('}'):
                name = name[2:-1]
            names.add(name)
            sources[name] = '환경 파일 %s' % Path(path).name
    cli = options.get('variable', [])
    variables._set_cli_variables(RobotSettings({'variable': cli}))
    for item in cli:
        name = item.split(':', 1)[0]
        names.add(name)
        sources[name] = 'CLI --variable'
    protected = {name.replace('_', '').replace(' ', '').lower() for name in names}
    for resource in ['variables', 'nag_variables', 'pcf_variables',
                     'upm_variables', 'lrs_server_variables', 'lrs_variables',
                     'cds_variables', 'nwdaf_variables', 'rts_variables',
                     'cms_variables', 'sras_variables']:
        path = _ROOT / 'resources' / (resource + '.robot')
        variables['${CURDIR}'] = str(path.parent)
        _load_resource_variables(variables, str(path))
    enabled = variables['${REMOTE_CONFIG_ENABLED}']
    enabled = str(enabled).lower() not in {'false', '0', 'no', 'off', ''}
    remote_names = set()
    if not enabled:
        remote_skip = '원격 설정 꺼짐(--no-remote-config)'
    elif options.get('dryrun'):
        remote_skip = 'dryrun — 원격 미조회'
    else:
        remote_skip = None
    if remote_skip:
        mapping_path = variables['${REMOTE_CONFIG_MAP_PATH}']
        for entry in json.loads(Path(mapping_path).read_text(encoding='utf-8')):
            if not _entry_applies(entry, target):
                continue
            sources.setdefault(entry['variable'], '기본값 (%s)' % remote_skip)
            names.add(entry['variable'])
    if enabled and not options.get('dryrun'):
        mapping_path = variables['${REMOTE_CONFIG_MAP_PATH}']
        mappings = json.loads(Path(mapping_path).read_text(encoding='utf-8'))
        groups = {}
        seen = set()
        for entry in mappings:
            name = entry['variable']
            normalized = name.replace('_', '').replace(' ', '').lower()
            if normalized in seen:
                raise AssertionError('Duplicate remote variable mapping: %s' % name)
            seen.add(normalized)
            if not _entry_applies(entry, target):
                continue
            if normalized in protected:
                sources[name] = sources.get(name, '명시값') + ' (원격 매핑보다 우선)'
                continue
            path = variables.replace_scalar(entry['path'])
            if not path:
                sources[name] = '기본값 (원격 매핑 비활성: 경로 비어 있음)'
                names.add(name)
                continue
            host = variables.replace_scalar(entry.get('host', '${PG_HOST}'))
            section = variables.replace_scalar(entry['section'])
            key = variables.replace_scalar(entry['key'])
            groups.setdefault((host, path, section), []).append(
                (name, key, entry.get('type', 'string'), entry.get('pg_default')))
        user = variables['${PG_SSH_USER}']
        if groups and not user:
            raise AssertionError('PG_SSH_USER is required for remote configuration; '
                                 'use --no-remote-config for an explicitly offline run.')
        read = reader or SshHelper.read_remote_cfg
        for (host, path, section), entries in groups.items():
            keys = list(dict.fromkeys(key for _, key, _, _ in entries))
            # "pg_default" 가 있는 항목은 cfg 에 없어도 된다 — PG 가 그 값을 쓰기 때문이다.
            optional = [key for _, key, _, pg_default in entries if pg_default is not None]
            kwargs = {'key_file': variables['${PG_SSH_KEY_FILE}']}
            if optional:
                kwargs['optional'] = optional
            remote = read(host, user, path, section, keys, **kwargs)
            for name, key, kind, pg_default in entries:
                absent = key not in remote
                raw = pg_default if absent else remote[key]
                if kind in {'port', 'integer'}:
                    value = int(raw)
                    if kind == 'port' and not 1 <= value <= 65535:
                        raise AssertionError('Invalid remote port for %s: %s' % (name, value))
                elif kind == 'boolean':
                    if str(raw).lower() not in {'true', 'false', '1', '0', 'yes', 'no', 'on', 'off'}:
                        raise AssertionError('Invalid remote boolean for %s' % name)
                    value = str(raw).lower() in {'true', '1', 'yes', 'on'}
                elif kind == 'string':
                    value = str(raw)
                else:
                    raise AssertionError('Unknown remote setting type: %s' % kind)
                try:
                    previous = variables['${%s}' % name]
                except Exception:  # not defined by any resource default
                    previous = None
                variables['${%s}' % name] = value
                remote_names.add(name)
                where = '원격 %s:%s [%s] %s' % (host, path, section, key)
                if absent:
                    where += ' 없음 → PG 기본값'
                if previous is None:
                    sources[name] = where
                elif str(previous) == str(value):
                    sources[name] = where + ' (기본값과 같음)'
                elif previous == '':
                    sources[name] = where + ' (기본값 비어 있음)'
                else:
                    sources[name] = where + ' (기본값 %s 와 다름)' % previous
    # Freeze explicit overrides and remotely resolved ports, preserving suite-local
    # protocol overrides (for example NAG's LRS_TX_BYTE0) below this layer.
    names.update(remote_names)
    names.update(('NAG_PG_PORT', 'PCF_PG_PORT'))
    for name in names:
        sources.setdefault(name, '기본값 (resources/*_variables.robot)')
    resolved = {name: variables['${%s}' % name] for name in names}
    resolved['RUNTIME_CONFIG_RESOLVED'] = True
    resolved['RUNTIME_CONFIG_DRYRUN'] = bool(options.get('dryrun'))
    return resolved


_SECRET_NAME = re.compile(r'PWD|PASSW|SECRET|TOKEN|CREDENTIAL', re.I)
_SECRET_IN_VALUE = re.compile(r'((?:PWD|PASSWORD)\s*=)[^;]*', re.I)
_ORIGIN_ORDER = ('원격', 'CLI', '환경 파일', '명시값', '러너', '기본값')


def _display(name: str, value) -> str:
    """Render one value for the report; credentials are never shown."""
    if _SECRET_NAME.search(name):
        return '****' if value not in (None, '') else '(비어 있음)'
    text = _SECRET_IN_VALUE.sub(r'\1****', str(value))
    return text if len(text) <= 48 else text[:45] + '...'


def _origin_rank(origin: str) -> int:
    for rank, prefix in enumerate(_ORIGIN_ORDER):
        if origin.startswith(prefix):
            return rank
    return len(_ORIGIN_ORDER)


def format_report(resolved: dict, sources: dict, header: str = '') -> str:
    """Return a plain-text table of every snapshot value with its origin."""
    rows = [(name, _display(name, resolved[name]), sources.get(name, '?'))
            for name in resolved if not name.startswith('RUNTIME_CONFIG_')]
    rows.sort(key=lambda row: (_origin_rank(row[2]), row[0]))
    width_name = max([4] + [len(row[0]) for row in rows])
    width_value = max([4] + [len(row[1]) for row in rows])
    remote = sum(1 for row in rows if row[2].startswith('원격'))
    lines = ['[Config] 설정값 리포트%s — %d개 (원격 cfg 적용 %d개)' % (header, len(rows), remote),
             '  %-*s  %-*s  %s' % (width_name, 'NAME', width_value, 'VALUE', 'SOURCE'),
             '  ' + '-' * (width_name + width_value + 40)]
    lines += ['  %-*s  %-*s  %s' % (width_name, n, width_value, v, o) for n, v, o in rows]
    return '\n'.join(lines)


def resolve_settings(target: str, *names) -> dict:
    """Return ``names`` with runner precedence (CLI > env > remote cfg > defaults).

    Under run_tests.sh the snapshot already holds the values. A direct Robot CLI
    run resolves them here once, with the same catalog, and prints the report.
    """
    from robot.libraries.BuiltIn import BuiltIn
    builtin = BuiltIn()
    if builtin.get_variable_value('${RUNTIME_CONFIG_RESOLVED}', False):
        return {name: builtin.get_variable_value('${%s}' % name) for name in names}
    options, _ = RobotFramework().parse_arguments(sys.argv[1:])
    sources = {}
    values = _resolve(options, target, sources=sources)
    picked = {name: values[name] if name in values else builtin.get_variable_value('${%s}' % name)
              for name in names}
    from robot.api import logger
    logger.console(format_report(picked, sources, ' (Robot CLI 직접 실행 — %s)' % target))
    return picked


def resolve_nag_ports() -> dict:
    """Resolve direct Robot CLI runs using the same precedence as the runner."""
    return resolve_settings('nag', 'NAG_PG_PORT', 'PCF_PG_PORT')


class _SelectedTestsListener:
    """Record the running suite's selected tests when it starts.

    During Suite Setup the execution context only holds the result suite, which has
    no tests yet. A library listener receives the running suite's data instead, and
    Robot calls it for the suite that imported the library (checked on 6.0.2 and 7.4).
    """
    ROBOT_LISTENER_API_VERSION = 3

    def __init__(self):
        self.tags = []

    def start_suite(self, data, result):
        self.tags = [[str(tag) for tag in test.tags] for test in data.tests]


_SELECTED_TESTS = _SelectedTestsListener()
ROBOT_LIBRARY_LISTENER = _SELECTED_TESTS


def selected_test_tags() -> list:
    """Return the tags of each test selected to run in the current suite, in file order.

    Selection options (--test, --include, --exclude) are applied before execution,
    so a Suite Setup can tell which path its first selected test needs.
    Returns an empty list before any suite has started.
    """
    return [list(tags) for tags in _SELECTED_TESTS.tags]


def _main() -> None:
    snapshot, target, seed_file, *args = sys.argv[1:]
    options, _ = RobotFramework().parse_arguments(args + ['tests/'])
    sources = {}
    resolved = _resolve(options, target, sources=sources)
    if not any(name.replace("_", "").replace(" ", "").lower() == "dbseedfile"
               for name in resolved):
        resolved["DB_SEED_FILE"] = seed_file
        sources["DB_SEED_FILE"] = '러너 (환경별 시드 파일)'
    # Never print credentials or store a world-readable configuration snapshot.
    descriptor = os.open(snapshot, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, 'w', encoding='utf-8') as stream:
        json.dump(resolved, stream, ensure_ascii=False)
    print('[Config] Resolved configuration for DB seed and tests.')
    # The report masks credentials, but keeps the snapshot's owner-only permission
    # because it still lists hosts and subscriber numbers.
    report = format_report(resolved, sources, ' (대상: %s)' % target)
    report_path = str(Path(snapshot).with_name(Path(snapshot).stem + '-report.txt'))
    descriptor = os.open(report_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, 'w', encoding='utf-8') as stream:
        stream.write(report + '\n')
    print(report)
    print('[Config] Report saved: %s' % report_path)


if __name__ == '__main__':
    _main()
