"""Exceptions raised by the Ratel Forge planning core."""

from __future__ import annotations


class RatelForgeError(Exception):
    """Base class for expected, user-facing failures."""


class DataError(RatelForgeError):
    """Bundled catalog or profile data is missing or malformed."""


class ProfileError(RatelForgeError):
    """A requested profile cannot be resolved."""


class AdapterError(RatelForgeError):
    """No usable distribution adapter exists for this system."""


class ExecutionError(RatelForgeError):
    """An approved action failed while executing."""
