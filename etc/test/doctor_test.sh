#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh

ERR=0
export ERR
#
# -- END

# make doctor（etc/doctor/）と make list-links のテスト。
# 番号（T-NN）は docs/design/01-doctor.md 15.3 節に対応する。
# 実 $HOME と実際のツールには触れない。HOME は一時ディレクトリに差し替え、
# 外部コマンドはスタブ（呼び出しを calls.log に記録する）に置き換える。

DOTPATH="$(cd "$DOTPATH" && pwd)"

ok() {
    e_success "$1"
}

ng() {
    e_failure "$1"
    ERR=1
}

unit24() {
    e_header "T-24: make list-links"
    local out kind src dst rest bad=0 n=0 want
    ok "make: $(make --version | sed -n 1p)"
    out="$(cd "$DOTPATH" && make -s --no-print-directory list-links)" || ng "make list-links が失敗した"
    while IFS=$'\t' read -r kind src dst rest; do
        n=$((n + 1))
        case "$kind" in
            file|skill) ;;
            *) bad=1 ;;
        esac
        if [ -z "$src" ] || [ -z "$dst" ] || [ -n "$rest" ]; then
            bad=1
        fi
    done < <(printf '%s\n' "$out")
    if [ "$bad" -eq 0 ]; then
        ok "$n 行すべてがタブ区切りの 3 フィールド"
    else
        ng "形式が不正な行がある"
        printf '%s\n' "$out" | e_indent 6
    fi
    for want in .zshrc claude/settings.json nvim; do
        if printf '%s\n' "$out" | grep -q "	$DOTPATH/$want	"; then
            ok "対象に含まれる: $want"
        else
            ng "対象に含まれない: $want"
        fi
    done
}

main() {
    unit24

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての doctor テストが成功しました"
    else
        e_failure "一部の doctor テストが失敗しました"
    fi
}

main
exit "$ERR"
