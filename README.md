# FOD Install

Public installer for the FOD Docker client and a separate PostgreSQL 18 server. It is maintained independently of the private FOD source repository, so users can obtain the installer without access to FOD source.

## Download and inspect

Clone the complete repository. The client installer needs the hash-verified templates kept under `installer/` beside `fod.install`.

```bash
git clone https://github.com/stachwk/fod-install.git ~/git/fod-install
cd ~/git/fod-install
./fod.install --help
```

The default client version is FOD 3.5.28. Version 3.5.27 is also available. FOD client installation is Docker-only. The optional monitoring stack uses native systemd services. Client mode defaults to `readwrite`; use `--mode readonly` for a client that rejects filesystem writes. For new clients, legacy `--mode docker` selects `readwrite`. `--mode native` remains unsupported.

## Install monitoring

Use `./fod.install install prometheus --help` to install the FOD session exporter,
PostgreSQL 18 supplemental collector and Prometheus server as independent native
systemd services. The exporters are downloaded from the public `stachwk/fod-prometheus`
repository at a pinned commit with checksum verification. Supply a trusted Prometheus
binary, a non-root service account, session selectors and restricted database credentials.
The pinned FOD exporter currently accepts only version 3.5.22 telemetry. Monitoring
3.5.28 clients requires an exporter compatibility update.
See the [complete monitoring installation and verification guide](docs/prometheus.md).

## Install an FOD client

The client installer expects an existing PostgreSQL server, database, and initialized FOD schema. It checks the schema before applying the configuration. Review the plan first.

```bash
sudo ./fod.install install client --target /opt/fod-client-readwrite-01 \
  --pg-container fod-pg-primary-1 --network fod-pg-network
```

A new client gets a unique mount path under `/srv/fod/mounts/fod/<project>/<session>`. Use `--mount-dir` to provide an exact unused path. The default target is `/opt/fod`. For an existing managed target, use `--in-place`. This preserves `.env`, `fod.ini`, and `compose.yaml` while creating a versioned client configuration. The legacy `--mode docker` alias is accepted with `--in-place` and preserves the existing FOD mode; explicit `--mode readwrite` or `--mode readonly` is rejected there. The plan reports the mode found in `[fod] force_read_only`; if it cannot determine it, it reports `mode=preserved`.

Client target and mount paths support ASCII letters, digits, dots, underscores, hyphens and slashes. For an in-place installation, the installer uses `FOD_PG_PASSWORD` from the existing environment file and recognizes the legacy `POSTGRES_PASSWORD` key when the client key is absent.

For a local installation, use `--pg-container NAME` (default
`fod-pg-primary-1`). The installer obtains the password from that container
and the client connects to PostgreSQL over the existing Docker network. The
legacy combination `--pg-container NAME --pg-host HOST` still uses the local
container for credentials and SQL checks against the remote endpoint.

For an independent client, install system `psql`, Python 3.9 or later and
GNU `timeout` on the client host. Pass `--pg-password-file` with
`--pg-host`, `--pg-port`, `--pg-database` and `--pg-user`. Choose exactly
one credential source. The password file is for a new target and contains
the PostgreSQL client role password alone, optionally followed by a single
LF. Use an absolute path without symlinks, mode 0600 and the owner running
the installer (root for `--apply`). The file accepts UTF-8 passwords up to
4096 bytes. FOD 3.5 connection parameters require passwords without ASCII
whitespace, control characters, backslashes or an initial single quote.
Keep the schema administrator password separate.

Use an existing Docker network on the client host, such as a local bridge
with routing to the PostgreSQL endpoint. Host `psql` and the client container
both need network access. The client role must be able to connect to the
maintenance database `postgres` for the existence check and to the named
FOD database. Dry-run validates the configuration and password file locally.
Apply verifies the pinned image and runs bounded, read-only SQL checks
before preparing the mount, configuration and units. The generated `.env`
stores the client password with mode 0600. The independent client's systemd
unit starts Compose and monitors the exact client container. If PostgreSQL
is unavailable, apply fails during preflight. If it becomes unavailable
after preflight, client startup and the existing health check report failure.

