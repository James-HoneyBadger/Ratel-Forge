"""Distribution adapters: how a family installs packages."""

from __future__ import annotations

from .base import PackageManagerAdapter, get_adapter, supported_adapters

__all__ = ["PackageManagerAdapter", "get_adapter", "supported_adapters"]
