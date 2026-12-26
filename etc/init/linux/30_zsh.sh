#!/bin/bash

# zsh の確認スクリプト (Linux)
# zsh は 10_install.sh だけが導入する。ここでは、あることを確かめるだけにする。
# ログインシェルの変更は make login-shell（etc/init/login_shell.sh）が行う。

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

. "$DOTPATH"/etc/lib/vital.sh

if ! is_linux; then
    e_failure "error: this script is only supported on Linux"
    exit 1
fi

if ! has "zsh"; then
    e_failure "zsh がありません。10_install.sh の結果を確認してください"
    exit 1
fi

e_success "zsh: already installed"
e_success "ログインシェルを zsh に変えるには、make login-shell を実行してください"
