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

# 取得済みの zinit を、固定したコミットにそろえる。警告は出すが、make init は失敗にしない
bash "$DOTPATH"/etc/init/zinit_sync.sh || e_warning "zinit の確認が、途中で止まりました"
