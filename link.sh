#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SKIPPED="$(mktemp)"
IGNORED="$(mktemp)"
MISSING="$(mktemp)"
DRIFTED="$(mktemp)"
trap 'rm -f "$SKIPPED" "$IGNORED" "$MISSING" "$DRIFTED"' EXIT

# Claude Code の設定に、そのマシンでだけ足す設定（上乗せ）があれば合成して配る。
# 上乗せは特定のマシンの環境に合わせた設定なので、公開するこのリポジトリには置かない。
CLAUDE_OVERLAY="${CLAUDE_SETTINGS_OVERLAY:-${XDG_CONFIG_HOME:-$HOME/.config}/claude/settings.overlay.json}"
CLAUDE_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/claude-settings.sha256"

# --check: リンクを作らず、まだ $HOME に配られていないものを列挙して終わる。
# 配る条件をこのスクリプトの外に写すと、判定だけが古びて嘘をつくため、
# 検出も同じ walk の上に載せる。
MODE=link
[[ "${1:-}" == "--check" ]] && MODE=check

# git が無視しているファイルは $HOME に配らない。
# このリポジトリには追跡しないローカル専用の設定が置かれることがあり、
# それを配ると管理外のファイルが $HOME に増えてしまう。
(cd "$SCRIPT_DIR" && git ls-files --others --ignored --exclude-standard) > "$IGNORED" 2>/dev/null || true

function make_link () {
    src=$1
    dst=$2

    # $dst がシンボリックリンクでなく存在する場合はスキップ
    # （スキップされたファイルはこのリポジトリの管理から外れて内容が乖離するため、
    #   最後にまとめて警告する）
    if [[ -e $dst && ! -L $dst ]]; then
        [[ $MODE == check ]] && return 0
        echo "$dst already exists and is not a symbolic link. Skipping..."
        echo "$dst" >> "$SKIPPED"
        return 0
    fi

    # 実体を伴わないものだけを未作成として数える。実体があって
    # リンクでないものは上で除いてあり、人間が承知の上で置いている。
    if [[ $MODE == check ]]; then
        [[ -e $dst || -L $dst ]] || echo "$dst" >> "$MISSING"
        return 0
    fi
    # ディレクトリが存在しない場合は作成
    dirpath=$(dirname "$dst")
    [[ ! -d "$dirpath" ]] && mkdir -p "$dirpath"

    ln -fnsv "$src" "$dst"
    
    # If the destination is under "$HOME/.local/bin", add execution permission
    if [[ "$dst" == "$HOME/.local/bin"* ]]; then
        chmod +x "$dst"
    fi
}

