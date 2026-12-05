"""Post-execution verification: does the system match the profiles?"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Mapping, Sequence

from .adapters import PackageManagerAdapter, get_adapter
from .models import Capability, Inventory, Profile

STATUS_SATISFIED = "satisfied"
STATUS_MISSING = "missing"
STATUS_UNVERIFIABLE = "unverifiable"


@dataclass(frozen=True)
class VerificationResult:
    """Outcome for one capability.

    ``unverifiable`` is distinct from ``missing``: it means the capability has
    no mapping for this family, so absence proves nothing either way.
    """

    capability: str
    title: str
    status: str
    present: tuple[str, ...] = ()
    missing: tuple[str, ...] = ()
    reason: str = ""

    def to_dict(self) -> dict[str, object]:
        return {
            "capability": self.capability,
            "title": self.title,
            "status": self.status,
            "present": list(self.present),
            "missing": list(self.missing),
            "reason": self.reason,
        }


def verify_profiles(
    inventory: Inventory,
    profiles: Sequence[Profile],
    catalog: Mapping[str, Capability],
    *,
    adapter: PackageManagerAdapter | None = None,
) -> tuple[VerificationResult, ...]:
    """Check each profile capability against the installed inventory.

    Only observed state is used: a package counts as present only when the
    inventory lists it. Nothing is installed or changed.
    """

    adapter = adapter if adapter is not None else get_adapter(inventory.family)
    results: list[VerificationResult] = []
    seen: set[str] = set()
    inventory_reason = inventory.inventory_reason or "installed packages could not be read"

    for profile in profiles:
        for capability_id in profile.capabilities:
            if capability_id in seen:
                continue
            seen.add(capability_id)
            capability = catalog[capability_id]
            refs = capability.for_family(inventory.family)

            if not refs:
                family = inventory.family or "unknown"
                results.append(
                    VerificationResult(
                        capability=capability.id,
                        title=capability.title,
                        status=STATUS_UNVERIFIABLE,
                        reason=f"no package mapping for the {family} family",
                    )
                )
                continue

            if not inventory.inventory_ok:
                results.append(
                    VerificationResult(
                        capability=capability.id,
                        title=capability.title,
                        status=STATUS_UNVERIFIABLE,
                        reason=f"inventory unavailable: {inventory_reason}",
                    )
                )
                continue

            native = tuple(ref for ref in refs if ref.source == "repo")
            foreign_sources = sorted({ref.source for ref in refs if ref.source != "repo"})
            present = tuple(ref.name for ref in native if inventory.is_installed(ref.name, ref.source))
            missing = tuple(ref.name for ref in native if not inventory.is_installed(ref.name, ref.source))
            results.append(
                VerificationResult(
                    capability=capability.id,
                    title=capability.title,
                    status=(STATUS_MISSING if missing else
                            STATUS_UNVERIFIABLE if foreign_sources else STATUS_SATISFIED),
                    reason=("installed-package inventory does not cover " + ", ".join(foreign_sources)
                            if foreign_sources else ""),
                    present=present,
                    missing=missing,
                )
            )

    return tuple(results)


def all_satisfied(results: Sequence[VerificationResult]) -> bool:
    """True only when every capability is confirmed satisfied.

    An unverifiable capability is not satisfied: claiming success without
    evidence is exactly what this check exists to prevent.
    """

    return bool(results) and all(result.status == STATUS_SATISFIED for result in results)
