# Install FOD monitoring

`fod.install install prometheus` prepares three native systemd services on one Linux host.
They run the FOD session exporter, PostgreSQL 18 supplemental collector and Prometheus server.
Prometheus retains samples under the target's `data/` directory for 15 days by default.
The default endpoints are `127.0.0.1:9818`, `127.0.0.1:9819` and `127.0.0.1:9090`.
The server scrapes all three endpoints every 10 seconds. Its web UI supports PromQL queries.
Use `--port`, `--fod-port`, `--pg-port` and `--retention-days` to change these settings.
All endpoints bind to loopback. LAN PostgreSQL connections are independent of these listeners.

## Prerequisites

Use Linux with systemd, Python 3, a trusted native Prometheus binary for the host architecture,
`fod-monitor` compatible with your FOD database, and a `psql` executable that supports PostgreSQL 18.
The installer copies the supplied Prometheus binary into the target. It does not install OS packages.
Obtain Prometheus from your distribution or the [official downloads](https://prometheus.io/download/).
Check the release's provenance and checksum before supplying its executable.

Create a service account if needed, for example on Debian/Ubuntu:

```bash
sudo useradd --system --no-create-home --shell /usr/sbin/nologin fod-monitoring
```

Prepare a restricted database login following the public
[FOD monitoring role guide](https://github.com/stachwk/fod-prometheus/blob/main/docs/monitor-role.md)
and the [PostgreSQL collector guide](https://github.com/stachwk/fod-prometheus/blob/main/docs/postgresql-collector.md).
The installer does not create database roles or change grants, FOD sessions or schema.
Both collectors connect to the intended primary using read-only sessions.
Use a protected password file and configure TLS for remote connections.
The service account must be able to execute `fod-monitor` and `psql` and read any TLS certificate files.

The exporter scripts are downloaded without GitHub authentication from public
[stachwk/fod-prometheus](https://github.com/stachwk/fod-prometheus), pinned to commit
`3b15acdf1a258ffa6d0cac386ce2632d21f99fd3` (release `v0.1.0`) and checked against bundled SHA-256 values.
The release accepts FOD monitor and session versions 3.5.22 through 3.5.38,
subject to the documented JSON contracts. See the [compatibility guide](https://github.com/stachwk/fod-prometheus/blob/v0.1.0/docs/compatibility.md).
Public repository availability does not establish production qualification.
For offline installation, `--source-dir /path/to/fod-prometheus` copies trusted local scripts instead.
That explicit override does not enforce the pinned source checksums.

## Prepare configuration

Create a private working directory and edit the files below. Substitute the endpoint, user,
database and exact live session selectors. Use distinct aliases for the RW and RO mounts.
The mount paths can be found with `fod.install status --target ...`.
Check selectors against `fod-monitor cluster --json` using the restricted account.

```bash
install -d -m 0700 "$HOME/fod-monitoring-config"
cd "$HOME/fod-monitoring-config"
umask 077
cat > fod.json <<'JSON'
{
  "command": ["/usr/local/bin/fod-monitor", "cluster", "--json"],
  "slots": {
    "rw": {"host_name": "host-a", "mountpoint": "/actual/rw/mount"},
    "ro": {"host_name": "host-b", "mountpoint": "/actual/ro/mount"}
  },
  "interval_seconds": 10,
  "timeout_seconds": 5,
  "max_sample_age_seconds": 30
}
JSON
cat > pg.json <<'JSON'
{"command": ["/usr/bin/psql"], "interval_seconds": 10, "timeout_seconds": 5}
JSON
cat > monitor.env <<'ENV'
FOD_MONITOR_DSN="host=primary.example.net port=15432 dbname=foddbname user=fod_monitor_login sslmode=verify-full options='-c default_transaction_read_only=on -c statement_timeout=3000 -c lock_timeout=1000'"
PGHOST=primary.example.net
PGPORT=15432
PGDATABASE=foddbname
PGUSER=fod_monitor_login
PGSSLMODE=verify-full
PGSSLROOTCERT=/etc/fod-monitoring/ca.crt
PGCONNECT_TIMEOUT=3
PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=3000 -c lock_timeout=1000"
ENV
cat > monitor.pgpass <<'PASS'
primary.example.net:15432:foddbname:fod_monitor_login:REPLACE_WITH_PASSWORD
PASS
chmod 0600 monitor.env monitor.pgpass
```

Set `sslrootcert=/etc/fod-monitoring/ca.crt` in `FOD_MONITOR_DSN` too if the monitor's
libpq connection does not inherit the matching `PGSSLROOTCERT`. The environment file uses
systemd assignment syntax. It is not executed as a shell script. `PGPASSFILE` is set by the
installer to the installed protected copy. Credentials never need to appear in command arguments.

## Install and start

From the complete fod-install checkout, preview the plan with your actual paths:

```bash
./fod.install install prometheus \
  --target /opt/fod-prometheus \
  --prometheus-bin /usr/local/bin/prometheus \
  --run-user fod-monitoring \
  --config "$HOME/fod-monitoring-config/fod.json" \
  --pg-config "$HOME/fod-monitoring-config/pg.json" \
  --env-file "$HOME/fod-monitoring-config/monitor.env" \
  --pgpass-file "$HOME/fod-monitoring-config/monitor.pgpass"
```

Repeat with `sudo` and `--apply --start` to install, enable and start the three services.
`--apply` alone prepares the files and units without starting them. `--start` requires `--apply`.
A plan performs local validation without downloading source or probing the database.
Apply rejects occupied ports and any existing target or generated unit names.
Existing configurations are preserved. In-place upgrades are not implemented for monitoring.
If preparation or startup fails, inspect the target and printed units before retrying.
Prepared files are retained for diagnosis. Do not delete the TSDB to retry a start.

Unit names include a hash of the resolved target, e.g. `fod-monitoring-<hash>-server.service`.
The exact names are printed and saved in `installation.json`. Start prepared units manually
with `sudo systemctl enable --now` followed by those three names. Use `systemctl status`
and `journalctl -u` with the printed names for diagnostics. Stop only those units with
`sudo systemctl stop` when monitoring should stop. Client and database units are independent.
The existing `fod.install status` and `uninstall` commands continue to manage their documented
client/database components. They do not manage monitoring services.

## Verify collection

```bash
curl --fail http://127.0.0.1:9818/metrics
curl --fail http://127.0.0.1:9819/metrics
curl --fail http://127.0.0.1:9090/-/ready
curl --fail --get --data-urlencode 'query=up' http://127.0.0.1:9090/api/v1/query
curl --fail --get --data-urlencode 'query=fod_telemetry_up' http://127.0.0.1:9090/api/v1/query
```

Expect three scrape targets with `up=1`. Also verify `fod_collector_up=1`,
`fod_telemetry_up=1` for every selected live mount and healthy PostgreSQL collector metrics.
HTTP success alone does not establish successful database collection.
The first valid sample initializes counters. Write and read test data through an existing
RW mount, read through RO, then compare `fod_write_bytes_total` and `fod_read_bytes_total`
after another collection interval. PostgreSQL metrics describe their documented database
or cluster scope and cannot be attributed to an individual FOD mount.

## Automated validation

```bash
python3 -m unittest discover -s tests -p test_prometheus_install.py
sudo python3 -m unittest discover -s tests -p test_prometheus_install.py
sudo python3 tests/test_prometheus_stack.py \
  --source-dir /path/to/fod-prometheus \
  --prometheus-bin /path/to/prometheus --run-user YOUR_TEST_USER
```

The opt-in integration test starts three isolated systemd services on free loopback ports,
uses the public pinned exporter download and an actual Prometheus executable, and checks
scraping, fresh synthetic FOD telemetry, a counter delta and PostgreSQL block geometry.
It removes its own units and temporary data afterwards. Synthetic inputs do not qualify
production grants, TLS, or telemetry from a live FOD mount. The supplied source checkout
is used only for the test fixtures. No FOD client or PostgreSQL service is stopped.

## Release v0.1.0 validation, 2026-12-22 to 2026-12-23

The pinned release was validated on Linux amd64 with systemd, Prometheus
2.53.3, native fod-monitor 3.5.22, a live read-only FOD 3.5.28 client,
and PostgreSQL 18.7 (32 KiB data pages, 8 KiB WAL pages, 16 MiB WAL segments).

- Public download and both SHA-256 checks passed; scripts matched the local release.
- Exporter unit tests: 40 passed. Installer monitoring regression: 10 passed.
- Isolated integration: three scrape targets, fresh synthetic telemetry,
  an 8 MiB counter delta and 32 KiB PostgreSQL geometry passed.
- Live integration: restricted non-superuser login, explicit FOD_MONITOR_DSN
  and libpq PGHOST/PGPORT settings, three active systemd services and three
  healthy scrape targets. Both collectors reported up=1.
- PromQL confirmed live RO telemetry age of 2 seconds, five FOD samples
  and six PostgreSQL samples in one minute, and zero discontinuities.
- Cleanup removed the three test units and temporary installation, freed
  the test ports, and preserved PostgreSQL and RO client start timestamps.

The monitoring host, FOD clients and PostgreSQL may reside on different
machines. Do not infer the database endpoint from the monitoring host or
assume localhost. FOD_MONITOR_DSN selects the FOD monitor connection;
standard libpq environment variables configure the separate PG collector.

A transient DNS failure initially blocked the public download; the retry
passed. The live test used a published TCP endpoint on the same physical
host, not a separate monitoring machine. Live RW workload counter deltas,
remote TLS qualification and physical multi-host monitoring remain outside
this final integration test. Client recovery after suspend is a separate
stabilization task. These results do not establish production qualification.

## Historical compatibility results, 2026-12-20 (previous pin)

These results describe the superseded `0c2b384` revision, not the current release.

The pinned exporter was checked against real monitor responses from the existing
PostgreSQL 18.7 server with 32768-byte pages, using read-only connection options.
The database login used for these checks was the existing administrative login.
This establishes protocol compatibility only and does not qualify restricted grants.
No FOD or PostgreSQL service was restarted or reconfigured.

| Check | Result |
|---|---|
| Installed native monitor 3.5.22, real database | JSON schema 1, primary-read-only, exporter collector up = 1 |
| Monitor from client image 3.5.28, real database | JSON schema 1, primary-read-only, exporter collector up = 0 |
| PG18 supplemental collector, real database | collector up = 1, block size = 32768 |
| Synthetic monitor/client 3.5.22 | collector and session telemetry up = 1 |
| Synthetic monitor 3.5.27, 3.5.28 or 3.5.38 | Rejected by exporter version gate |
| Synthetic monitor 3.5.22 with clients 3.5.27, 3.5.28 or 3.5.38 | Collector accepted, session telemetry rejected |
| Synthetic PG18, 8 KiB and 32 KiB pages | Both geometries accepted |

Both real monitors returned no active sessions during this check. Local FOD client
containers were stopped and the second host was unreachable. Fresh RW/RO telemetry,
actual workload counter deltas and current restricted-login grants remain unverified.
There was no runnable monitor 3.5.38 in this test, so its result above is synthetic.
Changing only the version field in an offline copy of the real 3.5.28 response caused
collector acceptance. That diagnostic was never published as live metrics and does not
establish full newer-version compatibility. The exporter separately rejects newer
session versions, so using an older monitor alone does not solve the incompatibility.

The exporter suite passed 34 tests. The compatibility suite passed four tests with
version and geometry subcases. Passing here includes confirming expected rejection
of unsupported versions. Run the compatibility suite with a trusted source checkout:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 tests/test_prometheus_compatibility.py /path/to/fod-prometheus
```

A compatible exporter release needs explicit support and tests for the actual newer
monitor/session schemas before monitoring FOD 3.5.28 can be considered functional.

### Follow-up with running clients, 2026-12-20

After the hosts became available, the three existing client services were restarted
at the user's request. FUSE mounts were confirmed for two RW clients on separate
hosts and one RO client. Both the native 3.5.22 monitor and the monitor in the
3.5.28 image returned three active 3.5.28 sessions with session schema 2 and
sample ages of 0–4 seconds.

The unmodified exporter reported `fod_collector_up=1` with the native monitor,
but `fod_telemetry_up=0` for all three fresh sessions. With the 3.5.28 monitor,
it reported `fod_collector_up=0` and all session indicators remained zero.
This confirms the version incompatibility using real active RW/RO sessions.
The PG18 collector continued to report healthy collection and 32768-byte pages.

An offline diagnostic copy with sample ages set to zero remained rejected.
Adding monitor/session version labels of 3.5.22 made all three sessions accepted. This identifies the version gates as
the immediate blocker for these samples. No changed version labels were published
as live metrics. Full workload counter semantics, restricted grants and broader
newer-version compatibility still need their own validation.
