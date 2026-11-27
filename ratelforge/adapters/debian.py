"""Debian and Ubuntu adapter (apt, with snap as a secondary source)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class DebianAdapter(PackageManagerAdapter):
    family = "debian"
    manager = "apt-get"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("apt-get", "install", "-y", "--no-install-recommends", *names),)

    def _foreign_install(self, source: str, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        if source == "snap":
            return tuple(("snap", "install", name) for name in names)
        return ()

    def available_packages(self, names):
        names = list(names)
        return self._query_available(("apt-cache", "pkgnames"), names)
