#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/link.sh

ERR=0
export ERR
#
# -- END

# etc/lib/link.sh（link_state）のテスト。一時ディレクトリだけを使う。
# 各 unit の番号は docs/design/01-doctor.md 15.2 節の L-01 〜 L-09 に対応する。

TMP=""

setup() {
    TMP="$(mktemp -d)"
    echo "src" > "$TMP/src"
    echo "other" > "$TMP/other"
}

teardown() {
    [ -n "$TMP" ] && [ -d "$TMP" ] && rm -rf "$TMP"
    TMP=""
}

# expect WANT SRC DST DESCRIPTION
expect() {
    local got rc=0
    got="$(link_state "$2" "$3")" || rc=$?
    if [ "$got" = "$1" ] && [ "$rc" -eq 0 ]; then
        e_success "$4: $1"
    else
        e_failure "$4: 期待 $1 / 実際 ${got}（戻り値 ${rc}）"
        ERR=1
    fi
}

unit1() {
    e_header "L-01: SRC へのリンク"
    setup
    ln -s "$TMP/src" "$TMP/dst"
    expect ok "$TMP/src" "$TMP/dst" "SRC へのリンク"
    teardown
}

unit2() {
    e_header "L-02: DST が存在しない"
    setup
    expect missing "$TMP/src" "$TMP/dst" "DST なし"
    teardown
}

unit3() {
    e_header "L-03: 壊れたリンク"
    setup
    ln -s "$TMP/none" "$TMP/dst"
    expect broken "$TMP/src" "$TMP/dst" "存在しないパスへのリンク"
    teardown
}

unit4() {
    e_header "L-04: 別のファイルへのリンク"
    setup
    ln -s "$TMP/other" "$TMP/dst"
    expect foreign "$TMP/src" "$TMP/dst" "別ファイルへのリンク"
    teardown
}

unit5() {
    e_header "L-05: 実ファイル、実ディレクトリ"
    setup
    mkdir "$TMP/dir"
    expect conflict "$TMP/src" "$TMP/other" "実ファイル"
    expect conflict "$TMP/src" "$TMP/dir" "実ディレクトリ"
    teardown
}

unit6() {
    e_header "L-06: SRC が存在しない"
    setup
    ln -s "$TMP/none" "$TMP/dst"
    expect src_missing "$TMP/none" "$TMP/dst" "SRC なし（DST は壊れたリンク）"
    expect src_missing "$TMP/none" "$TMP/other" "SRC なし（DST は実ファイル）"
    teardown
}

unit7() {
    e_header "L-07: SRC がリンク経由のパス"
    setup
    mkdir "$TMP/real"
    echo "x" > "$TMP/real/file"
    ln -s "$TMP/real" "$TMP/alias"
    ln -s "$TMP/real/file" "$TMP/dst"
    expect ok "$TMP/alias/file" "$TMP/dst" "実体が同じリンク"
    teardown
}

unit8() {
    e_header "L-08: 空白を含むパス"
    setup
    local d="$TMP/a b"
    mkdir "$d"
    echo "x" > "$d/s rc"
    ln -s "$d/s rc" "$d/o k"
    ln -s "$d/no ne" "$d/bro ken"
    ln -s "$TMP/other" "$d/for eign"
    echo "y" > "$d/con flict"
    expect ok "$d/s rc" "$d/o k" "空白を含むパス"
    expect broken "$d/s rc" "$d/bro ken" "空白を含むパス"
    expect foreign "$d/s rc" "$d/for eign" "空白を含むパス"
    expect conflict "$d/s rc" "$d/con flict" "空白を含むパス"
    expect missing "$d/s rc" "$d/mis sing" "空白を含むパス"
    expect src_missing "$d/no ne" "$d/o k" "空白を含むパス"
    teardown
}

unit9() {
    e_header "L-09: ファイルシステムを変更しない"
    setup
    ln -s "$TMP/src" "$TMP/ok"
    ln -s "$TMP/none" "$TMP/broken"
    ln -s "$TMP/other" "$TMP/foreign"
    local before after name
    # -a だと .. （共有の一時ディレクトリ）も出力され、他のプロセスの影響を受ける
    before="$(ls -lAR "$TMP")"
    for name in ok broken foreign other missing; do
        link_state "$TMP/src" "$TMP/$name" >/dev/null
    done
    link_state "$TMP/none" "$TMP/ok" >/dev/null
    after="$(ls -lAR "$TMP")"
    if [ "$before" = "$after" ]; then
        e_success "実行の前後で変化しない"
    else
        e_failure "ディレクトリの内容が変わった"
        ERR=1
    fi
    teardown
}

main() {
    unit1
    unit2
    unit3
    unit4
    unit5
    unit6
    unit7
    unit8
    unit9

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての link_state テストが成功しました"
    else
        e_failure "一部の link_state テストが失敗しました"
    fi
}

main
exit "$ERR"
