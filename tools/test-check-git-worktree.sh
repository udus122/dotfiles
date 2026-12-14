#!/usr/bin/env bash
# worktree の作成先を ~/ws/worktrees に限るフックを、許可/拒否の表で点検する。
#
# 作成先は cd や git -C を挟んだ相対パスで渡されることが多い。解決を誤ると、
# リポジトリ配下への作成を見落とすか、正しい置き場への作成を止める。
#
#   tools/test-check-git-worktree.sh
set -uo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
HOOK="$REPO/.claude/hooks/check-git-worktree.sh"

# フックは $HOME/ws/worktrees を置き場とみなす。実在しなくてよい
export HOME=/home/tester
R=/home/tester/ws/ghq/github.com/o/r

pass=0
fail=0

check() {  # check <allow|deny> <desc> <cwd> <cmd>
  local expect="$1" desc="$2" cwd="$3" cmd="$4" out got
  out=$(printf '%s' "$cmd" | jq -Rs --arg cwd "$cwd" '{tool_input: {command: .}, cwd: $cwd}' | bash "$HOOK" 2>&1)
  if [ $? -ne 0 ]; then
    printf 'ERR  %s\n       %s\n' "$desc" "$out"; fail=$((fail + 1)); return
  fi
  got=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "allow"' 2>/dev/null)
  got=${got:-allow}
  if [ "$got" = "$expect" ]; then
    pass=$((pass + 1))
  else
    printf 'NG   %s\n       期待 %s / 実際 %s\n       cmd: %s\n' "$desc" "$expect" "$got" "$cmd"
    fail=$((fail + 1))
  fi
}

# 止めるもの
check deny "リポジトリ配下の相対パス"            "$R" 'git worktree add .claude/worktrees/x -b foo'
check deny "cd してから相対パス"                  /tmp "cd $R && git worktree add .worktrees/a"
check deny "-C の場所から解決する"                "$HOME/ws/worktrees" "git -C $R worktree add r/y"
check deny ".. で置き場から抜ける"                "$R" 'git worktree add ~/ws/worktrees/../tmp/x'

# 通すもの
check allow "置き場への作成"                      "$R" 'git worktree add -b feat/x ~/ws/worktrees/r/feat-x origin/main'
check allow "-C からの相対パスで置き場に入る"     "$HOME" "git -C $R worktree add ../../../../worktrees/r/z"
check allow "-b の値を作成先と取り違えない"       "$R" 'git worktree add -b .worktrees/x ~/ws/worktrees/r/x'
check allow '"$HOME" で書いた作成先'              "$R" 'git worktree add "$HOME/ws/worktrees/r/b"'
check allow '${HOME} で書いた作成先'              "$R" 'git worktree add ${HOME}/ws/worktrees/r/b'
check allow "引用符付きの cd"                     /tmp "cd \"$R\" && git worktree add ../../../../worktrees/r/b"
check allow "引用符付きの -C"                     /tmp "git -C '$R' worktree add ../../../../worktrees/r/b"
check deny '"$HOME" で書いてもリポジトリ配下は止める' "$R" 'git worktree add "$HOME/ws/ghq/github.com/o/r/.worktrees/b"'
check allow "worktree add 以外"                  "$R" 'git worktree list'
check allow "引用符の中の文字列では止めない"      "$R" 'gh pr create --body "git worktree add .worktrees/x"'

echo "成功 $pass / 失敗 $fail"
[ "$fail" -eq 0 ]
