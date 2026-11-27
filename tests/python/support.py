"""Shared fixtures for the planning-core tests."""

from __future__ import annotations

from ratelforge.adapters.debian import DebianAdapter
from ratelforge.models import Inventory


def debian_adapter(available=None):
    """A Debian adapter whose repository probe is deterministic.

    ``available=None`` means "availability unknown", which is what a
    development host without apt reports.
    """

    def runner(argv):
        if available is None:
            return 1, ""
        if argv[0] == "apt-cache":
            return 0, "\n".join(sorted(available))
        return 1, ""

    return DebianAdapter(runner)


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
