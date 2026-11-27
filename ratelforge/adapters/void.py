"""Void Linux adapter (xbps-install)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class VoidAdapter(PackageManagerAdapter):
    family = "void"
    manager = "xbps-install"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("xbps-install", "-y", *names),)