```bash
remote=(
  install client --mode readonly --version 3.5.28
  --target /opt/fod-stab-min-remote --mount-dir /srv/fod/mount-stab-min-remote
  --pg-host 192.168.1.185 --pg-port 25432 --pg-database foddbname_stab_min
  --pg-user fod_stab_min --pg-password-file /root/fod-stab-min.pgpassword
  --network fod-stab-min-client
)
sudo ./fod.install "${remote[@]}" --dry-run
sudo ./fod.install "${remote[@]}" --apply --start
sudo ./fod.install status --target /opt/fod-stab-min-remote
```

Add `--apply` to prepare files and inactive systemd units. Add `--start` with `--apply` to enable and start the client. The installer does not create or migrate an FOD schema.

```bash
sudo ./fod.install install client --target /opt/fod-client-readwrite-01 \
  --pg-container fod-pg-primary-1 --network fod-pg-network --apply --start
sudo ./fod.install status --target /opt/fod-client-readwrite-01
```

`status` reports a managed client deployment. It does not report a standalone PostgreSQL installation.

## Client mode

New clients are read/write by default. To create a client that exposes FOD only for reads:

```bash
sudo ./fod.install install client --mode readonly --apply --start
```

`readonly` writes `force_read_only = true` to the generated `fod.ini`; the default
`readwrite` writes `force_read_only = false`. This affects only the FOD client and
does not make PostgreSQL read-only. FOD clients still need writable PostgreSQL
for client and open-file lease state, including in `readonly` mode. A client
cannot mount directly from a physical PostgreSQL standby. Verify a readonly
deployment by checking that a normal file creation attempt on the mounted FOD
path fails.

`--in-place` preserves the existing client mode and reports `mode=readwrite`
or `mode=readonly` when explicitly configured, otherwise `mode=preserved`.
Explicit `readwrite` and `readonly` modes require a new target. The legacy
`--mode docker` argument remains accepted, including with `--in-place`.

## Multiple client instances on one host

New installations use two systemd units uniquely and deterministically named
from the resolved `--target` directory (equivalent path spellings produce the
same unit identity):

- `fod-compose-<target-hash>.service`
- `fod-mount-propagation-<target-hash>.service`

Compose project names also include the same target hash, avoiding collisions
when two directories have the same basename. Each client has its own
container and mount while sharing the PostgreSQL database. `readwrite` and
`readonly` clients can run independently. The legacy `/opt/fod` deployment
using `fod-compose.service` and `fod-mount-propagation.service` is
recognized without renaming or stopping those services. For an older installation,
continue using the exact target spelling recorded in its unit `WorkingDirectory`.
The installer does
not touch `fod-docker-deploy.service`.

Example for an additional read-only client:

```bash
sudo ./fod.install install client --target /opt/fod-readonly-test --mode readonly --apply --start
sudo ./fod.install status --target /opt/fod-readonly-test
```

Use `status`, `configure` and `uninstall` with that same target; they operate
on only its own pair of units. Run independent integration checks before
relying on a new mount for production writes.

## Local user access

The default client restricts access to root and the mount owner. For a new
client, add `--allow-other` to `install client` to admit other local users.
File and directory permissions still apply. A root-owned directory with mode
0755 permits listing and traversal but only its owner can create files there.

For an existing managed client, use its original target (default `/opt/fod`).
Finish writes and close open files first. Applying a change briefly interrupts
access to a running mount. PostgreSQL stays online.

```bash
sudo ./fod.install configure client --allow-other --dry-run
sudo ./fod.install configure client --allow-other --apply
sudo ./fod.install status
```

The installer backs up the INI and Compose override under the target,
sets `allow_other` and `FOD_ALLOW_OTHER`, and restarts only a previously
running client. A prepared client stays stopped. Verify access as an ordinary
user with `ls -ld` and `df -Ph` on the mount path reported by status.
The kernel mount options alone do not identify the FOD session access policy.

