# 0001: First light

- Status: accepted as direction on 2026-12-12. See [STATUS](../STATUS.md) for implementation and verification.
- Scope: project shape for the first runnable milestone and the constraints that outlive it.
- Related: [MIGRATION](../MIGRATION.md) for legacy parity, test dispositions and carried risks R1-R5.

## Context

A private macOS dashboard for markets, news and tasks has real use, a working SwiftPM build and a broad test suite. A pre-open-source review dated 2026-12-12 advised against publishing its current snapshot. The reasons were concrete: a default feed source ran a machine-specific shell command, model credentials were picked up from the environment and keychain with cross-vendor fallback, prompts and raw model output were written to disk, history contained a machine path, there was no licence, and five reliability risks (R1-R5) were open. The name also collides with existing projects.

Cleaning that codebase in place means every default, fixture and history entry has to be proven safe. Starting clean inverts the burden: nothing enters without review.

## Decision

"First light" is one path from data to screen: deterministic synthetic instruments, then price, day change, year-to-date change, market value and gain, shown in a native card, in two languages. Percentages are in percentage points. All amounts are USD.

1. **Separate identity.** New name, bundle identifier, executable, install location, preferences domain, data directory, keychain service and build counter.
   Why: the legacy app must keep working, and its build script stops processes by name and replaces the installed app. Shared identifiers would let either app damage the other's state.
   Limit: identity does not isolate shared system data such as reminders, or keychain items addressed by service name. Those need "no code path" rules.

2. **No implicit import.** Sidegleam never reads legacy config, caches, preferences, keychain items, environment keys or CLIs on its own initiative, and does not probe for them.
   Why: legacy data includes holdings, shell commands, credentials and raw model logs. Silent reuse is how a private default reaches a public build.
   Later: an explicit, one-way, previewed import that excludes commands, credentials and logs by default.

3. **Network and AI are opt-in, per provider.** No provider is active by default. Fallback from one model vendor to another is its own choice. A key in the environment is not consent.
   Why: in the legacy app a request and its cost could follow from ambient state, and a local CLI does not keep inference local.

4. **Offline-first Demo.** Demo uses fixtures only: no network, subprocess, credential access, permission prompt or real reminders.
   Why: a stranger can judge the app before trusting it with anything, screenshots never contain real portfolios, and tests are deterministic.
   Limit: this holds by absence only while no provider code exists. See risk 1.

5. **One SwiftPM executable target and one test target, no external dependencies.**
   Why: the legacy project shows this shape is workable, including testing an executable target. It keeps the contributor path to "clone, build, test" and avoids fixing abstractions before one end-to-end path has been validated.
   Cost: no module boundary. The compiler cannot prove that domain code is free of networking or UI imports.
   Revisit when: the first network provider is added, or pure domain code needs a second consumer. A dependency-free domain library target is the likely next step.

6. **English default, Simplified Chinese maintained alongside.**
   Why: the intended users include Chinese-language readers, and the default language of open-source collaboration is English. Building both from the first view is cheaper than retrofitting: the legacy UI is hardcoded Chinese throughout.
   Cost: every layout is checked in both locales and both reference sizes. Tests must not depend on localized strings unless the locale is pinned.

7. **Apache-2.0.**
   Why: permissive enough for personal adoption and derivative work, with an explicit patent grant and stated terms for contributions.
   Cost: longer than MIT, redistributors must keep notices, and it is not compatible with GPLv2-only code.
   Limit: it covers this repository's code and original assets. It grants nothing for market data, news content, research text, model output or the project name. The legacy review left the choice to the rights holder and leaned toward MIT for simplicity. This is the maintainer's decision and not a legal opinion. Code ported from the legacy app must belong to the same rights holder.

## Consequences

- The first milestone is small and has few ways to leak. It is also far from feature parity: feeds, earnings, alerts, reminders, briefings and live quotes are all deferred.
- R1-R5 are not fixed by this decision. Each must be written as a failing test before its feature is ported.
- Legacy tests are a specification to re-derive from, not a suite to copy. Passing legacy results say nothing about Sidegleam.
- Two apps coexist for an unknown period. Parity notes need upkeep or they will mislead.

## Risks and open questions at decision time

1. **Demo isolation is unenforced by structure.** Add a forbidden-import check and, before the first provider lands, a zero-request, zero-subprocess, zero-prompt test for Demo.
2. **Contract ambiguity.** Whether `cost` is per share or total, how negative or zero `shares` behave, and the results for empty `prices`, non-positive `previousClose` and missing `yearBase` are not stated in the shared contract. The legacy app uses per-share cost and signed shares.
3. **Unit change.** Legacy year-to-date values are fractions. Sidegleam uses percentage points.
4. **Demo symbols.** Real tickers with invented prices can be read as real quotes in screenshots. Prefer invented symbols or a visible "simulated" label.
5. **Localization mechanics in SwiftPM.** Localized resources need a default localization and declared resources in the manifest. When this was written the manifest declared neither. Whether the chosen string format builds from the command line should be verified before relying on it.
6. **Preferences domain may differ** between an unbundled run and the packaged app. Unverified.
7. **Published identifiers.** The bundle identifier and the name become public and hard to change. Trademark and naming checks were preliminary only.

## Not verified

This is a design-time snapshot. The implementation defines signed shares and per-share costs, uses inline bilingual strings and labels the fictional data. Statements about the legacy app come from reading its source, tests and the 2026-12-12 review. Only R1 was reproduced there, in a temporary copy. No external service or licence text was consulted while writing this.
