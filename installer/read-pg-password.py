"""Odczytaj jedno haslo z chronionego pliku tekstowego."""

import os
import stat
import sys
from contextlib import ExitStack


def read_password(path):
    parts = path.split("/")
    if parts[0] or len(parts) < 2 or any(p in ("", ".", "..") for p in parts[1:]):
        raise ValueError
    with ExitStack() as stack:
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
        directory = os.open("/", flags)
        stack.callback(os.close, directory)
        for part in parts[1:-1]:
            directory = os.open(part, flags, dir_fd=directory)
            stack.callback(os.close, directory)
            metadata = os.fstat(directory)
            trusted = metadata.st_uid in (0, os.geteuid())
            sticky_root = metadata.st_uid == 0 and metadata.st_mode & stat.S_ISVTX
            if not trusted or (metadata.st_mode & 0o022 and not sticky_root):
                raise ValueError
        fd = os.open(parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        with os.fdopen(fd, "rb") as source:
            metadata = os.fstat(source.fileno())
            if (not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.geteuid()
                    or stat.S_IMODE(metadata.st_mode) != 0o600):
                raise ValueError
            password = source.read(4098).removesuffix(b"\n")
    # FOD 3.5 buduje parametry libpq z niecytowanym haslem.
    if (not 0 < len(password) <= 4096 or password.startswith(b"'")
            or b"\\" in password or any(byte <= 32 or byte == 127 for byte in password)):
        raise ValueError
    password.decode("utf-8")
    return password


try:
    sys.stdout.buffer.write(read_password(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
