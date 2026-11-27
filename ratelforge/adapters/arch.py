"""Arch-family adapter (pacman)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class ArchAdapter(PackageManagerAdapter):
    family = "arch"
    manager = "pacman"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("pacman", "-S", "--needed", "--noconfirm", *names),)
