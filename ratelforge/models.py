"""Typed domain models for inventory, planning, and execution."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from typing import Any, Iterable, Mapping, Sequence

SCHEMA_VERSION = 1

SUPPORTED_FAMILIES = (
    "arch",
    "debian",
    "fedora",
    "gentoo",
    "opensuse",
    "slackware",
    "void",
)

# Action kinds are explicit so output never claims success for work that did
# not happen.
ACTION_SYNC = "sync"
ACTION_INSTALL = "install"
ACTION_SATISFIED = "satisfied"
ACTION_UNAVAILABLE = "unavailable"
ACTION_PLANNED = "planned"
ACTION_EXECUTED = "executed"
ACTION_FAILED = "failed"
ACTION_SKIPPED = "skipped"
ACTION_BLOCKED = "blocked"


@dataclass(frozen=True)
class PackageRef:
    """One concrete package name for one distribution family."""

    name: str
    source: str = "repo"
    options: tuple[str, ...] = ()


@dataclass(frozen=True)
class Capability:
    """A logical tool or tool group, mapped per distribution family."""

    id: str
    title: str
    packages: Mapping[str, tuple[PackageRef, ...]]
    description: str = ""
    consequence: str = ""
    requires_authorization: bool = False

    def for_family(self, family: str | None) -> tuple[PackageRef, ...]:
        if not family:
            return ()
        return tuple(self.packages.get(family, ()))


@dataclass(frozen=True)
class Profile:
    """A composable set of capabilities."""

    id: str
    title: str
    description: str
    capabilities: tuple[str, ...]
    requires: tuple[str, ...] = ()


@dataclass(frozen=True)
class Inventory:
    """Observed state of the machine being described."""

    distro_id: str
    distro_like: tuple[str, ...]
    family: str | None
    version: str
    architecture: str
    package_manager: str | None
    installed: Mapping[str, str]
    os_release: str
    inventory_ok: bool = True
    inventory_reason: str = ""

    def is_installed(self, name: str, source: str = "repo") -> bool:
        # Installed-package collectors currently observe only the native manager.
        return source == "repo" and name in self.installed

    def to_dict(self) -> dict[str, Any]:
        return {
            "schema": SCHEMA_VERSION,
            "distro_id": self.distro_id,
            "distro_like": list(self.distro_like),
            "family": self.family,
            "version": self.version,
            "architecture": self.architecture,
            "package_manager": self.package_manager,
            "installed_count": len(self.installed),
            "inventory_ok": self.inventory_ok,
            "inventory_reason": self.inventory_reason,
            "os_release": self.os_release,
        }


@dataclass(frozen=True)
class PlanAction:
    """A single unit of planned work."""

    capability: str
    title: str
    kind: str
    packages: tuple[str, ...] = ()
    commands: tuple[tuple[str, ...], ...] = ()
    requires_root: bool = False
    requires_authorization: bool = False
    reason: str = ""
    depends_on: tuple[str, ...] = ()

    def to_dict(self) -> dict[str, Any]:
        return {
            "capability": self.capability,
            "title": self.title,
            "kind": self.kind,
            "depends_on": list(self.depends_on),
            "packages": list(self.packages),
            "commands": [list(command) for command in self.commands],
            "requires_root": self.requires_root,
            "requires_authorization": self.requires_authorization,
            "reason": self.reason,
        }


@dataclass(frozen=True)
class Plan:
    """An immutable provisioning plan with a content-derived identity."""

    profile_ids: tuple[str, ...]
    distro_family: str | None
    distro_label: str
    actions: tuple[PlanAction, ...]
    advisories: tuple[str, ...]
    created_at: str
    plan_id: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "schema": SCHEMA_VERSION,
            "plan_id": self.plan_id,
            "created_at": self.created_at,
            "profiles": list(self.profile_ids),
            "distro_family": self.distro_family,
            "distro_label": self.distro_label,
            "actions": [action.to_dict() for action in self.actions],
            "advisories": list(self.advisories),
        }


def compute_plan_id(
    profile_ids: Sequence[str],
    distro_family: str | None,
    actions: Iterable[PlanAction],
    advisories: Iterable[str],
) -> str:
    """Derive a stable identity from the plan's content.

    Timestamps and machine-specific paths are excluded so identical plans get
    identical identifiers, which is what resume and drift comparison need.
    """

    payload = {
        "schema": SCHEMA_VERSION,
        "profiles": sorted(profile_ids),
        "distro_family": distro_family,
        "actions": [action.to_dict() for action in actions],
        "advisories": sorted(advisories),
    }
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


@dataclass(frozen=True)
class OperationRecord:
    """What actually happened for one planned action."""

    capability: str
    kind: str
    detail: str = ""
    commands: tuple[tuple[str, ...], ...] = ()
    returncode: int = 0

    def to_dict(self) -> dict[str, Any]:
        return {
            "capability": self.capability,
            "kind": self.kind,
            "detail": self.detail,
            "commands": [list(command) for command in self.commands],
            "returncode": self.returncode,
        }


@dataclass
class ExecutionReport:
    """Result of executing (or simulating) a plan."""

    plan_id: str
    dry_run: bool
    started_at: str
    records: list[OperationRecord] = field(default_factory=list)

    @property
    def failures(self) -> list[OperationRecord]:
        return [record for record in self.records if record.kind == ACTION_FAILED]

    @property
    def blocked(self) -> list[OperationRecord]:
        return [
            record
            for record in self.records
            if record.kind in (ACTION_BLOCKED, ACTION_UNAVAILABLE)
        ]

    @property
    def ok(self) -> bool:
        # Work that was skipped because this host cannot do it, or because the
        # user did not authorize it, is not success.
        return not self.failures and not self.blocked

    def to_dict(self) -> dict[str, Any]:
        return {
            "schema": SCHEMA_VERSION,
            "plan_id": self.plan_id,
            "dry_run": self.dry_run,
            "started_at": self.started_at,
            "ok": self.ok,
            "records": [record.to_dict() for record in self.records],
        }
