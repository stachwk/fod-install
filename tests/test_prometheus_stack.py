#!/usr/bin/env python3
"""Opt-in systemd integration test with real exporters/Prometheus and synthetic DB data.
Run as root with --source-dir /path/to/fod-prometheus --prometheus-bin /path/to/prometheus --run-user USER.
Only the three newly created monitoring units are started and stopped.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--source-dir', required=True)
p.add_argument('--prometheus-bin', required=True)
p.add_argument('--run-user', required=True)
a = p.parse_args()
if os.geteuid() != 0:
    p.error('requires root for isolated systemd units')
source = Path(a.source_dir).resolve()
sys.path[:0] = [str(source), str(source / 'tests')]
from test_exporter import snapshot
from test_pg_exporter import sample

root = Path(tempfile.mkdtemp(prefix='fod-monitoring-test-', dir='/opt'))
root.chmod(0o755)
target = root / 'installed'
identity = hashlib.sha256(str(target).encode()).hexdigest()[:16]
names = [f'fod-monitoring-{identity}-{part}.service' for part in ('fod', 'pg', 'server')]
process = subprocess.run
try:
    for name, value in [('fod', snapshot()), ('pg', sample())]:
        path = root / (name + '.json')
        path.write_text(json.dumps(value))
        path.chmod(0o644)
        script = root / (name + '.py')
        script.write_text('import sys\nfrom pathlib import Path\nprint(Path(' + repr(str(path)) + ').read_text())\n')
        script.chmod(0o644)
        cfg = {'command': ['/usr/bin/python3', str(script)], 'interval_seconds': 5, 'timeout_seconds': 2}
        if name == 'fod':
            cfg['slots'] = {'client_a': {'host_name': 'SECRET_HOSTNAME'}}
        (root / (name + '-config.json')).write_text(json.dumps(cfg))
    env = root / 'monitor.env'
    env.write_text('PGUSER=synthetic_test_only\n')
    env.chmod(0o600)
    socks = [socket.socket() for _ in range(3)]
    for sock in socks:
        sock.bind(('127.0.0.1', 0))
    ports = [sock.getsockname()[1] for sock in socks]
    for sock in socks:
        sock.close()
    cmd = [str(Path(__file__).resolve().parents[1] / 'fod.install'), 'install', 'prometheus',
           '--target', str(target), '--prometheus-bin', a.prometheus_bin,
           '--config', str(root / 'fod-config.json'), '--pg-config', str(root / 'pg-config.json'),
           '--env-file', str(env), '--pgpass-file', str(env), '--run-user', a.run_user,
           '--port', str(ports[0]), '--fod-port', str(ports[1]), '--pg-port', str(ports[2]), '--apply', '--start']
    # Omit --source-dir to exercise verified downloads from the public pinned commit.
    process(cmd, check=True)
    base = f'http://127.0.0.1:{ports[0]}'
    def query(expression):
        url = base + '/api/v1/query?' + urllib.parse.urlencode({'query': expression})
        with urllib.request.urlopen(url, timeout=3) as response:
            return json.load(response)['data']['result']
    deadline = time.monotonic() + 45
    while True:
        try:
            up = query('up')
            fresh = query('fod_telemetry_up')
            if len(up) == 3 and all(x['value'][1] == '1' for x in up) and fresh and fresh[0]['value'][1] == '1':
                break
        except (OSError, ValueError):
            pass
        if time.monotonic() >= deadline:
            raise AssertionError('Prometheus did not collect all three targets and fresh telemetry')
        time.sleep(1)
    assert query('fod_pg_block_size_bytes')[0]['value'][1] == '32768'
    (root / 'fod.json').write_text(json.dumps(snapshot(seq=2, written=8388708)))
    deadline = time.monotonic() + 25
    while query('fod_write_bytes_total')[0]['value'][1] != '8388608':
        if time.monotonic() >= deadline:
            raise AssertionError('Write counter delta not scraped')
        time.sleep(1)
    print('PASS: public download, systemd install/start, three scrape targets, fresh telemetry, 8 MiB counter delta, PG 32 KiB geometry')
finally:
    existing = [name for name in names if (Path('/etc/systemd/system') / name).is_file()]
    if existing:
        process(['systemctl', 'disable', '--now', *existing], check=True)
        for name in existing:
            (Path('/etc/systemd/system') / name).unlink()
        process(['systemctl', 'daemon-reload'], check=True)
    shutil.rmtree(root)
