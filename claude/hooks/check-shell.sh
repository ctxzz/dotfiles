#!/bin/bash
# Claude Code の PostToolUse hook。Write / Edit で書かれたシェルスクリプトを検査する。
# 設計: docs/design/02a-claude-settings.md 3.1 節
#
# 標準入力: hook の JSON（.tool_input.file_path を使う）
# 終了コード: 0 は問題なし、または検査の対象外（何も出さない）。
#             2 は問題あり。標準エラーの内容が Claude に伝わる。
#
# この hook は sandbox の外で、利用者の権限で動く。入力から取り出した値を
# コマンドの文字列に埋め込まず、必ず引用符の中の変数として渡すこと。
# macOS の bash 3.2 で動くように書く。

command -v jq >/dev/null 2>&1 || exit 0

# パスの検証は jq の中で行う。コマンド置換は末尾の改行を取り除くため、シェルに
# 渡したあとでは、改行で終わるパスを見分けられない。
path="$(jq -rs '
    if length == 1 and (.[0] | type) == "object" then .[0].tool_input.file_path? else empty end
    | select(type == "string" and length > 0)
    | select(explode | all(. != 0 and . != 10 and . != 13))
' 2>/dev/null)" || exit 0
[ -n "$path" ] || exit 0
[ -f "$path" ] || exit 0

report=""

# run_check CMD ARGS...: CMD が PATH にあれば実行し、失敗したら出力を report に足す
run_check() {
    local out
    command -v "$1" >/dev/null 2>&1 || return 0
    out="$("$@" 2>&1)" && return 0
    report="${report}[$1]"$'\n'"${out}"$'\n'
}

case "$path" in
    *.sh|*.bash)
        run_check bash -n -- "$path"
        run_check shellcheck --severity=warning -- "$path"
        ;;
    *.zsh)
        run_check zsh -n -- "$path"
        ;;
esac

[ -n "$report" ] || exit 0
printf 'シェルスクリプトの検査で問題が見つかりました: %s\n%s' "$path" "$report" >&2
exit 2
