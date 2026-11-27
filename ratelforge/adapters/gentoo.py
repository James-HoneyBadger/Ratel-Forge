"""Gentoo adapter (emerge)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class GentooAdapter(PackageManagerAdapter):
    family = "gentoo"
    manager = "emerge"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("emerge", "--ask=n", *names),)
