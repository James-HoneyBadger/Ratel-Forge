"""Shared fixtures for the planning-core tests."""

from __future__ import annotations

import itertools
import tempfile
from pathlib import Path

from ratelforge.adapters.debian import DebianAdapter
from ratelforge.models import Inventory


_TMP = tempfile.TemporaryDirectory(prefix="rf-apt-lists-")
_COUNTER = itertools.count()


def _lists_dir(has_metadata: bool) -> Path:
    """A stand-in apt lists directory, so metadata detection is explicit."""

    directory = Path(_TMP.name) / f"lists-{next(_COUNTER)}"
    directory.mkdir(parents=True, exist_ok=True)
    if has_metadata:
        (directory / "deb.debian.org_debian_dists_bookworm_main_binary-amd64_Packages").write_text("")
    return directory


def debian_adapter(available=None):
    """A Debian adapter with a deterministic repository probe.

    ``available=None`` means "metadata not downloaded", which is what a fresh
    container reports; a set means those names exist in the archive.
    """

    def runner(argv):
        if available is None:
            return 1, ""
        if argv[0] == "apt-cache":
            return 0, "\n".join(sorted(available))
        return 1, ""

    return DebianAdapter(runner, lists_dir=str(_lists_dir(has_metadata=available is not None)))


def inventory(family="debian", installed=()):
    return Inventory(
        distro_id=family or "",
        distro_like=(),
        family=family,
        version="12",
        architecture="x86_64",
        package_manager="apt-get" if family == "debian" else None,
        installed={name: "1.0" for name in installed},
        os_release="synthetic",
    )
