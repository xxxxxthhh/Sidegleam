# Contributing

Use macOS 15 or later, Xcode and Swift 6. Follow the [engineering agreement](AGENTS.md). Start with a small change, include deterministic tests and run `./scripts/check.sh`. For UI changes, inspect English and Simplified Chinese at both sizes in `build/previews/`. Check the actual feature view as well if the preview command does not cover it.

Use English commit messages and explain what changed, how it was tested and what remains unverified. New services must be optional and document outbound data and terms. Keep secrets, real data and unlicensed assets out of code, fixtures, screenshots and issues. Do not contact live providers in CI. Report security issues [privately](SECURITY.md).

Contributions are accepted under the [Apache License 2.0](LICENSE).
