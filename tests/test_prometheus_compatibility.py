#!/usr/bin/env python3
"""Check the pinned exporter version boundary using synthetic telemetry.
Usage: python3 tests/test_prometheus_compatibility.py /path/to/fod-prometheus
This documents current compatibility. Expected rejections are not support claims.
"""
import os
from pathlib import Path
import sys
import unittest

source_arg = sys.argv.pop(1) if __name__ == '__main__' and len(sys.argv) > 1 else os.environ.get('FOD_PROMETHEUS_SOURCE')
if not source_arg:
    raise unittest.SkipTest('Set FOD_PROMETHEUS_SOURCE to run exporter compatibility tests')
source = Path(source_arg).resolve()
sys.path[:0] = [str(source), str(source / 'tests')]
from exporter import Exporter
from test_exporter import snapshot
from pg_exporter import PgExporter
from test_pg_exporter import sample


class CompatibilityTests(unittest.TestCase):
    def render(self, monitor, client):
        data = snapshot()
        data['fod_version'] = monitor
        data['cluster']['sessions'][0]['fod_version'] = client
        return Exporter({'client': {'host_name': 'SECRET_HOSTNAME'}}, 30).render(data).decode()

    def test_supported_3522(self):
        text = self.render('3.5.22', '3.5.22')
        self.assertIn('fod_collector_up 1\n', text)
        self.assertIn('fod_telemetry_up{slot="client"} 1\n', text)

    def test_unsupported_monitor_is_rejected(self):
        for version in ('3.5.21', '3.5.39', '3.6.0'):
            with self.subTest(version=version):
                self.assertIn('fod_collector_up 0\n', self.render(version, version))

    def test_mixed_supported_versions(self):
        for version in ('3.5.27', '3.5.28', '3.5.38'):
            with self.subTest(version=version):
                for monitor, client in (('3.5.22', version), (version, '3.5.22'), (version, version)):
                    text = self.render(monitor, client)
                    self.assertIn('fod_collector_up 1\n', text)
                    self.assertIn('fod_telemetry_up{slot="client"} 1\n', text)

    def test_unsupported_clients_are_rejected(self):
        for version in ('3.5.21', '3.5.39', '3.6.0'):
            with self.subTest(version=version):
                text = self.render('3.5.22', version)
                self.assertIn('fod_collector_up 1\n', text)
                self.assertIn('fod_telemetry_up{slot="client"} 0\n', text)
                self.assertNotIn('fod_write_bytes_total{', text)

    def test_pg18_geometries(self):
        for block in (8192, 32768):
            with self.subTest(block=block):
                text = PgExporter().render(sample(block)).decode()
                self.assertIn('fod_pg_collector_up 1\n', text)
                self.assertIn(f'fod_pg_block_size_bytes {block}\n', text)


if __name__ == '__main__':
    unittest.main()
