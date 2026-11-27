"""Plan generation: turn a profile selection into explicit, reviewable work."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Iterable, Mapping, Sequence

from .adapters import PackageManagerAdapter, get_adapter
from .models import (
    ACTION_INSTALL,
    ACTION_SATISFIED,
    ACTION_SYNC,
    ACTION_UNAVAILABLE,
    Capability,
    Inventory,
    PackageRef,
    Plan,
    PlanAction,
    Profile,
    compute_plan_id,
)


@dataclass(frozen=True)
class PlanOptions:
    """Explicit authorizations and exclusions supplied by the user."""

    allow_authorization: frozenset[str] = frozenset()
    skip_capabilities: frozenset[str] = frozenset()


def _now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def build_plan(
    inventory: Inventory,
    profiles: Sequence[Profile],
    catalog: Mapping[str, Capability],
    *,
    adapter: PackageManagerAdapter | None = None,
    options: PlanOptions | None = None,
    now: str | None = None,
) -> Plan:
    """Build a plan for ``profiles`` against ``inventory``.

    The plan records already-satisfied, unavailable, and consequential work
    separately; it never assumes a package exists merely because the catalog
    names it.
    """

    options = options or PlanOptions()
    adapter = adapter if adapter is not None else get_adapter(inventory.family)

    if not profiles:
        raise ValueError("At least one profile is required to build a plan")

    actions: list[PlanAction] = []
    advisories: list[str] = []
    planned: set[tuple[str, str]] = set()
    seen_capabilities: set[str] = set()

    for profile in profiles:
        for capability_id in profile.capabilities:
            if capability_id in seen_capabilities:
                continue
            seen_capabilities.add(capability_id)

            capability = catalog[capability_id]
            if capability_id in options.skip_capabilities:
                advisories.append(f"{capability_id}: skipped by request")
                continue

            refs = capability.for_family(inventory.family)
            if not refs:
                family = inventory.family or "unknown"
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_UNAVAILABLE,
                        reason=f"no package mapping for the {family} family",
                    )
                )
                continue

            if adapter is None:
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_UNAVAILABLE,
                        reason="no distribution adapter is available",
                    )
                )
                continue

            refs = _filter_available(capability, refs, adapter, advisories)
            if not refs:
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_UNAVAILABLE,
                        reason="no requested package is available from configured repositories",
                    )
                )
                continue

            missing = [ref for ref in refs if not inventory.is_installed(ref.name)]
            fresh: list[PackageRef] = []
            for ref in missing:
                key = (ref.source, ref.name)
                if key in planned:
                    continue
                planned.add(key)
                fresh.append(ref)

            if not fresh:
                actions.append(
                    PlanAction(
                        capability=capability.id,
                        title=capability.title,
                        kind=ACTION_SATISFIED,
                        packages=tuple(ref.name for ref in refs),
                        reason="already installed",
                    )
                )
                continue

            if capability.requires_authorization and capability.id not in options.allow_authorization:
                advisories.append(
                    f"{capability.id}: requires separate authorization "
                    f"(--allow-authorization {capability.id})"
                )

            actions.append(
                PlanAction(
                    capability=capability.id,
                    title=capability.title,
                    kind=ACTION_INSTALL,
                    packages=tuple(ref.name for ref in fresh),
                    commands=adapter.install_commands(fresh),
                    requires_root=True,
                    requires_authorization=capability.requires_authorization,
                    reason=capability.consequence,
                )
            )

    # Repository metadata may be stale or absent (a fresh container has no
    # package lists at all). Refresh it once, immediately before the first
    # install, and never when nothing needs installing.
    if adapter is not None and any(action.kind == ACTION_INSTALL for action in actions):
        sync = adapter.sync_commands()
        if sync:
            actions.insert(
                0,
                PlanAction(
                    capability=f"{adapter.family}.sync",
                    title="Refresh package metadata",
                    kind=ACTION_SYNC,
                    commands=sync,
                    requires_root=True,
                    reason="make repository metadata current before installing",
                ),
            )

    profile_ids = tuple(profile.id for profile in profiles)
    plan_id = compute_plan_id(profile_ids, inventory.family, actions, advisories)
    return Plan(
        profile_ids=profile_ids,
        distro_family=inventory.family,
        distro_label=_distro_label(inventory),
        actions=tuple(actions),
        advisories=tuple(advisories),
        created_at=now or _now(),
        plan_id=plan_id,
    )


def _filter_available(
    capability: Capability,
    refs: Iterable[PackageRef],
    adapter: PackageManagerAdapter,
    advisories: list[str],
) -> list[PackageRef]:
    """Keep only packages the adapter can actually obtain.

    ``None`` from the adapter means availability is unknown, in which case the
    packages are kept and the plan stays honest about not having verified them.
    """

    refs = list(refs)
    available = adapter.available_packages([ref.name for ref in refs])
    if available is None:
        advisories.append(
            f"{capability.id}: package availability could not be verified on this host"
        )
        return refs

    kept = [ref for ref in refs if ref.name in available]
    missing = [ref.name for ref in refs if ref.name not in available]
    if missing:
        advisories.append(
            f"{capability.id}: not available from configured repositories: {', '.join(missing)}"
        )
    return kept


def _distro_label(inventory: Inventory) -> str:
    if inventory.distro_id:
        return f"{inventory.distro_id} {inventory.version}".strip()
    return "unknown"
