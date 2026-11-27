"""Ratel Forge planning core.

This package is the Phase II vertical slice: inventory, profile resolution,
capability resolution, plan generation, and controlled execution. It is
deliberately independent of the Bash provisioners and reads the repository's
catalog and profile data rather than duplicating package knowledge.
"""

from __future__ import annotations

__all__ = ["__version__"]

__version__ = "0.1.0"
