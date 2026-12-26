#!/bin/bash

# Homebrew のパッケージと mise のツールを更新する（make upgrade）。
# make init と make install からは呼ばない。sudo は使わず、入力も求めない。
# 設計: docs/design/05a-init-upgrade.md 3.8 節

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# DOTPATH が未定義の場合、スクリプトの場所から推測する
if [ -z "${DOTPATH:-}" ]; then
    DOTPATH="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/brew.sh

# run_step COMMAND ARGS...: 実行し、失敗したら、あとの手順を実行せずに止める
run_step() {
    e_header "$*"
    if ! "$@"; then
        e_failure "失敗したため、中止します: $*"
        exit 1
    fi
}

upgrade_brew() {
    local rc=0
    find_brew_prefix || rc=$?
    # 2 は DOTFILES_BREW_PREFIX の誤り（理由は find_brew_prefix が表示する）
    if [ "$rc" -eq 2 ]; then exit 1; fi
    if ! has "brew"; then
        if [ "$rc" -ne 0 ]; then
            e_failure "Homebrew が見つかりません。先に make init を実行してください"
            exit 1
        fi
        activate_brew || exit 1
    fi
    run_step brew update
    run_step brew upgrade
    run_step brew cleanup
}

# サーバーとして使うマシンで、システム全体の更新を始めないため、案内だけを行う
show_linux_packages() {
    e_header "OS のパッケージは更新しません。更新する場合は、次のコマンドを実行してください"
    if has "apt-get"; then
        echo "    sudo apt-get update && sudo apt-get upgrade"
    elif has "dnf"; then
        echo "    sudo dnf upgrade"
    elif has "pacman"; then
        echo "    sudo pacman -Syu"
    else
        echo "    （使っているパッケージマネージャーの更新コマンド）"
    fi
}

case "$(get_os)" in
    osx)
        upgrade_brew
        ;;
    linux)
        show_linux_packages
        # mise の公式インストーラの導入先。PATH に無いことがある
        if ! has "mise" && [ -x "$HOME/.local/bin/mise" ]; then
            export PATH="$HOME/.local/bin:$PATH"
        fi
        ;;
    *)
        e_failure "make upgrade は macOS と Linux だけに対応しています"
        exit 1
        ;;
esac

if has "mise"; then
    run_step mise upgrade
else
    e_warning "mise が見つからないため、mise のツールの更新を飛ばします"
fi

e_success "更新が完了しました。make doctor で状態を確かめてください"
