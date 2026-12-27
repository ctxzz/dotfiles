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

# show_upgrade_failure: brew upgrade が失敗したときの案内
show_upgrade_failure() {
    e_failure "brew upgrade が失敗したため、中止します。mise upgrade は実行していません"
    echo "    空き容量が原因の場合は、次のコマンドでキャッシュをすべて消せます"
    echo "        brew cleanup --prune=all"
    echo "    原因を取り除いたあと、make upgrade をやり直してください"
}

# homebrew_zsh_version: Homebrew の zsh の版を出力する。無いか、調べられなければ、何も出力しない
homebrew_zsh_version() {
    local out
    out="$(brew list --versions zsh 2>/dev/null)" || return 0
    printf '%s\n' "${out#zsh }"
}

# show_zsh_notice: zsh の版が変わっていたら、シェルを開き直すよう案内する。
# 途中で失敗した場合も案内するため、EXIT の trap から呼ぶ。終了コードは変えない
ZSH_BEFORE=""
show_zsh_notice() {
    local after
    [ -n "$ZSH_BEFORE" ] || return 0
    after="$(homebrew_zsh_version)"
    if [ -z "$after" ] || [ "$after" = "$ZSH_BEFORE" ]; then return 0; fi
    e_warning "zsh が更新されました: $ZSH_BEFORE → $after"
    echo "    開いているターミナルを開き直してください"
    echo "    tmux を使っている場合は、tmux のサーバーも古い環境を持っているので、"
    echo "    作業を保存して tmux kill-server を実行したあとに、開き直してください"
    echo "    開き直さないと、関数が見つからないというエラーが出ることがあります"
}

# 片付けは更新の前後に行う。前の片付けは、更新に使える容量を増やすためである。後の片付けは、
# 容量不足で更新に失敗したときに飛ばさないよう、更新の成否にかかわらず実行する。
# キャッシュをすべて消すかどうか（--prune=all）は、利用者が決める。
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
    e_header "brew cleanup（更新の前）"
    brew cleanup || e_warning "更新の前の片付けに失敗しました。更新は続けます: brew cleanup"
    ZSH_BEFORE="$(homebrew_zsh_version)"
    trap show_zsh_notice EXIT
    e_header "brew upgrade"
    if ! brew upgrade; then
        e_header "brew cleanup（更新のあと）"
        brew cleanup || e_warning "更新のあとの片付けにも失敗しました: brew cleanup"
        show_upgrade_failure
        exit 1
    fi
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
