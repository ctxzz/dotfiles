#!/bin/bash

# Stop script if errors occur
trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# Load vital library that is most important and
# constructed with many minimal functions
# For more information, see etc/README.md
. "$DOTPATH"/etc/lib/vital.sh

# OS detection function
is_osx() {
    [ "$(get_os)" = "osx" ]
}

# This script is only supported with OS X
if ! is_osx; then
    e_failure "error: this script is only supported with macOS"
    exit 1
fi

# zsh の導入だけを行う。/etc/shells とログインシェルは変更しない（make login-shell の役割）。
if has "zsh"; then
    e_success "zsh: already installed"
else
    if ! has "brew"; then
        e_failure "error: Homebrew is required but not installed"
        e_header "Please install Homebrew first: https://brew.sh"
        exit 1
    fi
    e_header "Installing zsh with Homebrew"
    brew install zsh
    if ! has "zsh"; then
        e_failure "error: zsh installation failed"
        exit 1
    fi
    e_success "zsh installation completed successfully"
fi

echo "ログインシェルを zsh に変えるには、make login-shell を実行してください。"

# 取得済みの zinit を、固定したコミットにそろえる。警告は出すが、make init は失敗にしない
bash "$DOTPATH"/etc/init/zinit_sync.sh || e_warning "zinit の確認が、途中で止まりました"
