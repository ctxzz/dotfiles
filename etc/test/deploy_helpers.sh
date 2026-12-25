#!/bin/bash
# make deploy / clean / uninstall のテストで共有する補助関数。source して使う
# （DOTPATH が設定済みであること）。

# run_make REPO HOME_DIR ARGS...
# 環境変数を引き継がずに make を呼ぶ。HOME はコマンドラインでも指定する。
# 「make HOME=/some/path test」のように起動されると、MAKEFLAGS で伝わる HOME が
# シェルで設定した HOME より優先されるためである。
run_make() {
    local repo="$1" home="$2"; shift 2
    env -i PATH="$PATH" HOME="$home" make -s --no-print-directory -C "$repo" HOME="$home" "$@"
}

# list_dotfiles REPO: Makefile の DOTFILES を 1 行 1 件で出力する
# （list-links のうち、配置先が HOME の直下にあるもの）
list_dotfiles() {
    run_make "$1" /home-dir list-links | awk -F '\t' '{
        name = substr($3, length("/home-dir/") + 1)
        if (index(name, "/") == 0) print name
    }'
}
