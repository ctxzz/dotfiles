#!/bin/bash

# AeroSpace セットアップスクリプト
# macOS用ウィンドウマネージャーの設定ファイルを配置

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# DOTPATH が未定義の場合、自動検出
if [ -z "${DOTPATH:-}" ]; then
  # スクリプトのディレクトリから DOTPATH を推測
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  DOTPATH="$(cd "$SCRIPT_DIR/../../.." && pwd)"
  export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/config_file.sh

e_header "AeroSpace セットアップを開始します"

# macOSかどうか確認
if [ "$(get_os)" != "osx" ]; then
  e_failure "AeroSpace は macOS 専用です"
  exit 1
fi

# AeroSpaceがインストールされているか確認（使わないマシンで make init を失敗にしない）
if ! has "aerospace"; then
  e_warning "AeroSpace がインストールされていないため、設定を飛ばします"
  e_warning "使う場合: brew install --cask aerospace"
  exit 0
fi

e_success "AeroSpace が検出されました"

# AeroSpaceの設定ファイルを配置（既にあるファイルの扱いは etc/lib/config_file.sh を参照）
CONFIG_DIR="$HOME/.config/aerospace"
rc=0
prepare_config_dir "$CONFIG_DIR" "$DOTPATH" || rc=$?
if [ "$rc" -eq 0 ]; then
  place_config "$DOTPATH/.config/aerospace/aerospace.toml" "$CONFIG_DIR/aerospace.toml" || rc=$?
fi
if [ "$rc" -eq 2 ]; then
  exit 1
fi

# 設定を再読み込みするのは、ファイルを書いたときだけ
if [ "$rc" -eq 0 ]; then
  e_header "AeroSpace設定を再読み込みしています..."
  if aerospace reload-config; then
    e_success "AeroSpace設定を再読み込みしました"
  else
    e_warning "AeroSpace設定の再読み込みに失敗しました"
    e_warning "AeroSpaceが実行中でない可能性があります"
  fi
fi

e_success "AeroSpace セットアップが完了しました"
