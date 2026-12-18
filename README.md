# FOD Install

Public installer for deploying the FOD Docker client and a separate PostgreSQL 18 server.

This repository is independent of the private FOD source repository. The bundled FOD 3.5.28 client template is verified by SHA-256 before use. PostgreSQL installation selects the published PostgreSQL 18.7 image built with 32 KiB pages.

## Download

```bash
curl -fsSLO https://raw.githubusercontent.com/stachwk/fod-install/main/fod.install
curl -fsSLO https://raw.githubusercontent.com/stachwk/fod-install/main/LICENSE
curl -fsSLO https://raw.githubusercontent.com/stachwk/fod-install/main/LICENSE-COMMERCIAL
chmod 0755 fod.install
./fod.install --help
```

Keep the `installer/` directory next to `fod.install` when installing the client. The installer uses only the bundled, hash-verified template. It does not initialize an FOD database schema.

## Choose a component

```bash
sudo ./fod.install install client
sudo ./fod.install install pg
sudo ./fod.install status
```

Commands display a plan by default. Add `--apply` to prepare a client installation or create a PostgreSQL container. Add `--start` to start that component. Existing paths, containers, networks and mounts are checked before changes. PostgreSQL data is kept in the selected installation directory.

See the [public FOD documentation](https://github.com/stachwk/fod-doc) for current deployment guidance and requirements.

## License

See `LICENSE` and `LICENSE-COMMERCIAL`.
