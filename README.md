# agent-git-guard

[繁體中文](README.zh-TW.md)

Two global git hooks for the account an AI coding agent runs as: it can push only where you allow, and a
commit whose changes contain something that looks like a secret is refused. Works with any agent (Hermes, Claude Code, Codex, Aider…)
because it lives in git, not in the agent.

**Who it is for:** people who let an agent commit and push on its own, from its own user account, and want a
hard stop that does not depend on the model following instructions. Prompt rules like "never push to GitHub"
work until the one time they don't.

**What it is not:** a security boundary against an agent that is trying to get around it. An agent with
shell access can run `git push --no-verify`, edit its own `~/.gitconfig`, or call the remote's API. The
hooks catch mistakes, not malice; also tell the agent never to bypass them, and for real protection use
server-side rules (protected branches, deploy keys with limited scope).

## What's inside

| Piece | What it does | Needs |
|---|---|---|
| `hooks/pre-push-guard.sh` | Refuses pushes to remotes not on your allow list; can protect branches or tags per remote, or limit a remote to certain branches. | bash |
| `hooks/pre-commit-secrets.sh` | Scans the staged diff with gitleaks and refuses the commit on a hit. Output is redacted, so the secret never lands in the agent's transcript. | [gitleaks](https://github.com/gitleaks/gitleaks) |
| `install.sh` | Copies the hooks to `~/.local/share/agent-git-guard/` and registers them in the global git config. | |

They use Git's **config-based hooks** (Git 2.54+): one entry in `~/.gitconfig` applies to every repository,
and runs next to each repository's own hooks instead of replacing them (unlike `core.hooksPath`).

## Requirements

- Git 2.54 or newer. Older macOS releases and many Linux distributions ship an older git; get a newer one
  from Homebrew or your package manager. Check the git **your agent actually runs**: run `which git` and
  `git --version` from the agent's own shell, since a different `PATH` can mean a different git that ignores
  these hooks. Built and tested with git 2.54.0 on macOS; Linux should work but is untested.
- bash (macOS's built-in 3.2 is fine).
- gitleaks for the secret scan (macOS: `brew install gitleaks`; Linux: a release binary from the
  [gitleaks releases page](https://github.com/gitleaks/gitleaks/releases); tested with 8.30.1).
  Without it, use `--no-secrets`.

## Install

Run this as the user your agent runs as, since the hooks go into that user's `~/.gitconfig`:

```sh
git clone https://github.com/oscarchiu/agent-git-guard.git
cd agent-git-guard
./install.sh --dry-run   # see what it will do
./install.sh
```

The first install creates `~/.config/agent-git-guard/push-rules` from the example. **Edit it before the
agent's next push: until it lists your remotes, every push is refused.** Re-running the installer updates
the scripts and keeps your rules. Check with `git hook list pre-push` and `git hook list pre-commit`.

Options: `--no-secrets` (push guard only), `--no-push` (secret scan only), `--uninstall`.

## Push rules

One rule per line, `#` starts a comment. Fields are separated by spaces, so URLs and globs can't contain spaces.

```
allow  <url-glob>                 # may receive any branch or tag
only   <url-glob> <ref-glob>...   # may receive only these refs
deny   <url-glob> <ref-glob>...   # these refs are refused, even if another rule allows the remote
```

- A remote that matches no `allow` or `only` rule is refused.
- Globs are shell patterns and `*` also matches `/`. Refs are full names: `refs/heads/main`, `refs/tags/*`.
- Local remotes are also matched by their real path, so a symlinked folder matches rules written either way.
- A missing rules file or an unknown verb refuses every push (fails closed).
- The hook sees the URL exactly as git has it, so `git@github.com:you/repo.git`, `https://github.com/you/repo`
  and `ssh://…` are different strings. Copy it from `git remote -v`, and write one rule line per
  form you use.
- Avoid a leading or trailing `*` on hosted URLs: `*github.com[:/]you/app*` also matches `you/app-prod` and
  `evil-github.com/you/app`.
- Deleting a remote branch counts as pushing to it: a protected `main` can't be deleted either. Force pushes
  to an allowed branch are **not** detected (the hook only sees ref names); protect against those on the server.

Example: the agent pushes to shared bare repos you review from, may push feature branches but not `main` to
work repos, and may update one backup branch on GitHub:

```
allow  /srv/git/*
deny   /srv/git/work/*  refs/heads/main  refs/tags/*
only   git@github.com:you/agent-backup.git  refs/heads/backup
```

The rules file path can be changed with `AGENT_GIT_GUARD_RULES=/path/to/file`. Hooks see the environment of
the git process, so set it (and `GITLEAKS`, below) where the agent's processes get their environment (its
service definition or shell profile), not only in your own terminal. Usually you don't need either.

## Secret scan

Only the staged diff is scanned, so old history doesn't block new commits. Not covered: commit messages,
and anything gitleaks' rules don't recognise (it is pattern-based). If gitleaks can't be found when the hook
runs, the commit is **refused** (fails closed), so a broken install never lets secrets through silently. False positives: add an allowlist
to that repository's `.gitleaks.toml`, or a `gitleaks:allow` comment on the line. If gitleaks isn't on the
hook's `PATH`, set `GITLEAKS=/path/to/gitleaks`.

## Test

```sh
tests/run.sh
```

Runs in a throwaway `HOME`: installs, pushes to allowed and refused local remotes, commits a fake key, uninstalls.

## Uninstall

```sh
./install.sh --uninstall
```

Removes the git config entries and `~/.local/share/agent-git-guard/`; your rules in
`~/.config/agent-git-guard/` stay until you delete them.

## License

MIT, see [LICENSE](LICENSE). gitleaks is a separate install (MIT) and not bundled.
