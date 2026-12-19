import importlib.util
import json
import os
from pathlib import Path
import pwd
import socket
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('installer', Path(__file__).resolve().parents[1] / 'installer/prometheus.py')
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


class MonitoringInstallTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.target = self.root / 'target'
        self.units = self.root / 'units'
        self.source = self.root / 'source'
        self.source.mkdir()
        for name in ('exporter.py', 'pg_exporter.py'):
            (self.source / name).write_text('# test fixture\n')
        self.cfg = self.root / 'config.json'
        self.cfg.write_text(json.dumps({'command': ['/usr/bin/true'], 'slots': {'client': {'host_name': 'example'}}}))
        self.env = self.root / 'monitor.env'
        self.env.write_text('PGUSER=observer\n')
        self.env.chmod(0o600)
        self.user = next(u.pw_name for u in pwd.getpwall() if u.pw_uid != 0 and u.pw_name == 'nobody')
        sockets = [socket.socket() for _ in range(3)]
        for s in sockets:
            s.bind(('127.0.0.1', 0))
        self.ports = [s.getsockname()[1] for s in sockets]
        for s in sockets:
            s.close()
        self.args = ['--target', str(self.target), '--source-dir', str(self.source), '--prometheus-bin', '/usr/bin/true',
                     '--config', str(self.cfg), '--pg-config', str(self.cfg), '--env-file', str(self.env),
                     '--pgpass-file', str(self.env), '--run-user', self.user,
                     '--port', str(self.ports[0]), '--fod-port', str(self.ports[1]), '--pg-port', str(self.ports[2])]
        self.addCleanup(patch.stopall)
        patch.dict(os.environ, {'FOD_INSTALL_SYSTEMD_DIR': str(self.units), 'FOD_INSTALL_LOCK_FILE': str(self.root / 'lock')}).start()

    def test_plan_has_no_side_effects(self):
        installer.main(self.args)
        self.assertFalse(self.target.exists())
        self.assertFalse(self.units.exists())

    def test_start_requires_apply(self):
        with self.assertRaises(ValueError):
            installer.main(self.args + ['--start'])

    def test_existing_target_preserved(self):
        self.target.mkdir()
        (self.target / 'user.ini').write_text('keep')
        with self.assertRaises(ValueError):
            installer.main(self.args + ['--apply'])
        self.assertEqual((self.target / 'user.ini').read_text(), 'keep')

    def test_rejects_duplicate_ports(self):
        with self.assertRaises(ValueError):
            installer.main(self.args + ['--pg-port', str(self.ports[0])])

    def test_rejects_public_credentials(self):
        self.env.chmod(0o644)
        with self.assertRaises(ValueError):
            installer.main(self.args)

    def test_rejects_invalid_selectors(self):
        self.cfg.write_text(json.dumps({'command': ['/usr/bin/true'], 'slots': {'x': {'password': 'secret'}}}))
        with self.assertRaises(ValueError):
            installer.main(self.args)

    @unittest.skipUnless(os.geteuid() == 0, 'root apply test')
    def test_apply_and_start_only_monitoring_units(self):
        with patch.object(installer.subprocess, 'run') as run:
            installer.main(self.args + ['--apply', '--start'])
        names = json.loads((self.target / 'installation.json').read_text())['units']
        self.assertEqual(len(names), 3)
        self.assertEqual(run.call_args_list[1].args[0], ['systemctl', 'enable', '--now', *names])
        self.assertEqual((self.target / 'monitor.pgpass').stat().st_mode & 0o777, 0o600)
        self.assertNotEqual((self.target / 'monitor.pgpass').stat().st_uid, 0)
        self.assertIn('127.0.0.1', (self.target / 'prometheus.yml').read_text())
        self.assertEqual(len(list(self.units.glob('*.service'))), 3)
        with self.assertRaises(ValueError):
            installer.main(self.args + ['--apply'])

    @unittest.skipUnless(os.geteuid() == 0, 'root apply test')
    def test_busy_port_leaves_no_target(self):
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', self.ports[0]))
            with self.assertRaises(OSError):
                installer.main(self.args + ['--apply'])
        self.assertFalse(self.target.exists())


if __name__ == '__main__':
    unittest.main()
