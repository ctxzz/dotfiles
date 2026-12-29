#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが未設定の場合はスクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# fzf の入れ方（.zsh/60_zinit.zsh）のテスト。課題は docs/design/00-roadmap.md の Z-3。

ZINIT_FILE="$DOTPATH/.zsh/60_zinit.zsh"

# check DESCRIPTION COMMAND...
check() {
    local desc="$1"; shift
    if "$@"; then
        e_success "$desc"
    else
        e_failure "$desc"
        ERR=1
    fi
}

# check で間接的に呼ぶ
# shellcheck disable=SC2317,SC2329
is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }

# fzf_ices FILE: FILE の zinit light "junegunn/fzf" ごとに、直前の zinit ice の行を出力する
fzf_ices() {
    awk '
        /^[[:space:]]*#/ { next }
        /zinit ice / { ice = $0; next }
        /zinit light "junegunn\/fzf"/ { print ice }
        /zinit light / { ice = "" }
    ' "$1"
}

zinit_checks() {
    e_header "FZ-01: zinit からは fzf-tmux だけを使う（Z-3）"
    check "junegunn/fzf は 1 回だけ、fzf-tmux のために読み込む" \
        is_equal "$(fzf_ices "$ZINIT_FILE")" 'zinit ice as"program" pick"bin/fzf-tmux"'
    check "リリースのバイナリを取得する指定（gh-r）が無い" \
        is_equal "$(grep -v '^[[:space:]]*#' "$ZINIT_FILE" | grep -c 'gh-r' || :)" 0
}

zinit_checks

if [ "$ERR" -eq 0 ]; then
    e_success "すべての fzf の設定のテストが成功しました"
else
    e_failure "一部の fzf の設定のテストが失敗しました"
fi
exit "$ERR"
