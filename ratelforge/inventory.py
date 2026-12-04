"""Read-only system inventory."""

from __future__ import annotations

import os
import platform
import re
import shutil
from pathlib import Path
from typing import Callable, Mapping

from .adapters.base import Runner, subprocess_runner
from .models import Inventory

_OS_RELEASE_KEY = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")

_FAMILY_BY_ID = {
    "arch": "arch",
    "manjaro": "arch",
    "endeavouros": "arch",
    "arcolinux": "arch",
    "artix": "arch",
    "debian": "debian",
    "ubuntu": "debian",
    "linuxmint": "debian",
    "pop": "debian",
    "elementary": "debian",
    "zorin": "debian",
    "kali": "debian",
    "fedora": "fedora",
    "rhel": "fedora",
    "centos": "fedora",
    "almalinux": "fedora",
    "rocky": "fedora",
    "gentoo": "gentoo",
    "funtoo": "gentoo",
    "opensuse-leap": "opensuse",
    "opensuse-tumbleweed": "opensuse",
    "opensuse": "opensuse",
    "sles": "opensuse",
    "sled": "opensuse",
    "void": "void",
    "slackware": "slackware",
    "salix": "slackware",
}

_PACKAGE_MANAGERS = (
    ("pacman", "arch"),
    ("apt-get", "debian"),
    ("dnf", "fedora"),
    ("zypper", "opensuse"),
    ("xbps-install", "void"),
    ("slackpkg", "slackware"),
    ("emerge", "gentoo"),
)


def parse_os_release(text: str) -> dict[str, str]:
    """Parse os-release content without executing it."""

    values: dict[str, str] = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        if not _OS_RELEASE_KEY.match(key):
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        values[key] = value
    return values


def detect_family(
    os_release: Mapping[str, str],
    *,
    which: Callable[[str], str | None] = shutil.which,
    path_exists: Callable[[str], bool] = os.path.exists,
    probe_host: bool = True,
) -> str | None:
    """Map an os-release mapping to a supported family, or ``None``.

    ``probe_host`` allows the fallback probes (package managers and release
    files) that describe the running machine. Callers describing a synthetic
    os-release disable it so an unreadable file never silently reports the
    host's family.
    """

    distro = os_release.get("ID", "").strip().lower()
    if distro in _FAMILY_BY_ID:
        return _FAMILY_BY_ID[distro]
    if distro.startswith("opensuse"):
        return "opensuse"

    id_like = os_release.get("ID_LIKE", "").lower().split()
    for token in id_like:
        if token in _FAMILY_BY_ID:
            return _FAMILY_BY_ID[token]
        if token.startswith("opensuse") or token == "suse":
            return "opensuse"

    if not probe_host:
        return None

    for command, family in _PACKAGE_MANAGERS:
        if which(command):
            return family

    release_files = (
        ("/etc/arch-release", "arch"),
        ("/etc/debian_version", "debian"),
        ("/etc/redhat-release", "fedora"),
        ("/etc/gentoo-release", "gentoo"),
        ("/etc/void-release", "void"),
        ("/etc/slackware-version", "slackware"),
        ("/etc/SuSE-release", "opensuse"),
    )
    for release_file, family in release_files:
        if path_exists(release_file):
            return family
    return None


def _parse_tsv(output: str) -> dict[str, str]:
    installed: dict[str, str] = {}
    for line in output.splitlines():
        parts = line.split("\t")
        if len(parts) >= 2 and parts[0].strip():
            installed[parts[0].strip()] = parts[1].strip()
    return installed


def _installed_debian(runner: Runner) -> tuple[dict[str, str], bool, str]:
    """Read only fully installed dpkg packages.

    ``dpkg-query -W`` also lists residual "config-files" entries left behind by
    a removal; reporting those as installed would make a plan claim a package
    is present when its files are gone. Package names may carry an
    architecture suffix (``libc6:amd64``), so the bare name is recorded too.
    """

    code, output = runner(
        (
            "dpkg-query",
            "-W",
            "-f=${binary:Package}\t${Version}\t${db:Status-Abbrev}\n",
        )
    )
    if code != 0:
        return {}, False, f"dpkg-query exited {code}"
    installed: dict[str, str] = {}
    for line in output.splitlines():
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        name, version, status = parts[0].strip(), parts[1].strip(), parts[2].strip()
        if not name or not status.startswith("ii"):
            continue
        installed[name] = version
        base = name.rsplit(":", 1)[0]
        if base != name:
            installed.setdefault(base, version)
    return installed, True, ""


