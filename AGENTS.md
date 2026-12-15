# Sidegleam engineering agreement

- Use English for commits, code, and the default documentation. Keep README.zh-CN.md and the Simplified Chinese UI in sync.
- Preserve the legacy installation. Never share app identifiers, storage, credentials or install scripts with the predecessor. No implicit imports.
- Keep Demo offline. No network, real reminders, credential access, command execution or permissions. Require explicit choices for future providers and fallback.
- Use deterministic fixtures. Document financial units, price bases, missing data and currency. Cover behavior changes with tests.
- Run swift test and scripts/check.sh. Review both locales and sizes when layout changes. Replace the current checks in docs/STATUS.md with what actually ran. Keep past runs in Git.
- Keep decisions in docs/decisions, user-facing milestones in CHANGELOG.md and legacy parity notes in docs/MIGRATION.md. Distinguish planned changes from shipped behavior.
- Do not commit private data, credentials, machine paths, generated binaries or real portfolio screenshots. No automatic publishing or release tags.
