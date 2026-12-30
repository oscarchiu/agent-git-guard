# agent-git-guard

[English](README.md)

給 AI 寫程式代理人所用帳號的兩個全域 git hook：只能 push 到你允許的地方；commit 的變更裡有看起來像金鑰的東西，就拒絕 commit。因為裝在 git 而不是代理人裡，任何代理人都適用（Hermes、Claude Code、Codex、Aider…）。

**適合誰：** 讓代理人用自己的使用者帳號自己 commit、push，想要一道不靠模型守規矩的硬限制。「絕對不要 push 到 GitHub」這種提示規則，總有一次會失效。

**它不是什麼：** 它擋不住刻意要繞過的代理人。能下 shell 指令的代理人可以 `git push --no-verify`、改自己的 `~/.gitconfig`，或直接呼叫遠端的 API。這兩個 hook 擋的是失誤，不是惡意；也要告訴代理人永遠不要繞過它們。真正的防護請用伺服器端的規則（受保護分支、權限有限的 deploy key）。

## 內容

| 元件 | 做什麼 | 需要 |
|---|---|---|
| `hooks/pre-push-guard.sh` | 不在允許清單上的 remote 一律拒絕 push；可以針對個別 remote 保護分支或 tag，或限定只能推某些分支。 | bash |
| `hooks/pre-commit-secrets.sh` | 用 gitleaks 掃描已 stage 的變更，找到疑似金鑰就拒絕 commit。輸出已遮蔽，金鑰不會出現在代理人的對話紀錄裡。 | [gitleaks](https://github.com/gitleaks/gitleaks) |
| `install.sh` | 把 hook 複製到 `~/.local/share/agent-git-guard/`，並登記到全域 git 設定。 | |

用的是 Git 的 **config-based hooks**（Git 2.54 以上）：`~/.gitconfig` 裡一筆設定就套用到所有 repo，而且和各 repo 自己的 hook 一起執行，不會取代它們（`core.hooksPath` 會取代）。

## 需求

- Git 2.54 以上。較舊的 macOS 和不少 Linux 發行版內建的 git 比較舊，請從 Homebrew 或套件管理工具裝新版。要確認的是**代理人實際用的那支 git**：在代理人自己的 shell 裡跑 `which git` 和 `git --version`，`PATH` 不同可能就是另一支 git，它不認得這些 hook。在 macOS 上用 git 2.54.0 開發和測試；Linux 應該可以用，但沒測過。
- bash（macOS 內建的 3.2 就可以）。
- 金鑰掃描需要 gitleaks（macOS：`brew install gitleaks`；Linux：到 [gitleaks releases 頁面](https://github.com/gitleaks/gitleaks/releases) 下載執行檔；測試版本 8.30.1）。沒裝的話加 `--no-secrets`。

## 安裝

用代理人執行時的那個使用者來跑，因為 hook 會寫進那個使用者的 `~/.gitconfig`：

```sh
git clone https://github.com/oscarchiu/agent-git-guard.git
cd agent-git-guard
./install.sh --dry-run   # 先看會做什麼
./install.sh
```

第一次安裝會從範例建立 `~/.config/agent-git-guard/push-rules`。**代理人下次 push 之前要先改好：還沒列入你的 remote 之前，所有 push 都會被拒絕。** 重跑安裝程式會更新腳本，保留你的規則。用 `git hook list pre-push` 和 `git hook list pre-commit` 確認。

選項：`--no-secrets`（只裝 push 防護）、`--no-push`（只裝金鑰掃描）、`--uninstall`。

## Push 規則

一行一條，`#` 後面是註解。欄位用空白分隔，所以 URL 和比對樣式裡不能有空白。

```
allow  <url-glob>                 # 可以收任何分支或 tag
only   <url-glob> <ref-glob>...   # 只能收這些 ref
deny   <url-glob> <ref-glob>...   # 這些 ref 一律拒絕，就算別的規則允許這個 remote
```

- 沒有符合任何 `allow` 或 `only` 的 remote 一律拒絕。
- 比對樣式是 shell pattern，`*` 也會比對到 `/`。ref 要寫全名：`refs/heads/main`、`refs/tags/*`。
- 本機 remote 也會用實際路徑比對，所以透過 symlink 的資料夾，規則用哪種寫法都對得上。
- 規則檔不存在或有不認得的動詞時，所有 push 都拒絕（出錯就擋）。
- hook 看到的是 git 記錄的 URL 原文，所以 `git@github.com:you/repo.git`、`https://github.com/you/repo`、`ssh://…` 是不同的字串。照 `git remote -v` 顯示的抄，用到幾種寫法就寫幾行規則。
- 託管平台的 URL 前後不要加 `*`：`*github.com[:/]you/app*` 也會比對到 `you/app-prod` 和 `evil-github.com/you/app`。
- 刪除遠端分支也算 push 到那個分支：受保護的 `main` 也刪不掉。允許的分支被 force push **偵測不到**（hook 只看得到 ref 名稱），這要靠伺服器端保護。

範例：代理人可以推到你審查用的共用 bare repo；工作用的 repo 可以推功能分支，但不能推 `main`；GitHub 上只能更新一個備份分支：

```
allow  /srv/git/*
deny   /srv/git/work/*  refs/heads/main  refs/tags/*
only   git@github.com:you/agent-backup.git  refs/heads/backup
```

規則檔位置可以用 `AGENT_GIT_GUARD_RULES=/path/to/file` 改。hook 看到的是執行 git 那個程序的環境變數，所以要設在代理人程序取得環境的地方（它的服務設定或 shell profile），只設在你自己的終端機沒用。一般用不到這兩個變數（另一個是下面的 `GITLEAKS`）。

## 金鑰掃描

只掃描已 stage 的變更，舊的歷史不會擋住新的 commit。不在範圍內：commit 訊息，以及 gitleaks 規則認不出來的東西（它是靠樣式比對）。hook 執行時找不到 gitleaks，commit 會被**拒絕**（出錯就擋），安裝壞掉也不會悄悄放行金鑰。誤判的話，在那個 repo 的 `.gitleaks.toml` 加入允許清單，或在那一行加上 `gitleaks:allow` 註解。hook 的 `PATH` 找不到 gitleaks 時，設定 `GITLEAKS=/path/to/gitleaks`。

## 測試

```sh
tests/run.sh
```

在一個用完即丟的 `HOME` 裡執行：安裝、推到允許和不允許的本機 remote、commit 一把假金鑰、解除安裝。

## 解除安裝

```sh
./install.sh --uninstall
```

移除 git 設定和 `~/.local/share/agent-git-guard/`；`~/.config/agent-git-guard/` 裡的規則會留著，要刪請自己刪。

## 授權

MIT，見 [LICENSE](LICENSE)。gitleaks 要另外安裝（MIT），沒有內含。
