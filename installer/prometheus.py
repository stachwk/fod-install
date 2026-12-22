#!/usr/bin/env python3
"""Install the optional native FOD monitoring stack from trusted local artifacts."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import shutil
import socket
import subprocess
import sys
import time
import urllib.request

EXPORTER_VERSION = "0.1.0"
EXPORTER_REVISION = "3b15acdf1a258ffa6d0cac386ce2632d21f99fd3"
EXPORTER_HASHES = {
    "exporter.py": "9439e8c309f4b6930617703d02cf73b6aa99bdbe958087756121d68bdd3459ed",
    "pg_exporter.py": "6aeabe87227da6ef90e9538afc9d723cb0dcfcc1f482783d78c94b93490cdde8",
}

def exporter_sources(source):
    result = {}
    for name, digest in EXPORTER_HASHES.items():
        if source:
            data = (source / name).read_bytes()
        else:
            url = f"https://raw.githubusercontent.com/stachwk/fod-prometheus/{EXPORTER_REVISION}/{name}"
            with urllib.request.urlopen(url, timeout=30) as response:
                data = response.read(1024 * 1024)
            if hashlib.sha256(data).hexdigest() != digest:
                raise ValueError("Downloaded exporter checksum mismatch")
        result[name] = data.decode("utf-8")
    return result


def safe_path(value):
    p = Path(value).resolve()
    if not re.fullmatch(r'/[A-Za-z0-9_./-]+', str(p)):
        raise ValueError('Paths must be absolute, canonical and contain only safe characters')
    return p


def config(path):
    data = json.loads(path.read_text())
    if not isinstance(data, dict):
        raise ValueError('Configuration must be an object')
    command = data.get('command')
    if not isinstance(command, list) or not command or not all(isinstance(v, str) and v for v in command):
        raise ValueError('Configuration requires a command array')
    executable = shutil.which(command[0])
    if not executable:
        raise ValueError('Collector executable not found')
    data['command'][0] = executable
    interval, timeout = data.get('interval_seconds', 10), data.get('timeout_seconds', 5)
    if type(interval) is not int or type(timeout) is not int or not 5 <= interval <= 300 or not 1 <= timeout < interval:
        raise ValueError('Invalid collector timing')
    return data


def service(user, target, command, environment=False, write=False):
    return '\n'.join([
        '[Unit]', 'Description=FOD monitoring', 'After=network-online.target',
        'Wants=network-online.target', '[Service]', 'Type=simple', f'User={user}',
        f'WorkingDirectory={target}',
        *([f'EnvironmentFile={target}/monitor.env', f'Environment=PGPASSFILE={target}/monitor.pgpass'] if environment else []),
        'ExecStart=' + ' '.join(command), 'Restart=on-failure', 'RestartSec=5',
        'NoNewPrivileges=true', 'ProtectSystem=strict', 'ProtectHome=read-only',
        'PrivateTmp=true', 'UMask=0077',
        *([f'ReadWritePaths={target}/data'] if write else []),
        '[Install]', 'WantedBy=multi-user.target', '',
    ])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--target', default='/opt/fod-prometheus')
    parser.add_argument('--source-dir', help='Optional trusted local checkout instead of pinned public download')
    parser.add_argument('--prometheus-bin', required=True)
    parser.add_argument('--config', required=True, help='FOD exporter JSON with actual session selectors')
    parser.add_argument('--pg-config', required=True, help='PostgreSQL exporter JSON')
    parser.add_argument('--env-file', required=True, help='systemd environment file with restricted monitor connection settings')
    parser.add_argument('--pgpass-file', required=True)
    parser.add_argument('--run-user', required=True, help='Existing non-root service account')
    parser.add_argument('--port', type=int, default=9090)
    parser.add_argument('--fod-port', type=int, default=9818)
    parser.add_argument('--pg-port', type=int, default=9819)
    parser.add_argument('--retention-days', type=int, default=15)
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--apply', action='store_true')
    group.add_argument('--dry-run', action='store_true')
    parser.add_argument('--start', action='store_true')
    args = parser.parse_args(argv)
    if args.start and not args.apply:
        raise ValueError('--start requires --apply')
    target = safe_path(args.target)
    source = safe_path(args.source_dir) if args.source_dir else None
    binary = safe_path(args.prometheus_bin)
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise ValueError('A trusted executable Prometheus binary is required')
    for name in ('exporter.py', 'pg_exporter.py'):
        if source and not (source / name).is_file():
            raise ValueError('Incomplete fod-prometheus checkout')
    if not re.fullmatch(r'[a-z_][a-z0-9_-]*', args.run_user):
        raise ValueError('Invalid service user')
    user = pwd.getpwnam(args.run_user)
    if user.pw_uid == 0:
        raise ValueError('Monitoring must run as a non-root account')
    ports = (args.port, args.fod_port, args.pg_port)
    if len(set(ports)) != 3 or not all(1024 <= p <= 65535 for p in ports):
        raise ValueError('Three distinct unprivileged ports are required')
    if not 1 <= args.retention_days <= 3650:
        raise ValueError('Invalid retention')
    fod_config = config(Path(args.config))
    pg_config = config(Path(args.pg_config))
    slots = fod_config.get('slots')
    if not isinstance(slots, dict) or not 1 <= len(slots) <= 32:
        raise ValueError('Specify actual FOD session selectors in slots')
    for alias, selector in slots.items():
        if not re.fullmatch(r'[A-Za-z0-9_-]{1,48}', alias) or not isinstance(selector, dict):
            raise ValueError('Invalid slot alias or selector')
        if set(selector) - {'host_name', 'mountpoint'} or not selector.get('host_name'):
            raise ValueError('Invalid slot selector')
        if any(not isinstance(v, str) or not 1 <= len(v) <= 4096 for v in selector.values()):
            raise ValueError('Invalid selector value')
    age = fod_config.get('max_sample_age_seconds', 30)
    if type(age) is not int or not 15 <= age <= 300:
        raise ValueError('Invalid maximum sample age')
    for name in (args.env_file, args.pgpass_file):
        p = Path(name)
        if not p.is_file() or p.stat().st_mode & 0o077:
            raise ValueError('Credential files must be owner-only (0600)')
    units_dir = safe_path(os.environ.get('FOD_INSTALL_SYSTEMD_DIR', '/etc/systemd/system'))
    identity = hashlib.sha256(str(target).encode()).hexdigest()[:16]
    names = [f'fod-monitoring-{identity}-{part}.service' for part in ('fod', 'pg', 'server')]
    if target.exists() or target.is_symlink() or any((units_dir / n).exists() or (units_dir / n).is_symlink() for n in names):
        raise ValueError('Target or units already exist; existing configuration is preserved')
    print(f'PLAN: monitoring target={target} user={args.run_user} ports={ports}')
    print('UNITS: ' + ' '.join(names))
    if not args.apply:
        print('DRY RUN: no files, services or database settings changed')
        return
    if os.geteuid() != 0:
        raise ValueError('--apply requires root')
    lock_path = os.environ.get('FOD_INSTALL_LOCK_FILE', '/run/lock/fod.install.lock')
    with open(lock_path, 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        parent = target.parent
        while not parent.exists():
            parent = parent.parent
        if os.statvfs(parent).f_flag & os.ST_NOEXEC:
            raise ValueError('Target filesystem is mounted noexec')
        sources = exporter_sources(source)
        sockets = []
        try:
            for port in ports:
                sock = socket.socket()
                sockets.append(sock)
                sock.bind(('127.0.0.1', port))
            target.mkdir(mode=0o755, parents=True, exist_ok=False)
            target.chmod(0o755)
            def write(name, text, mode=0o644, owner=False):
                path = target / name
                with path.open('x') as out:
                    out.write(text)
                path.chmod(mode)
                if owner:
                    os.chown(path, user.pw_uid, user.pw_gid)
            for name in ('exporter.py', 'pg_exporter.py'):
                write(name, sources[name])
            shutil.copyfile(binary, target / 'prometheus')
            (target / 'prometheus').chmod(0o755)
            write('fod.json', json.dumps(fod_config), 0o600, True)
            write('pg.json', json.dumps(pg_config), 0o600, True)
            write('monitor.env', Path(args.env_file).read_text(), 0o600)
            write('monitor.pgpass', Path(args.pgpass_file).read_text(), 0o600, True)
            write('prometheus.yml', 'global:\n  scrape_interval: 10s\n  scrape_timeout: 5s\nscrape_configs:\n' + ''.join(
                f'  - job_name: {job}\n    static_configs:\n      - targets: ["127.0.0.1:{port}"]\n'
                for job, port in zip(('fod', 'postgresql', 'prometheus'), (args.fod_port, args.pg_port, args.port))))
            (target / 'data').mkdir(mode=0o700)
            os.chown(target / 'data', user.pw_uid, user.pw_gid)
            commands = [
                ['/usr/bin/python3', str(target / 'exporter.py'), '--config', str(target / 'fod.json'), '--port', str(args.fod_port)],
                ['/usr/bin/python3', str(target / 'pg_exporter.py'), '--config', str(target / 'pg.json'), '--port', str(args.pg_port)],
                [str(target / 'prometheus'), '--config.file=' + str(target / 'prometheus.yml'), '--storage.tsdb.path=' + str(target / 'data'),
                 '--storage.tsdb.retention.time=' + str(args.retention_days) + 'd', '--web.listen-address=127.0.0.1:' + str(args.port)],
            ]
            units_dir.mkdir(parents=True, exist_ok=True)
            for index, (name, command) in enumerate(zip(names, commands)):
                with (units_dir / name).open('x') as out:
                    out.write(service(args.run_user, target, command, index < 2, index == 2))
            write('installation.json', json.dumps({'units': names, 'ports': ports, 'source': str(source) if source else EXPORTER_REVISION, 'exporter_version': None if source else EXPORTER_VERSION}))
        finally:
            for sock in sockets:
                sock.close()
        subprocess.run(['systemctl', 'daemon-reload'], check=True)
        if args.start:
            subprocess.run(['systemctl', 'enable', '--now', *names], check=True)
            subprocess.run(['systemctl', 'is-active', *names], check=True)
            deadline = time.monotonic() + 20
            for port, endpoint in ((args.port, '/-/ready'), (args.fod_port, '/metrics'), (args.pg_port, '/metrics')):
                while True:
                    try:
                        with urllib.request.urlopen(f'http://127.0.0.1:{port}{endpoint}', timeout=2) as response:
                            if response.status == 200:
                                break
                    except OSError:
                        pass
                    if time.monotonic() >= deadline:
                        raise ValueError('Monitoring HTTP startup failed; inspect the installed units')
                    time.sleep(0.5)
        print('Installed. Configuration and TSDB data remain under ' + str(target))


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.SubprocessError) as error:
        print('ERROR: ' + str(error), file=sys.stderr)
        sys.exit(2)
