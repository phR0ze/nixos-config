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

## Cryptography
Follow the NSA's Dec 2026 PQC advisory (CNSA 2.0); treat 256-bit elliptic curves as suspect:
* Key exchange: ML-KEM-1024 where both ends support it, otherwise a PQ hybrid (`X25519MLKEM768`,
  `mlkem768x25519-sha256`); never classical-only ECDH/DH
* Signatures/keys: ML-DSA-87 where supported, otherwise ML-DSA hybrids (`ssh-mldsa44-ed25519`);
  classical fallback RSA-3072+ or P-384, never P-256, Ed25519 or EdDSA alone
* age/sops: PQ recipients only (`age-keygen -pq`, `age1pq1...`); WireGuard: add a preshared key
* Symmetric: 256-bit keys (AES-256-GCM or ChaCha20-Poly1305); avoid AES-128
* Keep algorithm choices in config, not hardcoded; if a tool has no PQ option, say so rather than
  silently using classical crypto

## Markdown tables in files
* Before writing or editing any file that contains a markdown table, invoke the `markdown` skill
  and format every table in that file per its Tables rules (pipes aligned with padding, dashed
  header separator, no trailing whitespace)
* Write the table directly into the file - skip the skill's fenced-code-block wrapper there

## PII and sensitive data
Never write PII or sensitive data into code, comments, config, docs, tests or commit messages unless
the user explicitly asks for that specific value to be included:
* PII: names, emails, phone numbers, addresses, usernames/handles, account IDs, locations
* Sensitive: passwords, tokens, keys, real public IPs/MACs, private domains, serials, device UUIDs
* Use placeholders (`user@example.com`, `192.168.x.x`, `example.com`); real values belong in an
  encrypted secret store (e.g. sops), not in plaintext files
* Being given a value to complete a task is not permission to persist it in files
* If existing content or a request would spread such data, flag it instead of copying it along
* Never decrypt sops files (`sops -d`, `sops exec-env`, scripts that decrypt); give the user the
  command to run instead

## Development environment
Use `nix develop` to enter the dev shell defined in `flake.nix` of the local project if it exists
before running any `cargo`/`rustc`/`rustfmt`/`clippy`/`rust-analyzer` commands.

## Justfiles
* Use `just <verb> <target> [mode]` commands, e.g. `just build android`, `just run server`
* Bare `just` lists commands; unknown targets print usage and exit non-zero
* Hide helper recipes with a `_` prefix
* Copy build artifacts to a gitignored top-level `build/`

## Git commits
* NEVER commit automatically. Always wait for explicit user approval before running `git commit`.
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
