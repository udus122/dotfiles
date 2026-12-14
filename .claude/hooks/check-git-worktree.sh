#!/bin/bash
# git worktree add の作成先を ~/ws/worktrees の下に限る。
# リポジトリの中（.claude/worktrees や .worktrees）に作ると、node_modules ごと
# リポジトリ単位で散らばり、どこに何があるか分からないままディスクを占める。
#
# 判定は check-git-push.sh と同じく、複合コマンドを実行単位に割り、
# git worktree add を実行する単位だけを、その引数に限って検査する。
set -euo pipefail
input=$(cat)
cmd=$(echo "$input" | jq -r '.tool_input.command // empty')
[ -n "$cmd" ] || exit 0
cwd=$(echo "$input" | jq -r '.cwd // empty')
[ -n "$cwd" ] || cwd="$PWD"

root="$HOME/ws/worktrees"

deny() {
  jq -n --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

# ヒアドキュメント本体はシェルが実行しないデータなので落とす（check-git-push.sh と同じ）。
strip_heredocs() {
  awk '
    {
      if (skip) {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        if (line == term) skip = 0
        next
      }
      if (match($0, /<<-?[[:space:]]*[\047\042]?[A-Za-z_][A-Za-z0-9_]*[\047\042]?/)) {
        tok = substr($0, RSTART, RLENGTH)
        sub(/^<<-?[[:space:]]*/, "", tok)
        gsub(/[\047\042]/, "", tok)
        if ($0 !~ /(^|[|&;[:space:](])(bash|sh|zsh|ksh|dash)([[:space:]]|$)/) {
          term = tok
          skip = 1
        }
      }
      print
    }
  '
}

split_segments() {
  sed -E 's/(&&|\|\||;|\|)/\
/g'
}

# 相対パスを base から解決し、. と .. を畳む。パスはまだ存在しないので realpath は使えない。
unquote() {  # unquote <word>
  local w="$1"
  w="${w%\"}"; w="${w#\"}"; w="${w%\'}"; w="${w#\'}"
  printf '%s' "$w"
}

# 引用符を外し、~ と $HOME を展開する。エージェントは "$HOME/ws/..." の形でもパスを書く。
expand() {  # expand <word>
  local w
  w=$(unquote "$1")
  w="${w/#\~/$HOME}"
  w="${w/#\$\{HOME\}/$HOME}"
  w="${w/#\$HOME/$HOME}"
  printf '%s' "$w"
}

normalize() {  # normalize <path> <base>
  local p base
  p=$(expand "$1")
  base=$(expand "$2")
  case "$p" in /*) ;; *) p="$base/$p" ;; esac
  python3 -c 'import os,sys; print(os.path.normpath(sys.argv[1]))' "$p"
}

segments=$(printf '%s\n' "$cmd" | strip_heredocs | split_segments)
dir="$cwd"

while IFS= read -r seg; do
  if [[ "$seg" =~ ^[[:space:]]*cd[[:space:]]+([^[:space:]]+) ]]; then
    dir=$(normalize "${BASH_REMATCH[1]}" "$dir")
    continue
  fi

  # 単位の先頭が git のものだけを見る。引用符の中の文字列（PR 本文など）に現れた語では止めない。
  [[ "$seg" =~ ^[[:space:]]*git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?worktree[[:space:]]+add([[:space:]]|$) ]] || continue

  run_dir="$dir"
  c=$(printf '%s' "$seg" | sed -nE 's/.*git[[:space:]]+-C[[:space:]]+([^[:space:]]+).*/\1/p')
  [ -n "$c" ] && run_dir=$(normalize "$c" "$dir")

  args=$(printf '%s' "$seg" | sed -E 's/.*worktree[[:space:]]+add//')

  # 値を取るフラグ（-b/-B <branch>、--reason <text>）の次の語を飛ばし、最初の位置引数を作成先とする。
  path="" skip=0
  for tok in $args; do
    tok=$(unquote "$tok")
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case "$tok" in
      -b|-B|--reason) skip=1; continue ;;
      -*) continue ;;
    esac
    path="$tok"
    break
  done
  [ -n "$path" ] || continue

  abs=$(normalize "$path" "$run_dir")
  case "$abs" in
    "$root"/*) ;;
    *) deny "worktree は ~/ws/worktrees/<repo>/<branch> に作ること（指定された作成先: ${abs}）" ;;
  esac
done <<< "$segments"

exit 0