To restore owner/root access, run

```bash
sudo ./fod.install configure client --no-allow-other --apply
```

## Install PostgreSQL

`install pg` creates a separate PostgreSQL 18.7 server built with 32 KiB database pages. Without `--mode` it remains a standalone server. `--mode master` prepares a streaming-replication primary; `--mode slave` creates a physical read-only replica in its own target. Defaults for standalone/master are `/opt/fod-pg`, container `fod-pg-primary-1`, and network `fod-pg-network`. The installer generates passwords and stores credentials in `.env` with owner-only permissions. Persistent data is stored under each target's `data/` directory.

The installer requires a new data directory and an unused container name. It reuses an existing network only when it is an empty local bridge named `fod-pg-network`, or when it is an empty local bridge labeled for the selected installation target. Existing database volumes are never attached. The PostgreSQL server starts without an FOD schema in standalone and master modes. Initialize FOD once on the writable server before installing a client. Slaves replicate the schema.

```bash
sudo ./fod.install install pg
sudo ./fod.install install pg --apply --start
```

If you ran `install pg --apply` without `--start`, repeat the command with the same settings and add `--start`. The installer checks the container in `created` state, its image, network, data directory and credentials before starting it. It refuses to reuse a nonempty data directory. A successful block size check confirms PostgreSQL readiness only. Initialize the FOD schema once on a new, empty database before installing the client.

### Streaming replication

Create a primary explicitly to enable streaming replication:

```bash
sudo ./fod.install install pg --mode master --publish-port 15432 --apply --start
```

The master creates one shared `fod_repl` login in the cluster and supports up to 32 replication slots. Its generated replication password is in the protected `/opt/fod-pg/.env`. No host port is published by default. To accept slaves outside the Docker network, publish a host port and bind it to a reachable interface, for example `--publish-port 5432 --bind-address 0.0.0.0`. A firewall should restrict access to that port; the replication-only account is password protected, but the generated HBA rule accepts replication connections from any source address.

Each slave needs its own empty target. Container-to-container replication uses the master's Docker network and reads the credentials from the primary target:

```bash
sudo ./fod.install install pg --mode slave --target /opt/fod-pg-slave-1 \
  --primary-container fod-pg-primary-1 --primary-target /opt/fod-pg \
  --apply --start
```

The container name is resolved inside the shared Docker network. Repeat with a different target for every additional slave; the installer derives a unique container name and replication slot from each target. The slaves share the master's replication account. Replica slots are dropped when a stopped slave is uninstalled; uninstall needs the primary to be reachable.

To let another host connect to a slave, publish its PostgreSQL port on the slave host's LAN address. For example, reserve port 15442 for a replica and use `--publish-port 15442 --bind-address 192.0.2.20`. Restrict access with the host firewall.

For a primary reachable by host and port, provide a protected environment file with `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `FOD_REPLICATION_USER`, and `FOD_REPLICATION_PASSWORD`. Use the port published by the primary:

```bash
sudo chmod 0600 /root/fod-primary.env
sudo ./fod.install install pg --mode slave --target /opt/fod-pg-remote-slave \
  --network fod-pg-remote-slave-net \
  --primary-host db.example.net --primary-port 5432 \
  --replication-env-file /root/fod-primary.env --apply --start
```

That host must already be configured for PostgreSQL 18 physical streaming replication with the supplied replication account and permissions. The slave must be able to reach it from its Docker network. This command does not change a remote primary. Replication is asynchronous; there is no automatic failover or promotion. A slave is not a second writable master.

#### Example: host A master and host B slave

The following LAN example uses `192.0.2.10` for host A and
`192.0.2.20` for host B. Replace these addresses and the SSH user for your
network. The PostgreSQL ports are bound to those host addresses, not to every
interface.

On host A, create the master and publish its port for host B:

```bash
sudo ./fod.install install pg --mode master --target /opt/fod-pg \
  --publish-port 15432 --bind-address 192.0.2.10 --apply --start
