#!/usr/bin/env bash
# agent-git-guard installer. Safe to re-run.
#   ./install.sh               install both hooks for the current user (global git config)
#   ./install.sh --dry-run     show what would happen, change nothing
#   ./install.sh --no-secrets  push guard only
#   ./install.sh --no-push     secret scan only
#   ./install.sh --uninstall   remove the git config entries and installed scripts (keeps your rules)
set -eu

here=$(cd "$(dirname "$0")" && pwd -P)
share="${XDG_DATA_HOME:-$HOME/.local/share}/agent-git-guard"
conf="${XDG_CONFIG_HOME:-$HOME/.config}/agent-git-guard"
dry=0 push=1 secrets=1 uninstall=0
for a in "$@"; do
  case "$a" in
    --dry-run) dry=1 ;;
    --no-secrets) secrets=0 ;;
    --no-push) push=0 ;;
    --uninstall) uninstall=1 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

run() { if [ "$dry" = 1 ]; then echo "would run: $*"; else "$@"; fi; }

set_hook() { # name event script
  run git config --global --replace-all "hook.$1.event" "$2"
  run git config --global "hook.$1.command" "$3"
}

unset_hook() { # name
  if git config --global --get-regexp "^hook\\.$1\\." >/dev/null 2>&1; then
    run git config --global --remove-section "hook.$1"
  fi
}

if [ "$uninstall" = 1 ]; then
  unset_hook agent-git-guard-push
  unset_hook agent-git-guard-secrets
  [ -d "$share" ] && run rm -r "$share"
  echo "Uninstalled. Your rules are kept in $conf (delete it yourself if you want)."
  exit 0
fi

# Config-based hooks need Git 2.54 or newer.
v=$(git --version | sed -E 's/^git version ([0-9]+)\.([0-9]+).*/\1 \2/')
set -- $v
if [ "$1" -lt 2 ] || { [ "$1" -eq 2 ] && [ "$2" -lt 54 ]; }; then
  echo "agent-git-guard needs Git 2.54 or newer (config-based hooks); you have $(git --version)." >&2
  exit 1
fi

if [ "$secrets" = 1 ] && ! command -v gitleaks >/dev/null 2>&1; then
  echo "Note: gitleaks is not on PATH. Until you install it, the secret scan refuses every commit." >&2
  echo "      Install gitleaks, or re-run with --no-secrets." >&2
fi

run mkdir -p "$share" "$conf"
if [ "$push" = 1 ]; then
  run install -m 755 "$here/hooks/pre-push-guard.sh" "$share/pre-push-guard.sh"
  if [ -e "$conf/push-rules" ]; then
    echo "Keeping your rules: $conf/push-rules"
  else
    run install -m 644 "$here/push-rules.example" "$conf/push-rules"
    echo "Created $conf/push-rules from the example. Edit it before the agent's next push:"
    echo "until it lists your remotes, every push is refused."
  fi
  set_hook agent-git-guard-push pre-push "$share/pre-push-guard.sh"
else
  unset_hook agent-git-guard-push
fi
if [ "$secrets" = 1 ]; then
  run install -m 755 "$here/hooks/pre-commit-secrets.sh" "$share/pre-commit-secrets.sh"
  set_hook agent-git-guard-secrets pre-commit "$share/pre-commit-secrets.sh"
else
  unset_hook agent-git-guard-secrets
fi

echo
echo "Done. Check with:  git hook list pre-push ; git hook list pre-commit"
echo "Install these for the account your agent runs as (its own ~/.gitconfig)."
