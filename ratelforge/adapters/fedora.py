"""Fedora and RHEL-family adapter (dnf)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class FedoraAdapter(PackageManagerAdapter):
    family = "fedora"
    manager = "dnf"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("dnf", "install", "-y", *names),)