```

Send the selected credentials to host B over SSH. The remote file is created
with mode 0600 and contains only the database and replication credentials:

```bash
sudo grep -E '^(POSTGRES_DB|POSTGRES_USER|POSTGRES_PASSWORD|FOD_REPLICATION_USER|FOD_REPLICATION_PASSWORD)=' /opt/fod-pg/.env \
  | ssh operator@192.0.2.20 'umask 077; set -C; cat > /home/operator/fod-primary.env'
```

On host B, install a separately named slave and publish it for other PostgreSQL
clients. The explicit container name can also be used as the local credential
source for FOD clients on this host:

```bash
sudo ./fod.install install pg --mode slave --target /opt/fod-pg-slave-b \
  --pg-container fod-pg-slave-b --network fod-pg-b \
  --primary-host 192.0.2.10 --primary-port 15432 \
  --replication-env-file /home/operator/fod-primary.env \
  --publish-port 15442 --bind-address 192.0.2.20 --apply --start
```

Initialize the FOD schema once on host A. The schema changes then stream to the
slave:

```bash
sudo ./fod.install init pg --target /opt/fod-pg \
  --pg-container fod-pg-primary-1 --network fod-pg-network
```

FOD clients on host B connect over the LAN to the writable master. The local
slave container supplies matching credentials and the PostgreSQL client for
the installer's remote schema check. Both the local container and the client
network must reach host A:

```bash
sudo ./fod.install install client --target /opt/fod-client-rw-b \
  --mode readwrite --pg-container fod-pg-slave-b \
  --pg-host 192.0.2.10 --pg-port 15432 --network fod-pg-b \
  --apply --start

sudo ./fod.install install client --target /opt/fod-client-ro-b \
  --mode readonly --pg-container fod-pg-slave-b \
  --pg-host 192.0.2.10 --pg-port 15432 --network fod-pg-b \
  --apply --start
