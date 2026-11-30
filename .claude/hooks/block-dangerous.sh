#!/usr/bin/env bash
set -u

if ! command -v jq >/dev/null 2>&1; then
  echo "ブロックされました: Hook の実行に jq が必要です" >&2
  exit 2
fi

INPUT="$(cat)"
COMMAND="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"

deny() {
  echo "ブロックされました: $1" >&2
  echo "コマンド: $COMMAND" >&2
  exit 2
}

echo "$COMMAND" | grep -qiE 'rm\s+-[a-z]*(rf|fr)[a-z]*' && deny "破壊的削除"
echo "$COMMAND" | grep -qE 'git\s+push\s+.*(-f\b|--force\b|--force-with-lease\b)' && deny "強制 push"
echo "$COMMAND" | grep -qE 'git\s+reset\s+--hard\b' && deny "git reset --hard"
echo "$COMMAND" | grep -qE 'git\s+clean\s+-[a-z]*[fd][a-z]*' && deny "git clean"
echo "$COMMAND" | grep -qE -- '--no-(verify|gpg-sign)\b' && deny "コミット検査の迂回"

exit 0
