#!/bin/bash
# Homebrew の場所を探す関数（etc/init/init.sh と etc/init/osx/10_brew.sh で共有）。
# source して使う。事前に etc/lib/vital.sh を読み込んでおくこと。
# 設計: docs/design/05a-init-upgrade.md 3.2 節

# find_brew_prefix: Homebrew のプレフィックスを探し、BREW_PREFIX に入れる。
# 環境変数 DOTFILES_BREW_PREFIX があれば、その 1 か所だけを探す。テストが実物の
# Homebrew に到達しないようにするためである。
# 戻り値: 0 = 見つかった / 1 = どこにも無い
#         2 = DOTFILES_BREW_PREFIX が空（実物は探さない。呼び出し元は失敗にする）
BREW_PREFIX=""
find_brew_prefix() {
    local prefix prefixes
    BREW_PREFIX=""
    if [ -n "${DOTFILES_BREW_PREFIX+set}" ]; then
        if [ -z "$DOTFILES_BREW_PREFIX" ]; then
            e_failure "DOTFILES_BREW_PREFIX が空です。Homebrew の場所を指定するか、設定を外してください"
            return 2
        fi
        prefixes=("$DOTFILES_BREW_PREFIX")
    else
        prefixes=(/opt/homebrew /usr/local)
    fi
    for prefix in "${prefixes[@]}"; do
        if [ -x "$prefix/bin/brew" ]; then
            BREW_PREFIX="$prefix"
            return 0
        fi
    done
    return 1
}

# activate_brew: 見つけた Homebrew を PATH に通す（find_brew_prefix が 0 を返したあとに呼ぶ）
activate_brew() {
    local env_script
    if ! env_script="$("$BREW_PREFIX/bin/brew" shellenv)"; then
        e_failure "brew shellenv に失敗しました: $BREW_PREFIX/bin/brew"
        return 1
    fi
    eval "$env_script"
}
