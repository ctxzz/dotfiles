#!/bin/bash

# sketchybar セットアップスクリプト
# macOS用メニューバー代替ツールの設定ファイルを配置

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

e_header "sketchybar セットアップを開始します"

# macOSかどうか確認
if [ "$(get_os)" != "osx" ]; then
  e_failure "sketchybar は macOS 専用です"
  exit 1
fi

# sketchybarがインストールされているか確認（使わないマシンで make init を失敗にしない）
if ! has "sketchybar"; then
  e_warning "sketchybar がインストールされていないため、設定を飛ばします"
  e_warning "使う場合: brew install sketchybar"
  exit 0
fi

e_success "sketchybar が検出されました"

WROTE=0   # ファイルを 1 つでも書いたら 1（再読み込みの判定に使う）
FAILED=0  # 失敗があれば 1。残りは続け、最後に終了コード 1 で終わる

# sketchybar-app-fontのインストール確認
# 通常は Brewfile の cask "font-sketchybar-app-font" が入れる。以下は cask が
# 使えなかった場合のフォールバック（固定バージョンを直接ダウンロード）。
FONT_DIR="$HOME/Library/Fonts"
FONT="$FONT_DIR/sketchybar-app-font.ttf"
if [ -L "$FONT" ]; then
  # リンク切れのときに取得すると、リンク先に書き込んでしまう
  e_warning "$FONT はシンボリックリンクのため、フォントを取得しません"
elif [ -e "$FONT" ]; then
  e_success "sketchybar-app-fontは既にインストール済みです"
elif is_inside_repo "$FONT_DIR" "$DOTPATH"; then
  e_warning "$FONT_DIR はリポジトリの中を指しているか、場所を確認できないため、フォントを取得しません"
else
  e_header "sketchybar-app-fontをインストールしています..."
  if mkdir -p "$FONT_DIR" \
    && curl -fsSL https://github.com/kvndrsslr/sketchybar-app-font/releases/download/v2.0.32/sketchybar-app-font.ttf -o "$FONT"; then
    e_success "sketchybar-app-fontをインストールしました"
    WROTE=1
  else
    e_warning "sketchybar-app-fontのインストールに失敗しました"
    e_warning "手動でインストールしてください: https://github.com/kvndrsslr/sketchybar-app-font"
  fi
fi

CONFIG_SRC="$DOTPATH/.config/sketchybar"
CONFIG_DIR="$HOME/.config/sketchybar"

# open_dir DIR: DIR に書き込んでよければ 0 を返す（保護のため飛ばす場合と失敗は 1）
open_dir() {
  local rc=0
  prepare_config_dir "$1" "$DOTPATH" || rc=$?
  if [ "$rc" -eq 2 ]; then FAILED=1; fi
  [ "$rc" -eq 0 ]
}

# install_file SRC DST: 配置し、このスクリプトが書いたファイルにだけ実行権限を付ける
install_file() {
  local rc=0
  place_config "$1" "$2" || rc=$?
  if [ "$rc" -eq 0 ]; then
    WROTE=1
    if ! chmod +x "$2"; then
      e_failure "実行権限を付けられませんでした: $2"
      FAILED=1
    fi
  elif [ "$rc" -eq 2 ]; then
    FAILED=1
  fi
}

e_header "sketchybar設定ファイルを配置しています..."
if open_dir "$CONFIG_DIR"; then
  for name in sketchybarrc colors.sh icons.sh bar.sh default.sh; do
    install_file "$CONFIG_SRC/$name" "$CONFIG_DIR/$name"
  done
  for dir in plugins items; do
    if open_dir "$CONFIG_DIR/$dir"; then
      for file in "$CONFIG_SRC/$dir"/*; do
        if [ -f "$file" ]; then
          install_file "$file" "$CONFIG_DIR/$dir/$(basename "$file")"
        fi
      done
    fi
  done
fi

# 設定を再読み込みするのは、ファイルを書いたときだけ
if [ "$WROTE" -eq 1 ]; then
  if brew services list | grep -q "sketchybar.*started"; then
    e_header "sketchybar設定を再読み込みしています..."
    if sketchybar --reload; then
      e_success "sketchybar設定を再読み込みしました"
    else
      e_warning "sketchybar設定の再読み込みに失敗しました"
    fi
  else
    e_warning "sketchybarは起動していません"
    e_warning "起動するには: brew services start sketchybar"
  fi
fi

if [ "$FAILED" -ne 0 ]; then
  e_failure "sketchybar の設定の一部を配置できませんでした"
  exit 1
fi
e_success "sketchybar セットアップが完了しました"
