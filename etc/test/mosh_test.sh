#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが未設定の場合はスクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# zsh が無い環境ではスキップ（mosh/tmux 関連は zsh 関数のため）
test_require zsh "mosh テスト" || exit "$ERR"

FUNCS="$DOTPATH/.zsh/10_functions.zsh"

# zsh は、利用者の .zshenv を読まないよう、必ず -f を付けて実行する

# bash から zsh 関数 _is_mosh_proc を実行し、終了コードを返す
# （assert_true/assert_false に "$@" 経由で渡すため shellcheck からは間接呼び出し）
# shellcheck disable=SC2317,SC2329
is_mosh_proc() {
    zsh -f -c 'source "$1"; _is_mosh_proc "$2"' _ "$FUNCS" "$1"
}

assert_true() {
    local desc="$1"; shift
    if "$@"; then
        e_success "$desc"
    else
        e_failure "$desc"
        ERR=1
    fi
}

assert_false() {
    local desc="$1"; shift
    if "$@"; then
        e_failure "$desc"
        ERR=1
    else
        e_success "$desc"
    fi
}

# mosh-server を示すコマンド名は真と判定される（basename / フルパス両対応）
unit1() {
    e_header "_is_mosh_proc: mosh-server を検出する"
    assert_true  "basename 'mosh-server' を検出"        is_mosh_proc "mosh-server"
    assert_true  "フルパスの mosh-server を検出"         is_mosh_proc "/opt/homebrew/bin/mosh-server"
    assert_true  "引数付き mosh-server を検出"           is_mosh_proc "mosh-server new -s"
}

# mosh 以外のプロセス名は偽と判定される（誤発動しない）
unit2() {
    e_header "_is_mosh_proc: mosh 以外では発動しない"
    assert_false "zsh では発動しない"                    is_mosh_proc "zsh"
    assert_false "sshd では発動しない"                   is_mosh_proc "sshd"
    assert_false "login では発動しない"                  is_mosh_proc "login"
    assert_false "空文字では発動しない"                  is_mosh_proc ""
}

# bash から zsh 関数 _mosh_tmux_autoattach を実行し、続けて REACHED を出力する
autoattach() {
    zsh -f -c 'source "$1"; _mosh_tmux_autoattach; echo REACHED' _ "$FUNCS" 2>/dev/null
}

# 非対話シェルでは _mosh_tmux_autoattach は何もしない（exec しない）。
# exec されると後続の echo に到達しないことを利用して検証する。
unit3() {
    e_header "_mosh_tmux_autoattach: 非対話では no-op（exec しない）"
    local out
    out="$(autoattach)"
    if [ "$out" = "REACHED" ]; then
        e_success "非対話シェルでは tmux に exec せず処理が継続する"
    else
        e_failure "非対話シェルで exec された/到達できなかった (out=$out)"
        ERR=1
    fi
}

# 呼び出し元の .zshenv は、任意のコマンドを実行できる
unit4() {
    e_header "利用者の zsh の設定を読まない"
    local base
    base="$(mktemp -d "${TMPDIR:-/tmp}/mosh-test.XXXXXX")" || exit 1
    printf ': > %q\n' "$base/zshenv-was-read" > "$base/.zshenv"
    assert_true "mosh-server を検出" env_is_mosh_proc "$base"
    ZDOTDIR="$base" HOME="$base" autoattach > /dev/null
    assert_true ".zshenv を読まない" [ ! -e "$base/zshenv-was-read" ]
    rm -rf "${base:?}"
}
# shellcheck disable=SC2317,SC2329
env_is_mosh_proc() { ZDOTDIR="$1" HOME="$1" is_mosh_proc mosh-server; }

# メイン処理
main() {
    unit1
    unit2
    unit3
    unit4

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての mosh テストが成功しました"
    else
        e_failure "一部の mosh テストが失敗しました"
    fi
}

main
exit "$ERR"
