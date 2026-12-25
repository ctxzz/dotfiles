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

# Check if Homebrew is installed
if ! has "brew"; then
    e_failure "error: Homebrew is required but not installed"
    e_header "Please run 10_brew.sh first"
    exit 1
fi

# Change to the directory containing Brewfile
builtin cd "$DOTPATH"/etc/init/osx/

if [ ! -f Brewfile ]; then
    e_failure "error: Brewfile not found: $PWD/Brewfile"
    exit 1
fi

# 導入済みのものは更新せず、自動の更新と片付けも止める
export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1

e_header "Checking packages in Brewfile..."
if brew bundle check --no-upgrade >/dev/null 2>&1; then
    e_success "All packages are already installed"
    exit 0
fi

e_header "Installing missing packages from Brewfile..."
brew bundle install --no-upgrade || e_warning "Some packages failed to install"

# 導入の終了コードではなく、不足が残っていないかで判定する（--verbose は不足を表示する）
e_header "Verifying installations..."
if ! brew bundle check --no-upgrade --verbose; then
    e_failure "Some packages in Brewfile are still missing (see above)"
    exit 1
fi

e_success "Homebrew bundle setup completed"
