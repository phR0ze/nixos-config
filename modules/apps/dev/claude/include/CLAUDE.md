## Operating System

This system is running NixOS

## Preferred Tooling
* Use `rg` rather than `grep`

## Development environment

Use `nix develop` to enter the dev shell defined in `flake.nix` of the local project if it exists
before running any `cargo`/`rustc`/`rustfmt`/`clippy`/`rust-analyzer` commands.

## Git commits
* NEVER commit automatically. Always wait for explicit user approval before running `git commit`.
* NEVER include in comments or code user private or secret or PII data
* NEVER include Co-Authored-By attribution to Claude or Claude models

### Commit messages
* Subject: imperative mood, ≤ 60 chars, no trailing period, says *what* changed
  (e.g. "Allow Hugging Face CDN in AdGuard", not "Updated adguard config")
* Blank line, then 1-5 `- ` bullets, one change per bullet, one line each
* Bullets describe behavior/intent, not file paths or line-by-line diffs; name an option or
  module only when it's the thing being changed (e.g. `apps.dev.hermes.uiPreferences`)
* Say *why* only when it isn't obvious from the what (e.g. "Upstream sets Categories=Utility...")
* No filler: no "This commit...", no restating the subject, no listing every touched file,
  no "staged change in ..." notes
