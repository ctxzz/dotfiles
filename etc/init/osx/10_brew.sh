#!/bin/bash

# Stop script if errors occur
trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# Load vital library that is most important and
# constructed with many minimal functions
# For more information, see etc/README.md
. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/brew.sh

# OS detection function
is_osx() {
    [ "$(get_os)" = "osx" ]
}

# This script is only supported with OS X
if ! is_osx; then
    e_failure "error: this script is only supported with macOS"
    exit 1
fi

# Check if Homebrew is already installed
# 導入済みなら何もしない。更新は make init の役割ではなく、診断は make doctor が行う。
brew_rc=0
find_brew_prefix || brew_rc=$?
if [ "$brew_rc" -eq 2 ]; then
    exit 1
fi
if [ "$brew_rc" -eq 0 ] || has "brew"; then
    e_success "Homebrew: already installed"
    exit 0
fi

# Check for required dependencies
if ! has "curl"; then
    e_failure "error: curl is required for Homebrew installation"
    exit 1
fi

# Install Homebrew
# インストーラは、取得できたことを確かめてから実行する。bash -c "$(curl ...)" の形では、
# curl が失敗しても空のスクリプトが実行され、失敗が見えない。
installer=""
cleanup_installer() {
    if [ -n "$installer" ]; then rm -f "$installer"; fi
}
trap cleanup_installer EXIT
installer="$(mktemp "${TMPDIR:-/tmp}/dotfiles-brew-install.XXXXXXXX")"

e_header "Installing Homebrew..."
if ! curl -fsSL -o "$installer" https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh \
    || [ ! -s "$installer" ]; then
    e_failure "Failed to download the Homebrew installer"
    exit 1
fi
if ! NONINTERACTIVE=1 /bin/bash "$installer"; then
    e_failure "Failed to install Homebrew"
    exit 1
fi

# NOTE: ~/.zprofile や ~/.zshrc には追記しない。zsh では .zsh/00_base.zsh が
# brew shellenv を実行する。deploy 後の ~/.zshrc はこのリポジトリへのリンクで、
# 追記するとリポジトリのファイルを書き換えてしまう。

# Verify installation
if ! find_brew_prefix || ! activate_brew || ! has "brew"; then
    e_failure "error: Homebrew installation failed"
    exit 1
fi

# Install essential formulae
e_header "Installing essential formulae..."
brew install git || e_warning "Failed to install git"

e_success "Homebrew installation completed successfully"
