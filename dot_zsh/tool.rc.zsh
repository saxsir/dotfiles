# 外部ツール統合 (プラグインマネージャ / プロンプト / 補完 / フック)

# ============================================================
# zinit (プラグインマネージャ)
# ============================================================
ZINIT_HOME="${XDG_DATA_HOME:-${HOME}/.local/share}/zinit/zinit.git"
if [[ ! -d "$ZINIT_HOME" ]]; then
  mkdir -p "$(dirname "$ZINIT_HOME")"
  git clone https://github.com/zdharma-continuum/zinit.git "$ZINIT_HOME"
fi
source "${ZINIT_HOME}/zinit.zsh"

# プラグイン (turbo モードで遅延読み込み)
zinit wait lucid for \
  OMZL::git.zsh \
  OMZL::directories.zsh \
  atload'bindkey "^r" peco-select-history; bindkey "^p" peco-src; bindkey "^j" select_worktree' OMZL::key-bindings.zsh \
  OMZP::git \
  atload"_zsh_autosuggest_start" zsh-users/zsh-autosuggestions \
  zsh-users/zsh-completions

ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=green,bold"

# ============================================================
# 補完 (compinit)
# 以降の devbox/mise/gcloud/bun 等の補完登録は compdef を呼ぶため、
# それらより前に compinit を済ませておく必要がある。
# zinit プラグインは turbo (wait lucid) 読み込みで初回プロンプト後に
# 展開されるため、ここで compinit しても影響しない。
# ============================================================
autoload -Uz compinit
# dump が 24h 以上古いときだけ完全な compinit を走らせ、通常は -C で fpath 走査を省く。
# 判定を配列で書くのは [[ ]] の中では glob (qualifier) が展開されないため。
# ZDOTDIR は未設定が既定なので、パスは compinit 自身と同じ ${ZDOTDIR:-$HOME} で組む
_zcompdump="${ZDOTDIR:-$HOME}/.zcompdump"
_zcompdump_stale=( ${_zcompdump}(N.mh+24) )
if (( ${#_zcompdump_stale} )); then
  compinit -d "${_zcompdump}"
  # compinit -d は内容が変わらなければ dump を書き直さない。mtime を更新しないと
  # 一度 24h を超えた dump が永久に stale 扱いになり、毎回フル compinit が走る
  touch "${_zcompdump}"
else
  compinit -C -d "${_zcompdump}"
fi
unset _zcompdump _zcompdump_stale

# ============================================================
# starship (プロンプト)
# ============================================================
# init 本体を直接キャッシュする (バージョンによっては `init zsh` が
# 本体を再 eval するスタブを吐き、キャッシュしても subprocess が残るため)
cached_source starship starship init zsh --print-full-init

# ============================================================
# 関数 (peco / ghq / fzf / aws-vault)
# ============================================================

# aws-vault exec の薄ラッパ
function avt {
  profile=$1; shift
  aws-vault exec $profile -- aws "$@";
}

# peco x history
function peco-select-history() {
  local tac
  if which tac > /dev/null; then
    tac="tac"
  else
    tac="tail -r"
  fi
  BUFFER=$(fc -l -n 1 | eval $tac | peco --query "$LBUFFER")
  CURSOR=$#BUFFER
  zle clear-screen
}

# peco x ghq (リポジトリ移動)
function peco-src () {
  local selected_dir=$(ghq list -p | peco --query "$LBUFFER")
  if [ -n "$selected_dir" ]; then
    BUFFER="cd ${selected_dir}"
    zle accept-line
  fi
  zle clear-screen
}

# fzf x git worktree
function select_worktree() {
  local worktrees
  worktrees=$(git worktree list --porcelain | awk '/worktree / {print $2}')
  if [[ -z "$worktrees" ]]; then
    echo "No worktrees found."
    return 1
  fi
  local selected
  selected=$(echo "$worktrees" | fzf)
  if [[ -n "$selected" ]]; then
    BUFFER="cd ${selected}"
    zle accept-line
  fi
  zle clear-screen
}

# peco x handoff (/eod skill が書いた引き継ぎ doc を選んで Claude を再開)
# 選んだ doc は done/ に移し、pending/ を未着手の引き継ぎ一覧として保つ
function resume() {
  local pending_dir="${HOME}/.claude/handoffs/pending"
  local done_dir="${HOME}/.claude/handoffs/done"
  local files=("${pending_dir}"/*.md(N))
  if (( ${#files} == 0 )); then
    echo "No pending handoffs in ${pending_dir}"
    return 1
  fi
  # 各行: 連番  created  title  next (title は frontmatter の title: → 本文最初の H1 → 省略)
  # 選択後は連番で files から引く。title に空白やタブがあっても壊れない
  local lines=() i=1 f
  for f in "${files[@]}"; do
    lines+=("$(awk -v n="${i}" -v fallback="${${f:t}[1,10]}" '
      NR == 1 && $0 == "---" { fm = 1; next }
      fm && $0 == "---" { fm = 0; body = 1; next }
      fm && /^created: / { created = substr($0, 10) }
      fm && /^title: /   { title = substr($0, 8) }
      fm && /^next: /    { next_action = substr($0, 7) }
      body && /^```/     { fence = !fence }
      body && !fence && h1 == "" && /^# / { h1 = substr($0, 3) }
      END {
        if (title == "") title = h1
        if (created == "") created = fallback
        line = sprintf("%2d  %s", n, created)
        if (title != "") line = line "  " title
        if (next_action != "") line = line "  " next_action
        print line
      }' "${f}")")
    (( i++ ))
  done
  local selected
  selected=$(printf '%s\n' "${lines[@]}" | peco)
  [[ -n "${selected}" ]] || return 0
  local file="${files[${${=selected}[1]}]}"
  local selected_name="${file:t:r}"
  local dir
  dir=$(sed -n 's/^cwd: //p' "${file}" | head -1)
  mkdir -p "${done_dir}"
  # -n: 同名の done を上書きしない。移せなかったら古い doc で起動しないよう止める
  mv -n "${file}" "${done_dir}/"
  if [[ -e "${file}" ]]; then
    echo "already exists in done: ${selected_name}.md"
    return 1
  fi
  # merge 後に worktree を消した等で cwd が無い doc は、pending に残り続けないよう done に送って終える
  if [[ ! -d "${dir}" ]]; then
    echo "cwd not found, moved to done: ${dir} (${selected_name}.md)"
    return 1
  fi
  cd "${dir}" && claude "${done_dir}/${selected_name}.md を読んで、引き継ぎの続きから再開する"
}

# キーバインド (peco/fzf 関数を ZLE に登録)
zle -N peco-select-history
zle -N peco-src
zle -N select_worktree
bindkey '^r' peco-select-history
bindkey '^p' peco-src
bindkey '^j' select_worktree

# ============================================================
# その他ツール初期化
# ============================================================

# direnv
if command -v direnv > /dev/null; then cached_source direnv direnv hook zsh; fi

# Google Cloud SDK
if [ -f "$HOME/google-cloud-sdk/path.zsh.inc" ]; then source "$HOME/google-cloud-sdk/path.zsh.inc"; fi
if [ -f "$HOME/google-cloud-sdk/completion.zsh.inc" ]; then source "$HOME/google-cloud-sdk/completion.zsh.inc"; fi

# mise
# NOTE: 出力に生成時点の PATH が絶対パスで埋まるのでキャッシュしない
eval "$(mise activate zsh)"

# git-wt
if command -v git-wt &> /dev/null; then
  cached_source git-wt git wt --init zsh
fi

# bun completion
[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"

# devbox completion (devbox 本体は macbook-provisioning の Brewfile のコメント参照: 別途 curl install)
if command -v devbox >/dev/null 2>&1; then
  cached_source devbox devbox completion zsh
fi

# yazi: 終了時に cd 先を引き継ぐラッパ (公式推奨)
function y() {
  local tmp="$(mktemp -t "yazi-cwd.XXXXXX")" cwd
  command yazi "$@" --cwd-file="$tmp"
  IFS= read -r -d '' cwd < "$tmp"
  [ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd"
  command rm -f -- "$tmp"
}

# ============================================================
# cmux: workspace の repo 単位自動グループ化
# ============================================================
# cmux 内の shell で ghq 管理 repo (~/src/<host>/<owner>/<repo>) に cd したら、
# 現在の workspace を「<owner頭文字>/<repo>」名の sidebar グループへ移動する。
# グループが無ければ repo root を anchor cwd として自動作成する。
# worktree (repo/.wt/<branch>) も前方一致で本体 repo のグループに入る。
# 自分だけのグループの anchor のまま別 repo へ cd したときは、グループ名を付け替える
# (行き先のグループが既にあれば自分のグループを畳んで合流する)。
function _cmux_auto_group() {
  [[ -n "${CMUX_WORKSPACE_ID}" ]] || return 0
  # socket が無い (cmux 停止中など) 間はキャッシュせず戻り、次の cd で再試行する
  [[ -S "${CMUX_SOCKET_PATH:-}" ]] || return 0
  command -v cmux > /dev/null || return 0
  command -v jq > /dev/null || return 0

  # src root は初回の呼び出しでのみ解決する。
  # この関数は shell 起動時にも呼ばれるので、`ghq root` (25ms) ではなく
  # 同じ設定源である git config (1ms 未満) を読む。~ は自前で展開する
  if [[ -z "${_cmux_auto_group_src_root:-}" ]]; then
    _cmux_auto_group_src_root="${GHQ_ROOT:-$(command git config --get ghq.root 2> /dev/null)}"
    _cmux_auto_group_src_root="${_cmux_auto_group_src_root:-${HOME}/src}"
    _cmux_auto_group_src_root="${_cmux_auto_group_src_root/#\~/${HOME}}"
  fi
  local src_root="${_cmux_auto_group_src_root}"

  # symlink 経由の cd も実パスで判定する
  local pwd_real="${PWD:A}"
  local rel="${pwd_real#"${src_root}"/}"
  [[ "${rel}" != "${pwd_real}" ]] || return 0
  local -a parts=("${(@s:/:)rel}")
  # gist.github.com 等 owner 階層が無いパスは対象外
  (( ${#parts} >= 3 )) || return 0
  local host="${parts[1]}" owner="${parts[2]}" repo="${parts[3]}"
  local repo_root="${src_root}/${host}/${owner}/${repo}"
  # ghq root 配下でも repo でないディレクトリは対象外
  [[ -e "${repo_root}/.git" ]] || return 0
  local group_name="${owner[1,1]}/${repo}"

  # 同一 repo 内の cd では何もしない
  [[ "${repo_root}" != "${_cmux_auto_group_last_root:-}" ]] || return 0
  _cmux_auto_group_last_root="${repo_root}"

  # cd をブロックしないようバックグラウンドで cmux API を叩く。
  # 複数 shell の同時起動でグループが重複作成されないよう flock で直列化し、
  # ロック取得後に状態を読み直してから add / create を決める
  (
    zmodload zsh/system 2> /dev/null || return 0
    local lockfile="${TMPDIR:-/tmp}/cmux-auto-group.lock"
    : >> "${lockfile}"
    zsystem flock -t 5 "${lockfile}" 2> /dev/null || return 0

    local groups_json
    groups_json="$(command cmux workspace group list --json --id-format both 2> /dev/null)" || return 0
    # 出力は "<action> <自グループ id> <移動先グループ id>" (使わない欄は -)
    local action own_id target_id
    read -r action own_id target_id < <(jq -r --arg ws "${CMUX_WORKSPACE_ID}" --arg name "${group_name}" '
      (first(.groups[]? | select(.anchor_workspace_id == $ws)) // null) as $own
      | (first(.groups[]? | select(.name == $name)) // null) as $g
      | if $own != null then
          # 他のメンバーを抱えた anchor は動かさない (移動するとそのグループの見出しが入れ替わる)
          if $own.name == $name or $own.member_count > 1 then "keep - -"
          # 自分だけのグループは、行き先が無ければ名前を付け替え、あれば畳んで合流する
          elif $g == null then "rename \($own.id) -"
          else "move \($own.id) \($g.id)"
          end
        elif $g == null then "create - -"
        elif ($g.member_workspace_ids | index($ws)) != null then "keep - -"
        else "add - \($g.id)"
        end' <<< "${groups_json}" 2> /dev/null) || return 0

    case "${action}" in
      rename)
        command cmux workspace group rename "${own_id}" --name "${group_name}" > /dev/null 2>&1
        ;;
      move)
        command cmux workspace group ungroup "${own_id}" > /dev/null 2>&1 &&
          command cmux workspace group add --group "${target_id}" --workspace "${CMUX_WORKSPACE_ID}" > /dev/null 2>&1
        ;;
      create)
        command cmux workspace group create --name "${group_name}" --cwd "${repo_root}" \
          --from "${CMUX_WORKSPACE_ID}" > /dev/null 2>&1
        ;;
      add)
        command cmux workspace group add --group "${target_id}" --workspace "${CMUX_WORKSPACE_ID}" > /dev/null 2>&1
        ;;
    esac
  ) &!
}

autoload -Uz add-zsh-hook
add-zsh-hook chpwd _cmux_auto_group
# repo cwd で直接開かれた新規 workspace も起動時に整理する。
# interactive 限定: `zsh -c 'source ~/.zshrc'` 等の検証コマンドが sidebar を書き換えないように
if [[ -o interactive ]]; then
  _cmux_auto_group
fi

# cmux 内蔵ブラウザの GitHub セッションが切れたら、Vivaldi の Cookie を取り込み直す。
# ソケットは既定の cmuxOnly のままなので、cmux 内の shell からだけ通る (launchd での定期実行はしない)
alias cmux-gh-cookies='cmux browser import --non-interactive --from vivaldi --domain github.com'
