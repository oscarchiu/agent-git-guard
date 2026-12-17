#!/usr/bin/env bash
# agent-git-guard: refuse commits whose staged changes look like they contain a secret.
# Installed as a global config-based hook (Git 2.54+: hook.agent-git-guard-secrets.*),
# so it runs in every repository and adds to, never replaces, a repo's own hooks.
#
# Scans only the staged diff with gitleaks. Output is fully redacted, so the secret itself never
# lands in the agent's transcript or a log.
#
# False positive: allowlist it in that repo's .gitleaks.toml, or put a `gitleaks:allow` comment on
# the line.

gl="${GITLEAKS:-$(command -v gitleaks)}"  # missing or not executable = commit refused (fail closed)
if [ -z "$gl" ] || [ ! -x "$gl" ]; then
  echo "agent-git-guard: gitleaks not found (install it, or set GITLEAKS=/path/to/gitleaks); commit refused" >&2
  exit 1
fi

root=$(git rev-parse --show-toplevel) || exit 1
cd "$root" || exit 1

if ! "$gl" git --pre-commit --staged --redact --verbose --no-banner --log-level warn; then
  echo "" >&2
  echo "agent-git-guard: gitleaks found a possible secret in the staged changes; commit refused." >&2
  echo "Move the secret out (keychain, or a gitignored .env) or allowlist a false positive in .gitleaks.toml." >&2
  exit 1
fi
exit 0
