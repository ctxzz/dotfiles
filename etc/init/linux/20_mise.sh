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
. "$DOTPATH"/etc/lib/mise.sh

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

# リポジトリの設定を ~/.config/mise/conf.d/ へリンクする（詳細は etc/lib/mise.sh）。
# ~/.config/mise/config.toml はユーザーのものとして残し、旧バージョンが配った
# 未変更のコピーだけバックアップへ退避する。
MISE_CONFIG_DIR="$HOME/.config/mise"
retire_legacy_mise_config "$MISE_CONFIG_DIR/config.toml" "$DOTPATH/.config/mise/config.toml"
link_config "$DOTPATH/.config/mise/config.toml" "$MISE_CONFIG_DIR/conf.d/dotfiles.toml" || true
link_config "$DOTPATH/etc/init/linux/mise-tools.toml" "$MISE_CONFIG_DIR/conf.d/linux-tools.toml" || true

# 設定ファイルに書かれたツールをまとめてインストール
e_header "mise で管理するツールをインストールしています..."
if mise install; then
    e_success "mise install が完了しました"
else
    e_warning "一部のツールのインストールに失敗しました"
fi

# 設定ファイルのツールが実際に導入されたか確認する（不足は警告のみ）
report_missing_mise_tools "$DOTPATH/.config/mise/config.toml" "$DOTPATH/etc/init/linux/mise-tools.toml" || true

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
