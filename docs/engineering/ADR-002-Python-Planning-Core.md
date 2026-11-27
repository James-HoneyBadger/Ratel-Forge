# ADR-002: A Separate, Testable Python Planning Core

## Status

Accepted (vertical slice started)

## Context

The Bash installer performs discovery, planning, and execution in one pass.
That makes previews approximate, resumes coarse, and safety fixes expensive to
verify. The directive requires a real planning engine, typed domain models, and
distribution adapters, but replacing working provisioning code in one step
would put the useful distribution knowledge at risk.

## Decision

Build `ratelforge/` as a dependency-free Python package that:

- reads inventory without modifying the system;
- resolves composable profiles into an explicit action list;
- gives each plan a content-derived identity;
- executes only after explicit authorization, with dry-run as the default;
- is covered by unit tests that run on macOS and on Linux CI for Python 3.9
  and 3.13.

The Bash installer stays the supported provisioning path until the Python core
has been exercised on disposable Linux machines and can match it.

## Consequences

- Safety properties (authorization, dry run, honest failure reporting) are
  testable without privileged Linux operations.
- Distribution adapters can be added one family at a time, and a family
  without a mapping reports `unavailable` rather than guessing.
- Until integration work lands, the two implementations coexist; the docs and
  the CLI make the distinction explicit.
