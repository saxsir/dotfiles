# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

macOS (Darwin) 中心の個人 dotfiles リポジトリ。Linux もサポートするが、最適化とツール統合の多くは macOS 前提になっている。管理は [chezmoi](https://www.chezmoi.io/) で、Makefile は `chezmoi apply` と mise / apm の適用を呼ぶだけの薄いラッパー (Homebrew と Brewfile は saxsir/macbook-provisioning が担当)。

## Essential Commands

```bash
make           # deps + apply
make deps      # bun install (package.json があれば。Homebrew 導入は macbook-provisioning が担当)
make apply     # chezmoi apply で ~/ にファイル配置 (初回は init で name/email プロンプト)
make diff      # 適用前に差分確認
make apm       # ~/.claude/skills/ と ~/.agents/skills/ へ skill をデプロイ (内部で apm install -g。pin どおりに展開)
make apm-bump  # apm.yml の pin を各 repo の HEAD へ更新 (PKG=owner/repo で限定)。反映は make apply apm
```

設定を触ったら、コミット前に反映して動くことを見ておきたい。zsh なら `zsh -n ~/.zshrc` で構文を見て、新しいシェルを開いて初期化がエラーなく通るか確かめる。起動時間が気になるときは `ENABLE_STARTUP_PROFILING=1 zsh -i -c exit` で内蔵プロファイラが回る。chezmoi の適用結果を先に見たいときは `chezmoi diff`。

## Architecture and Structure

### Configuration Management Pattern

- **chezmoi-based**: リポジトリルートが chezmoi の source root。`chezmoi apply` でホームディレクトリに実ファイルとして配置される
- **Local overrides**: `zshrc.local` は `create_dot_zshrc.local` 由来。`create_` prefix のため初回のみ作成され、既存ファイルは上書きされない (machine-specific 設定の保護)
- **gitconfig template**: `dot_gitconfig.tmpl` が `{{ .name }}` / `{{ .email }}` を参照する。値は初回 `chezmoi init` で対話入力され `~/.config/chezmoi/chezmoi.toml` に入るので、リポジトリ側に個人情報は含まれない
- **chezmoi 管理外**: `Makefile`, `README.md`, `LICENSE`, `misc/` 等のリポメタは `.chezmoiignore` で適用対象から除外
- **新規ディレクトリを足すとき**: 先に既存の source dir を確認する。`private_dot_X/` があるのに `dot_X/` を別に作ると `chezmoi apply` が競合エラーになるので、その場合は既存の `private_dot_X/` に足す

### Key Components

1. **Shell (Zsh)**: `dot_zshrc` が本体。zinit (プラグインマネージャ、`dot_zshrc` 内で自己 clone する) と peco/ghq 連携。nvm や pyenv のような重いツールは lazy loading と zcompile で起動時間を抑えている。起動が遅いときはこの辺りを見る
2. **Development Tools**: git は `gitconfig` に大量のエイリアスがあり、AWS credential 保護に git-secrets を使う。パッケージ管理は Homebrew (macOS) と mise (言語バージョン管理)
3. **Editors**: NeoVim は mini.deps ベースの基本構成。IdeaVim は vimrc を継承しつつ IntelliJ 固有の設定を足している
4. **Agent Skills (apm)**: `private_dot_apm/apm.yml` の `dependencies.apm` に `owner/repo[/subpath]#<40桁SHA>` の形で pin して追記する (追記後に `make apm-bump PKG=owner/repo` で最新 SHA を入れてもよい)。依存を最新へ進めるときは `make apm-bump` で source の apm.yml を書き換え、`make apply` で `~/.apm/apm.yml` に反映してから `make apm`。依存は SHA で pin し、`make apm` は `apm install -g` だけを呼ぶ (`apm update` は pin の無い依存を毎回 upstream に解決して遅く、pin もタグへ書き換えるため使わない)。`targets` が `claude` と `agent-skills` の両方なので、apm 管理下の skill は `~/.claude/skills/` (Claude Code) と `~/.agents/skills/` (Codex CLI の user scope) の両方に展開される。依存は anthropics/claude-plugins-community の eli5、github/gh-stack の gh-stack、mattpocock/skills の 5 本 (grill-me、grilling、handoff、retro、writing-for-agents)、saxsir/skills の understand、tomasz-tomczyk/crit の skill、tonkotsuboy/explainer-video-skill の explainer-video だけに絞っている
5. **開発フロー (dude)**: 変更と調査の flow は Claude Code plugin の dude (yowcow/dude) を基盤にする。版は固定せず、`dot_claude/settings.json.tmpl` の `extraKnownMarketplaces.dude.autoUpdate` で起動時に marketplace と plugin を最新へ上げる。`autoUpdate` は `source` の中でなく marketplace エントリの直下に置く (`source` の中に書くと無視され、third-party marketplace は自動更新されない)。dude と superpowers を外した状態を試すための `claude-vanilla` alias があり、`dot_claude/settings.vanilla.json` を `--settings` で重ねて両方の plugin を無効にする。試して気づいたことは `~/.claude/NOTES.md` に書き、外すかどうかの判断に使う
6. **MCP の許可リスト**: `dot_claude/settings.json.tmpl` の `allowedMcpServers` に無い MCP は、user scope でもリポジトリの `.mcp.json` でも読み込まれない (`claude mcp add` は "not allowed by enterprise policy" で失敗する)。許可リストはここで管理し、サーバーの登録 (`claude mcp add -s user`) と秘密情報はマシンごとにローカルで行う。公開リポジトリなので、勤務先が推定できる URL やサーバー名は入れない

## Code Style

Shell script は 2-space indent で、変数も関数も lowercase_with_underscores。変数展開は `"${variable}"` の形でクォートする (単語分割と glob 展開の事故を防ぐため)。

OS 依存の分岐が必要になったら、その場で条件分岐を書かずに chezmoi template 化して `{{ if eq .chezmoi.os "darwin" }}` で分ける。マシン固有の設定は `~/.zshrc.local` に置く。

macOS には Homebrew 経由で GNU coreutils が入っている。`date` 等は GNU 版なので、コマンドを提案するときは GNU 構文 (`date -d`, `date +%s`) で書く。

## Repository Workflow

ブランチは `feat/` `fix/` `chore/` prefix で、`master` から切る (default branch が master であることに注意)。PR 運用は dude に従う。個人リポジトリでも draft PR を経由し、merge はユーザーが行う。

merge した変更を `~/` に反映するには `make apply` が要る。ただし **Claude からは `chezmoi apply` を実行できない** — `~/.config/chezmoi/chezmoistate.boltdb` が sandbox の allowOnly 外にあるため。`dot_claude/` 等を編集した後は、ユーザーにターミナルで `! make apply` を実行してもらう。適用後はシェルを開き直して初期化が通ることを確認する。

## Agent skills

- **Issue tracker**: GitHub Issues。dude の `plan-work` が tracking issue と sub-issue を使う
- **Domain docs**: Single-context レイアウト (ルートに `CONTEXT.md` + `docs/adr/`)。See `docs/agents/domain.md`
