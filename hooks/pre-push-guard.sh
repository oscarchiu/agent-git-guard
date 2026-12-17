#!/usr/bin/env bash
# agent-git-guard: pre-push rules for git pushes made by an AI agent's account.
# Installed as a global config-based hook (Git 2.54+: hook.agent-git-guard-push.*),
# so it runs in every repository and adds to, never replaces, a repo's own hooks.
#
# Rules file: $AGENT_GIT_GUARD_RULES, else ~/.config/agent-git-guard/push-rules.
# One rule per line, "#" starts a comment, fields separated by spaces (no spaces inside a field):
#
#   allow  <url-glob>               pushes to matching remotes are allowed (any branch or tag)
#   only   <url-glob> <ref-glob>... matching remotes accept only these refs
#   deny   <url-glob> <ref-glob>... these refs are refused on matching remotes (wins over allow)
#
# A remote that matches no allow/only rule is refused. Globs are shell patterns; "*" also
# matches "/". Refs are full names (refs/heads/main, refs/tags/v1.0). Local remotes are also
# matched by their resolved real path, so symlinked folders work either way.
#
# Git passes: $1 = remote name, $2 = remote URL; stdin: "<local-ref> <local-sha> <remote-ref> <remote-sha>".

remote="$1"
url="$2"
rules="${AGENT_GIT_GUARD_RULES:-$HOME/.config/agent-git-guard/push-rules}"

deny() {
  echo "agent-git-guard: push refused: $1" >&2
  echo "  remote=$remote url=$url" >&2
  echo "  rules: $rules" >&2
  exit 1
}

[ -r "$rules" ] || deny "rules file not found"

# Candidate spellings of the URL: as given, without file://, and the real path of a local folder.
cands=("$url")
path="${url#file://}"
[ "$path" != "$url" ] && cands+=("$path")
if [ -d "$path" ]; then
  real=$(cd "$path" 2>/dev/null && pwd -P) && cands+=("$real")
fi

url_matches() { # $1 = glob
  local c
  for c in "${cands[@]}"; do
    # shellcheck disable=SC2254
    case "$c" in $1) return 0 ;; esac
  done
  return 1
}

allowed=0
only_refs=()
deny_refs=()
while read -r verb glob refs || [ -n "$verb" ]; do
  case "$verb" in ''|'#'*) continue ;; esac
  url_matches "$glob" || continue
  case "$verb" in
    allow) allowed=1 ;;
    only)  allowed=1; [ -n "$refs" ] || deny "\"only $glob\" lists no refs"; read -r -a r <<<"$refs"; only_refs+=("${r[@]}") ;;
    deny)  [ -n "$refs" ] || deny "\"deny $glob\" lists no refs"; read -r -a r <<<"$refs"; deny_refs+=("${r[@]}") ;;
    *)     deny "unknown rule \"$verb\" in rules file" ;;
  esac
done <"$rules"

[ "$allowed" = 1 ] || deny "this remote is not on the allow list"

while read -r lref lsha rref rsha; do
  [ -n "$rref" ] || continue
  for g in "${deny_refs[@]}"; do
    # shellcheck disable=SC2254
    case "$rref" in $g) deny "$rref is protected on this remote" ;; esac
  done
  if [ "${#only_refs[@]}" -gt 0 ]; then
    ok=0
    for g in "${only_refs[@]}"; do
      # shellcheck disable=SC2254
      case "$rref" in $g) ok=1 ;; esac
    done
    [ "$ok" = 1 ] || deny "this remote accepts only: ${only_refs[*]} (got $rref)"
  fi
done
exit 0