```

Use `sudo ./fod.install status --target ...` to get each client's mount path.
Write a test file under the RW mount, read it under the RO mount, then try a
write under the RO mount as root; the last operation should fail with
`EROFS`. Both FOD clients use the master because FOD must update client and
open-file leases even in FOD `readonly` mode. The host B PostgreSQL slave is
available at `192.0.2.20:15442` for read-only SQL clients, but a FOD client
cannot mount directly from that physical standby.

### Initialize the FOD schema

After PostgreSQL reports readiness, initialize the new, empty database once.
The first command below is optional. The second writes the schema immediately.

```bash
sudo ./fod.install init pg --dry-run
sudo ./fod.install init pg
```

Use the same `--target`, `--pg-container`, `--network`, `--pg-database` and
`--pg-user` values as in `install pg` if you changed any defaults. This
command requires a healthy local container managed by this installer.
It checks for 32 KiB PostgreSQL pages and runs
`mkfs.fod init --block-size 32768 --schema-admin-password ...` in
`ghcr.io/stachwk/fod-client@sha256:328fafa639fbf23e887722ebce85fc9941ea2910cf969ae46b00fbd6a4c94f59`
for version 3.5.28. It skips an existing schema 44 with no upgrade in
progress and refuses to migrate other schemas.

The two-host stabilization test initialized an empty dedicated database
using that image. The resulting schema reported `44 / 3.5.28 / false`.
The pinned 3.5.28 client connected to PostgreSQL, then failed to mount
because `fod.client_sessions.request_token` was absent. For this test,
check the fresh schema on the PostgreSQL host before attempting a mount.

```bash
docker exec -i fod-stab-min-pg18 sh -c 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d foddbname_stab_min' <<'SQL'
BEGIN READ ONLY;
SELECT schema_number, minimum_client_version, upgrade_in_progress FROM fod.schema_version;
SELECT EXISTS (
  SELECT 1 FROM information_schema.columns
  WHERE table_schema = 'fod' AND table_name = 'client_sessions'
    AND column_name = 'request_token'
) AS has_request_token;
COMMIT;
SQL
```


Back up `/opt/fod-pg/schema-admin.password` securely. This file is created
with mode 0600 under the PostgreSQL target. It is separate from the
PostgreSQL password in `.env`. The current mkfs tool takes the schema
password as a process argument inside the temporary container. Run on a
trusted host. If initialization fails, inspect the database and keep the
secret. The installer will not overwrite it on retry.

After `INIT: PASS`, install the client using a separate target.

```bash
sudo ./fod.install install client --apply --start --target /opt/fod-client-readwrite-1
```

### Recover a failed first start

If a new container repeatedly reports permission denied while creating
`/var/lib/postgresql/18/`, inspect its logs and confirm that this is the
new, uninitialized deployment. For the default container, run

```bash
sudo docker stop fod-pg-primary-1 &&
sudo ./fod.install install pg --apply --start --repair-permissions
```

For custom deployments, use the original container name and installation
options. Repair requires an exited container with matching settings. The
pinned image runs a temporary helper without networking to set ownership
to its own postgres account and mode 0700 on the data directory and any
empty `18` and `18/docker` directories. Files, symlinks or other directories
block repair. Keep existing data intact and investigate any refusal.
The helper leaves the credentials and parent directory under root ownership.

## Status and removal

If the client installation directory has disappeared and systemd still has
both FOD units, inspect the proposed cleanup first. Use the original target.

```bash
sudo ./fod.install uninstall client --target /opt/fod --orphaned-units --dry-run
sudo ./fod.install uninstall client --target /opt/fod --orphaned-units --apply
```

This mode requires an inactive or failed Compose unit, no container belonging
to the target, no FOD container with unknown ownership, and no active or
ambiguous mount at the recorded path. Containers clearly belonging to another
installation do not block cleanup. It backs up the unit files, disables them and removes
them from systemd. It preserves bind mounts, containers and database files.
If the installation directory is temporarily unavailable, restore access
to it before deciding whether the units are obsolete.

Client status and uninstall require a managed client deployment. Start with a dry run to confirm the selected target and session.

```bash
sudo ./fod.install status --target /opt/fod-client-readwrite-01
sudo ./fod.install uninstall client --target /opt/fod-client-readwrite-01 --dry-run
sudo ./fod.install uninstall client --target /opt/fod-client-readwrite-01 --stop --apply
```

`--stop` requests a graceful SIGTERM before removing the client container and FOD systemd units. Configuration, the base bind mount, and PostgreSQL are preserved.

PostgreSQL removal applies only to a stopped container created by `install pg` whose image and bind-mounted data directory match that installation. It removes the container and preserves the data directory and network.

```bash
sudo ./fod.install uninstall pg --target /opt/fod-pg --dry-run
sudo ./fod.install uninstall pg --target /opt/fod-pg --apply
```

## Verification

The standalone regression test uses mocked Docker, PostgreSQL, and systemd commands, synthetic mountinfo, and temporary files. It covers client plans for both bundled versions, database-specific and path-specific mount identities, explicit mount collisions, in-place preservation, remote PostgreSQL planning, invalid or modified templates, the Compose FUSE healthcheck type/source, fail-closed handling of ambiguous mounts, client removal and graceful-stop decisions, PostgreSQL network/container checks, and preservation of PostgreSQL data on removal. Running it as root also exercises the mocked apply/start branches. It does not contact a real database or Docker daemon, mount FUSE, or modify a host deployment; those behaviors require separate isolated integration testing.

```bash
bash -n fod.install
bash -n tests/test_fod_install.sh
bash tests/test_fod_install.sh
sudo bash tests/test_fod_install.sh
```

See the [public FOD documentation](https://github.com/stachwk/fod-doc) for FOD configuration and deployment guidance.

## License

This repository is licensed under the Business Source License 1.1. Personal, educational, research, and non-commercial use is allowed. Commercial deployment and other restricted uses require a separate written agreement. Read [`LICENSE`](LICENSE) and [`LICENSE-COMMERCIAL`](LICENSE-COMMERCIAL) before using or redistributing the installer.
