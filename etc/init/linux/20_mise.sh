#!/bin/bash

# mise セットアップスクリプト (Linux)
# Node.js, Bun, およびniのインストール

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# DOTPATH が未定義の場合、自動検出
if [ -z "${DOTPATH:-}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    DOTPATH="$(cd "$SCRIPT_DIR/../../.." && pwd)"
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh

if ! is_linux; then
    e_failure "error: this script is only supported on Linux"
    exit 1
fi

e_header "mise セットアップを開始します"

# Install mise if not present
if ! has "mise"; then
    e_header "mise をインストールしています..."
    curl -fsSL --proto '=https' --tlsv1.2 https://mise.run | sh

    # Add mise to PATH for this session
    export PATH="$HOME/.local/bin:$PATH"

    if ! has "mise"; then
        e_failure "mise のインストールに失敗しました"
        exit 1
    fi
fi

e_success "mise が検出されました"

# mise 設定をリポジトリへシンボリックリンクする（コピーだとリポジトリ側の
# 更新が反映されない）。既に実ファイルがある場合は上書きせずそのまま使う。
link_mise_config() {
    local src="$1" dst="$2"
    mkdir -p "$(dirname "$dst")"
    if [ -L "$dst" ] || [ ! -e "$dst" ]; then
        ln -sfn "$src" "$dst"
        e_success "リンクしました: $dst -> $src"
    else
        e_warning "$dst は実ファイルのため変更しません（リポジトリ版を使うには削除して再実行）"
    fi
}
link_mise_config "$DOTPATH/.config/mise/config.toml" "$HOME/.config/mise/config.toml"
link_mise_config "$DOTPATH/etc/init/linux/mise-tools.toml" "$HOME/.config/mise/conf.d/linux-tools.toml"

# 設定ファイル（config.toml）に書かれたツールをまとめてインストール
# （`mise use -g` はリンク先の設定ファイルを書き換えるため使わない）
e_header "mise で管理するツールをインストールしています..."
if mise install; then
    e_success "ツールがインストールされました"
else
    e_warning "一部のツールのインストールに失敗しました"
fi

# Node.js は以降の ni インストールに必須
if ! mise which node >/dev/null 2>&1; then
    e_failure "Node.js のインストールに失敗しました"
    exit 1
fi

# Activate mise for this session
e_header "mise環境を有効化しています..."
eval "$(mise activate bash)"

# Install ni
e_header "ni (パッケージマネージャー統一ツール) をインストールしています..."
if npm install -g @antfu/ni; then
    e_success "ni がインストールされました"
    if has "ni"; then
        ni_version=$(ni --version 2>/dev/null || echo "unknown")
        e_success "ni バージョン: $ni_version"
    fi
else
    e_warning "ni のインストールに失敗しました"
fi

# Show installed tools
e_header "インストール済みツール:"
mise list

e_success "mise セットアップが完了しました"
