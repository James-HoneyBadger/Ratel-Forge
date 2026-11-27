"""Adapter contract shared by every distribution family."""

from __future__ import annotations

import shutil
import subprocess
from abc import ABC, abstractmethod
from typing import Callable, Iterable, Sequence

from ..models import PackageRef

# A runner takes an argv list and returns (returncode, stdout). It exists so
# tests can exercise availability checks without touching the network.
Runner = Callable[[Sequence[str]], "tuple[int, str]"]


def subprocess_runner(argv: Sequence[str]) -> tuple[int, str]:
    try:
        completed = subprocess.run(
            list(argv),
            capture_output=True,
            text=True,
            check=False,
            timeout=60,
        )
    except (OSError, subprocess.SubprocessError):
        return 1, ""
    return completed.returncode, completed.stdout


class PackageManagerAdapter(ABC):
    """Translate logical package requests into a family's commands."""

    family: str = ""
    manager: str = ""
    #: Native package source handled by ``install_commands``.
    native_source: str = "repo"

    def __init__(self, runner: Runner | None = None) -> None:
        self._runner = runner or subprocess_runner

    @abstractmethod
    def _native_install(self, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        """Return the commands that install native packages."""

    def install_commands(self, packages: Sequence[PackageRef]) -> tuple[tuple[str, ...], ...]:
        """Build the commands needed to install ``packages``.

        Packages from other sources (snap/flatpak) are grouped separately so a
        single capability can mix them without mixing package managers.
        """

        native = [ref.name for ref in packages if ref.source == self.native_source]
        commands: list[tuple[str, ...]] = []
        if native:
            commands.extend(self._native_install(native))

        for source in sorted({ref.source for ref in packages} - {self.native_source}):
            names = [ref.name for ref in packages if ref.source == source]
            commands.extend(self._foreign_install(source, names))
        return tuple(commands)

    def _foreign_install(self, source: str, names: Sequence[str]) -> tuple[tuple[str, ...], ...]:
        return ()

    def sync_commands(self) -> tuple[tuple[str, ...], ...]:
        """Commands that refresh repository metadata before installing.

        Empty when the manager needs no explicit refresh.
        """

        return ()

    def available_packages(self, names: Iterable[str]) -> frozenset[str] | None:
        """Return the subset available from the configured repositories.

        ``None`` means availability could not be determined (for example on a
        development host), which callers must report as unknown rather than as
        available.
        """

        return None

    def manager_present(self) -> bool:
        return bool(self.manager) and shutil.which(self.manager) is not None

    def _query_available(self, command: Sequence[str], names: Iterable[str]) -> frozenset[str] | None:
        names = list(names)
        returncode, stdout = self._runner(command)
        if returncode != 0:
            return None
        # An empty catalog means the repository metadata was never fetched, not
        # that nothing exists. Reporting it as "nothing available" would hide a
        # missing `apt-get update` behind a plausible-looking plan.
        available = set(stdout.split())
        if not available:
            return None
        return frozenset(name for name in names if name in available)


def get_adapter(family: str | None, runner: Runner | None = None) -> PackageManagerAdapter | None:
    """Return the adapter for ``family``, or ``None`` when unsupported."""

    if not family:
        return None

    # Imported lazily to keep the registry a single, obvious switch.
    from .arch import ArchAdapter
    from .debian import DebianAdapter
    from .fedora import FedoraAdapter
    from .gentoo import GentooAdapter
    from .opensuse import OpenSUSEAdapter
    from .slackware import SlackwareAdapter
    from .void import VoidAdapter

    adapters = {
        "arch": ArchAdapter,
        "debian": DebianAdapter,
        "fedora": FedoraAdapter,
        "gentoo": GentooAdapter,
        "opensuse": OpenSUSEAdapter,
        "slackware": SlackwareAdapter,
        "void": VoidAdapter,
    }
    adapter_class = adapters.get(family)
    return adapter_class(runner) if adapter_class else None


def supported_adapters() -> tuple[str, ...]:
    return ("arch", "debian", "fedora", "gentoo", "opensuse", "slackware", "void")
