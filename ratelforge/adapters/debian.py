"""Debian and Ubuntu adapter (apt, with snap as a secondary source)."""

from __future__ import annotations

from pathlib import Path
from typing import Sequence

from .base import PackageManagerAdapter, Runner


class DebianAdapter(PackageManagerAdapter):
    family = "debian"
    manager = "apt-get"

    def __init__(self, runner: Runner | None = None, lists_dir: str = "/var/lib/apt/lists") -> None:
        super().__init__(runner)
        self._lists_dir = Path(lists_dir)

    def sync_commands(self) -> tuple[tuple[str, ...], ...]:
        return (("apt-get", "update"),)

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("apt-get", "install", "-y", "--no-install-recommends", *names),)

    def _foreign_install(self, source: str, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        if source == "snap":
            return tuple(("snap", "install", name) for name in names)
        return ()

    def _metadata_present(self) -> bool | None:
        """Whether fetched repository indexes exist.

        ``apt-cache pkgnames`` still lists dpkg-known packages when the lists
        are empty, so its output cannot distinguish "not in the archive" from
        "never downloaded the archive". Only the presence of index files can.
        """

        try:
            entries = list(self._lists_dir.iterdir())
        except OSError:
            return None
        return any("_Packages" in entry.name for entry in entries)

    def available_packages(self, names):
        names = list(names)
        if self._metadata_present() is not True:
            return None
        return self._query_available(("apt-cache", "pkgnames"), names)
