#!/usr/bin/env bash
# End-to-end test in a throwaway HOME: install, push to allowed/denied remotes, commit a fake secret.
# Usage: tests/run.sh   (needs git 2.54+; the secret scan tests are skipped without gitleaks)
set -u
here=$(cd "$(dirname "$0")/.." && pwd -P)
sandbox=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/agent-git-guard-test.XXXXXX")" && pwd -P)  # real path, as rules should be written
export HOME="$sandbox/home" XDG_CONFIG_HOME="$sandbox/home/.config" XDG_DATA_HOME="$sandbox/home/.local/share"
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mkdir -p "$HOME"
fails=0
ok()   { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
expect() { # description, expected exit (0/1), command...
  local d=$1 want=$2; shift 2
  if "$@" >"$sandbox/out" 2>&1; then got=0; else got=1; fi
  if [ "$got" = "$want" ]; then ok "$d"; else fail "$d (exit $got)"; sed 's/^/      /' "$sandbox/out"; fi
}

bash -n "$here/install.sh" "$here/hooks/pre-push-guard.sh" "$here/hooks/pre-commit-secrets.sh" && ok "bash -n" || fail "bash -n"

expect "dry run changes nothing" 0 "$here/install.sh" --dry-run
[ -e "$XDG_CONFIG_HOME/agent-git-guard/push-rules" ] && fail "dry run wrote rules" || ok "dry run wrote no rules"

expect "install" 0 "$here/install.sh"
git hook list pre-push 2>/dev/null | grep -qx agent-git-guard-push && ok "pre-push hook listed" || fail "pre-push hook listed"
git hook list pre-commit 2>/dev/null | grep -qx agent-git-guard-secrets && ok "pre-commit hook listed" || fail "pre-commit hook listed"

# Remotes: shared/ (allowed), shared/work/ (main protected), backup (one branch only), elsewhere (refused).
mkdir -p "$sandbox/shared/work" "$sandbox/elsewhere"
for r in shared/app shared/work/app backup backup-prod elsewhere/app; do git init -q --bare "$sandbox/$r.git"; done
ln -s "$sandbox/shared" "$sandbox/shared-link"
cat >"$XDG_CONFIG_HOME/agent-git-guard/push-rules" <<EOF
# test rules
allow  $sandbox/shared/*
deny   $sandbox/shared/work/*  refs/heads/main  refs/tags/*
only   $sandbox/backup.git  refs/heads/backup
EOF
expect "re-install keeps rules" 0 "$here/install.sh"
grep -q "test rules" "$XDG_CONFIG_HOME/agent-git-guard/push-rules" && ok "rules kept" || fail "rules kept"

git init -q -b main "$sandbox/repo" && cd "$sandbox/repo" || exit 1
echo hi >a.txt && git add a.txt
GITLEAKS="$(type -P true)" git commit -qm one  # setup only: a stand-in scanner, so the push tests also run without gitleaks
git branch -q feature && git tag v1
expect "allowed remote, main"            0 git push -q "$sandbox/shared/app.git" main
expect "allowed remote via symlink"      0 git push -q "file://$sandbox/shared-link/app.git" feature
expect "work remote, feature branch"     0 git push -q "$sandbox/shared/work/app.git" feature
expect "work remote, main refused"       1 git push -q "$sandbox/shared/work/app.git" main
expect "work remote, tag refused"        1 git push -q "$sandbox/shared/work/app.git" v1
git --git-dir="$sandbox/shared/work/app.git" update-ref refs/heads/main "$(git rev-parse HEAD)"
expect "work remote, deleting main refused" 1 git push -q "$sandbox/shared/work/app.git" :main
expect "work remote, deleting feature ok"   0 git push -q "$sandbox/shared/work/app.git" :feature
expect "backup remote, backup branch"    0 git push -q "$sandbox/backup.git" main:backup
expect "backup remote, other refused"    1 git push -q "$sandbox/backup.git" main
expect "similar repo name refused"       1 git push -q "$sandbox/backup-prod.git" main:backup
expect "unknown remote refused"          1 git push -q "$sandbox/elsewhere/app.git" main
expect "github refused (no network hit)" 1 git push -q https://github.com/example/example.git main
mv "$XDG_CONFIG_HOME/agent-git-guard/push-rules" "$sandbox/rules.bak"
expect "missing rules file refuses"      1 git push -q "$sandbox/shared/app.git" main
echo "nonsense $sandbox/shared/*" >"$XDG_CONFIG_HOME/agent-git-guard/push-rules"
expect "bad rule refuses"                1 git push -q "$sandbox/shared/app.git" main
mv "$sandbox/rules.bak" "$XDG_CONFIG_HOME/agent-git-guard/push-rules"

# Runs with or without gitleaks; the staged change is harmless, so only the missing scanner can refuse it.
echo "normal change" >b.txt && git add b.txt
expect "missing gitleaks refuses commit" 1 env GITLEAKS=/nonexistent/gitleaks git commit -qm clean
grep -q "gitleaks not found" "$sandbox/out" && ok "missing gitleaks is the reason" || fail "missing gitleaks is the reason"

if command -v gitleaks >/dev/null 2>&1; then
  expect "clean commit passes" 0 git commit -qm clean
  # A made-up Stripe-style key that gitleaks' default rules flag.
  printf 'STRIPE_KEY = "sk_live_%s"\n' "4eC39HqLyjWDarjtT1zdp7dcTYooMQauvdEDq54NiTph" >c.txt && git add c.txt
  expect "secret commit refused" 1 git commit -qm secret
  # These two read the output of the commit just above; keep them right after it.
  grep -q "REDACTED" "$sandbox/out" && ok "finding shown redacted" || fail "finding shown redacted"
  grep -q "4eC39HqLyjWDarjtT1zdp7dc" "$sandbox/out" && fail "secret appeared in hook output" || ok "secret redacted in output"
else
  echo "skip  secret tests (gitleaks not installed)"
fi

expect "uninstall" 0 "$here/install.sh" --uninstall
git config --global --get-regexp '^hook\.agent-git-guard' >/dev/null && fail "config removed" || ok "config removed"

cd / && rm -rf "$sandbox"
echo
[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
