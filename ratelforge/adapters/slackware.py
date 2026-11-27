"""Slackware adapter (slackpkg)."""

from __future__ import annotations

from typing import Sequence

from .base import PackageManagerAdapter


class SlackwareAdapter(PackageManagerAdapter):
    family = "slackware"
    manager = "slackpkg"

    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return (("slackpkg", "install", *names),)