# 共通の設定と上乗せを合成し、リンクではなく実ファイルとして書き出す。
# オブジェクトは再帰的に合わせ、配列は共通の後ろに上乗せの要素を足す（重複は足さない）。
# 合成した中身のハッシュを控え、次に書き出す前に照合する。違っていれば
# Claude Code や人が書き換えたものなので、上書きせずに知らせる。
function build_claude_settings () {
    src=$1
    dst=$2

    # リンクのまま残っていれば、上乗せはまだ反映されていない
    if [[ $MODE == check ]]; then
        [[ -e $dst && ! -L $dst ]] || echo "$dst" >> "$MISSING"
        return 0
    fi

    if [[ -e $dst && ! -L $dst ]]; then
        current=$(shasum -a 256 < "$dst" | cut -d' ' -f1)
        recorded=$(cat "$CLAUDE_STATE" 2>/dev/null || true)
        if [[ $current != "$recorded" ]]; then
            echo "$dst has changed since it was generated. Skipping..."
            echo "$dst" >> "$DRIFTED"
            return 0
        fi
    fi

    merged=$(jq -n --slurpfile base "$src" --slurpfile over "$CLAUDE_OVERLAY" '
        def merge(a; b):
            if (a | type) == "object" and (b | type) == "object" then
                reduce (b | keys_unsorted[]) as $k (a; .[$k] = merge(a[$k]; b[$k]))
            elif (a | type) == "array" and (b | type) == "array" then a + (b - a)
            elif b == null then a
            else b end;
        merge($base[0]; $over[0])')

    mkdir -p "$(dirname "$dst")" "$(dirname "$CLAUDE_STATE")"
    # リンクのまま書き込むと、リンク先のこのリポジトリのファイルが書き換わる
    rm -f "$dst"
    printf '%s\n' "$merged" > "$dst"
    shasum -a 256 < "$dst" | cut -d' ' -f1 > "$CLAUDE_STATE"
    echo "$src + $CLAUDE_OVERLAY -> $dst"
}

find "${SCRIPT_DIR}" \( -type f -o -type l \) | while read -r dotfile; do
    relpath="${dotfile#"$SCRIPT_DIR"/}"
    # 配るのはドットで始まる要素を含むものだけ。判定は SCRIPT_DIR からの相対パスで行う。
    # find の -path はパス全体に当たるため、チェックアウトの置き場自体にドット成分が
    # あると（例: ~/.local/share/... の worktree）リポジトリ内の全ファイルが一致する。
    [[ "$relpath" == .* || "$relpath" == */.* ]] || continue
    [[ "$dotfile" == "${SCRIPT_DIR}/.git"* ]] && continue
    [[ "$dotfile" == "${SCRIPT_DIR}/.github"* ]] && continue
    [[ "$dotfile" == "${SCRIPT_DIR}/.DS_Store" ]] && continue
    grep -qxF "${dotfile#"$SCRIPT_DIR"/}" "$IGNORED" && continue
    # karabiner はこのあとディレクトリごとリンクするので、配下は個別に扱わない
    [[ "$dotfile" == "${SCRIPT_DIR}/.config/karabiner"* ]] && continue

    if [[ "$relpath" == ".claude/settings.json" && -f "$CLAUDE_OVERLAY" ]]; then
        build_claude_settings "$dotfile" "${HOME}/${relpath}"
        continue
    fi

    make_link "$dotfile" "${HOME}/${dotfile#"$SCRIPT_DIR"/}"
done

# Karabiner-Elements はディレクトリごとシンボリックリンクを作成する（個別に作成すると上書きされる）
# https://karabiner-elements.pqrs.org/docs/manual/misc/configuration-file-path/
if [[ $MODE == check ]]; then
    [[ -e "$HOME/.config/karabiner" || -L "$HOME/.config/karabiner" ]] \
        || echo "$HOME/.config/karabiner" >> "$MISSING"
else
    ln -fns "${SCRIPT_DIR}/.config/karabiner" "$HOME/.config/karabiner"
fi

# 個人用スキルは udus122/skills にある。Claude はプラグインとして入れるので、
# Codex が読む ~/.agents/skills/ にだけリンクする。チェックアウトが無ければ何もしない。
SKILLS_REPO="${SKILLS_REPO:-$HOME/ws/ghq/github.com/udus122/skills}"
for skill in "$SKILLS_REPO"/plugins/*/skills/*/; do
    [[ -f "${skill}SKILL.md" ]] || continue
    skill="${skill%/}"
    make_link "$skill" "$HOME/.agents/skills/$(basename "$skill")"
done

if [[ $MODE == check ]]; then
    [[ -s "$MISSING" ]] || exit 0
    cat "$MISSING"
    exit 1
fi

if [[ -s "$SKIPPED" ]]; then
    echo
    echo "警告: 次のファイルは実体が存在するためリンクしませんでした。"
    echo "      このリポジトリの管理外にあり、変更が差分として追えません。"
    sed 's/^/      /' "$SKIPPED"
fi

if [[ -s "$DRIFTED" ]]; then
    echo
    echo "警告: 次のファイルは合成した後に書き換えられているため、上書きしませんでした。"
    echo "      残したい変更は、このリポジトリか上乗せ（$CLAUDE_OVERLAY）に移してから"
    echo "      ファイルを消して、もう一度実行してください。"
    sed 's/^/      /' "$DRIFTED"
fi
