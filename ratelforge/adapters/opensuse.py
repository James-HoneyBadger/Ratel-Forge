"""openSUSE adapter (zypper)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class OpenSUSEAdapter(PackageManagerAdapter):
    family = "opensuse"
    manager = "zypper"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("zypper", "--non-interactive", "install", *names),)