def _installed_rpm(runner: Runner) -> tuple[dict[str, str], bool, str]:
    code, output = runner(
        ("rpm", "-qa", "--qf", "%{NAME}\t%{VERSION}-%{RELEASE}\n")
    )
    if code != 0:
        return {}, False, f"rpm exited {code}"
    return _parse_tsv(output), True, ""


def _installed_pacman(runner: Runner) -> tuple[dict[str, str], bool, str]:
    code, output = runner(("pacman", "-Q"))
    if code != 0:
        return {}, False, f"pacman exited {code}"
    installed: dict[str, str] = {}
    for line in output.splitlines():
        parts = line.split(maxsplit=1)
        if len(parts) == 2:
            installed[parts[0]] = parts[1]
    return installed, True, ""


def _installed_void(runner: Runner) -> tuple[dict[str, str], bool, str]:
    """Parse ``xbps-query -l``: ``ii <name>-<version>_<rev> <description>``.

    The package and version are one hyphen-separated field, not separate
    columns; the remainder is a free-text description.
    """

    code, output = runner(("xbps-query", "-l"))
    if code != 0:
        return {}, False, f"xbps-query exited {code}"
    installed: dict[str, str] = {}
    for line in output.splitlines():
        parts = line.split(None, 2)
        if len(parts) < 2 or parts[0] != "ii":
            continue
        pkgver = parts[1]
        name, separator, version = pkgver.rpartition("-")
        if not separator or not name:
            continue
        installed[name] = version
    return installed, True, ""


def read_installed(family: str | None, runner: Runner) -> tuple[dict[str, str], bool, str]:
    """Return ``(packages, ok, reason)``.

    ``ok=False`` means the inventory could not be read. Callers must not treat
    that as an empty machine: absence of evidence is not evidence of absence.
    """

    if family == "debian":
        return _installed_debian(runner)
    if family in {"fedora", "opensuse"}:
        return _installed_rpm(runner)
    if family == "arch":
        return _installed_pacman(runner)
    if family == "void":
        return _installed_void(runner)
    if family in {"gentoo", "slackware"}:
        return {}, False, f"package inventory is not implemented for the {family} family"
    return {}, True, ""


def collect(
    os_release_path: str | Path = "/etc/os-release",
    *,
    runner: Runner | None = None,
    architecture: str | None = None,
    which: Callable[[str], str | None] = shutil.which,
    path_exists: Callable[[str], bool] = os.path.exists,
) -> Inventory:
    """Describe the current (or a synthetic) machine.

    Nothing is modified, and an unreadable os-release yields an inventory with
    an unknown family instead of an exception, so ``inspect`` stays usable on
    development hosts.
    """

    runner = runner or subprocess_runner
    path = Path(os_release_path)
    try:
        values = parse_os_release(path.read_text(encoding="utf-8"))
    except OSError:
        values = {}

    family = detect_family(
        values,
        which=which,
        path_exists=path_exists,
        probe_host=str(path) == "/etc/os-release",
    )
    command = next((name for name, fam in _PACKAGE_MANAGERS if fam == family and which(name)), None)
    installed, inventory_ok, inventory_reason = read_installed(family, runner)

    return Inventory(
        distro_id=values.get("ID", ""),
        distro_like=tuple(values.get("ID_LIKE", "").lower().split()),
        family=family,
        version=values.get("VERSION_ID", ""),
        architecture=architecture or platform.machine(),
        package_manager=command,
        installed=installed,
        os_release=str(path),
        inventory_ok=inventory_ok,
        inventory_reason=inventory_reason,
    )
