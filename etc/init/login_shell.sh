#!/bin/bash

# ログインシェルを zsh に変更する（make login-shell）。macOS と Linux で共通。
# sudo と chsh を使うため、make init では実行しない。
# 設計: docs/design/05a-init-upgrade.md 3.7 節

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# DOTPATH が未定義の場合、スクリプトの場所から推測する
if [ -z "${DOTPATH:-}" ]; then
    DOTPATH="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh

SHELLS_FILE="/etc/shells"

# login_shell USERNAME: 現在のログインシェルを OS に問い合わせ、出力する。
# 環境変数 SHELL は、chsh のあとも同じセッションでは古い値のままなので使わない。
# 問い合わせに失敗したか、結果が絶対パスでなければ 1 を返す。
login_shell() {
    local out shell
    case "$(get_os)" in
        osx)
            out="$(dscl . -read "/Users/$1" UserShell)" || return 1
            # 「UserShell: /bin/zsh」の形で出力される
            case "$out" in
                UserShell:*) shell="${out#UserShell:}" ;;
                *) return 1 ;;
            esac
            shell="${shell#"${shell%%[![:space:]]*}"}"
            ;;
        linux)
            out="$(getent passwd "$1")" || return 1
            shell="${out##*:}"
            ;;
        *)
            return 1
            ;;
    esac
    case "$shell" in
        /*) printf '%s\n' "$shell" ;;
        *) return 1 ;;
    esac
}

username="$(id -un)"
if ! current="$(login_shell "$username")"; then
    e_failure "現在のログインシェルを確認できないため、変更しません"
    exit 1
fi

# /bin/zsh と Homebrew の zsh のどちらも zsh とみなす
case "$current" in
    */zsh)
        e_success "ログインシェルは既に zsh です: $current"
        exit 0
        ;;
esac

zsh_path="$(command -v zsh)" || zsh_path=""
case "$zsh_path" in
    /*) ;;
    *)
        e_failure "zsh が見つからないため、変更しません。先に make init を実行してください"
        exit 1
        ;;
esac

if ! grep -Fxq "$zsh_path" "$SHELLS_FILE"; then
    e_header "$SHELLS_FILE に $zsh_path を追加します"
    if ! printf '%s\n' "$zsh_path" | sudo tee -a "$SHELLS_FILE" >/dev/null; then
        e_failure "$SHELLS_FILE に追加できませんでした"
        exit 1
    fi
fi

e_header "ログインシェルを変更します: $current -> $zsh_path"
if ! chsh -s "$zsh_path" "$username"; then
    e_failure "ログインシェルを変更できませんでした"
    exit 1
fi
e_success "ログインシェルを変更しました。次のログインから有効になります"
