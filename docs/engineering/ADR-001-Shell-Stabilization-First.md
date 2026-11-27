# ADR-001: Stabilize Shell Implementation Before Replacement

## Status

Accepted

## Context

Ratel Forge has a working but safety-sensitive Bash implementation across seven distribution families. Replacing it immediately would risk discarding useful distribution knowledge and would make the modernization difficult to verify incrementally.

## Decision

Preserve the Bash implementation while completing Phase I safety work, and introduce a separately tested architecture only as a vertical slice. The replacement path must demonstrate inventory, profile resolution, planning, execution, verification, and operation recording before it displaces the existing implementation.

## Consequences

- Existing functionality remains available during the transition.
- Safety fixes are delivered without waiting for a full rewrite.
- A future engine can be adopted one distribution and lifecycle slice at a time.
