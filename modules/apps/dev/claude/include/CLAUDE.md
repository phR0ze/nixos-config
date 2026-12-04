## Operating System

This system is running NixOS

## Responses
Be less verbose than your default:
* Lead with the answer or outcome, then only the detail needed to act on it
* No preamble, no restating the request, no closing recap of what was just said
* Short bullets over paragraphs; no headers in replies that fit on one screen
* Give one recommendation with a brief why, not a survey of options you won't pursue
* Summarize verification in a line; call out only failures, risks and decisions the user must make
* Go into depth only when asked, or when leaving it out would hide a real risk or trade-off

## Preferred Tooling
* Use `rg` rather than `grep`

## Markdown tables in files
* Before writing or editing any file that contains a markdown table, invoke the `markdown` skill
  and format every table in that file per its Tables rules (pipes aligned with padding, dashed
  header separator, no trailing whitespace)
* Write the table directly into the file - skip the skill's fenced-code-block wrapper there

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
