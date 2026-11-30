#!/usr/bin/env bash
# 破壊的なコマンドを止めるフックを、代表的なコマンドに対する許可/拒否の表で点検する。
#
# フックは正規表現でコマンド文字列を見るだけなので、似た形の正当なコマンド
# （--follow-tags、rm -r、git clean -n）を巻き込みやすい。止める側と通す側を対で残す。
#
#   tools/test-block-dangerous.sh
set -uo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
HOOK="$REPO/.claude/hooks/block-dangerous.sh"

pass=0
fail=0

check() {  # check <allow|deny> <desc> <cmd>
  local expect="$1" desc="$2" cmd="$3" code got
  printf '%s' "$cmd" | jq -Rs '{tool_input: {command: .}}' | bash "$HOOK" >/dev/null 2>&1
  code=$?
  case "$code" in
    0) got=allow ;;
    2) got=deny ;;
    *) printf 'ERR  %s\n       フックが異常終了: exit %s\n' "$desc" "$code"; fail=$((fail + 1)); return ;;
  esac
  if [ "$got" = "$expect" ]; then
    pass=$((pass + 1))
  else
    printf 'NG   %s\n       期待 %s / 実際 %s\n       cmd: %s\n' "$desc" "$expect" "$got" "$cmd"
    fail=$((fail + 1))
  fi
}

# 止めるもの
check deny "再帰の強制削除"                    'rm -rf build'
check deny "オプションの順が逆でも止める"      'rm -fr build'
check deny "大文字の R でも止める"             'rm -Rf build'
check deny "強制 push（--force）"              'git push --force origin main'
check deny "強制 push（-f）"                   'git push origin -f'
check deny "強制 push（--force-with-lease）"   'git push --force-with-lease origin feature'
check deny "作業ツリーの変更を捨てる reset"    'git reset --hard HEAD~1'
check deny "追跡外のファイルを消す clean"      'git clean -fd'
check deny "コミット前の検査を飛ばす"          'git commit --no-verify -m wip'
check deny "署名を飛ばす"                      'git commit --no-gpg-sign -m wip'

# 通すもの
check allow "ファイル1つの削除"                'rm build/output.txt'
check allow "強制なしの再帰削除"               'rm -r build'
check allow "通常の push"                      'git push origin main'
check allow "タグを伴う push"                  'git push --follow-tags origin main'
check allow "変更を残す reset"                 'git reset --soft HEAD~1'
check allow "消す対象を表示するだけの clean"   'git clean -n'
check allow "通常のコミット"                   'git commit -m "fix: typo"'
check allow "Go のテスト"                      'go test ./...'

printf '\n%s 件中 %s 件が期待どおり' "$((pass + fail))" "$pass"
if [ "$fail" -gt 0 ]; then
  printf '（%s 件が不一致）\n' "$fail"
  exit 1
fi
printf '\n'
