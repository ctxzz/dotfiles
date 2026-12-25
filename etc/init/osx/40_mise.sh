#!/bin/bash

# mise セットアップスクリプト
# Node.js, Bun, およびniのインストール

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
. "$DOTPATH"/etc/lib/mise.sh
. "$DOTPATH"/etc/lib/config_file.sh

e_header "mise セットアップを開始します"

# miseがインストールされているか確認
if ! has "mise"; then
  e_failure "mise がインストールされていません"
  e_warning "まず mise をインストールしてください: brew install mise"
  exit 1
fi

e_success "mise が検出されました"

# リポジトリの設定を ~/.config/mise/conf.d/ へリンクする（詳細は etc/lib/mise.sh）。
# ~/.config/mise/config.toml はユーザーのものとして残す。旧バージョンが配った
# 未変更のコピーは、リンクが有効になった場合に限ってバックアップへ退避する。
MISE_CONFIG_DIR="$HOME/.config/mise"
# ~/.config がリポジトリの中を指すリンクなどの場合は、リポジトリに書き込まないよう飛ばす。
if is_inside_repo "$MISE_CONFIG_DIR" "$DOTPATH" || is_inside_repo "$MISE_CONFIG_DIR/conf.d" "$DOTPATH"; then
  e_warning "$MISE_CONFIG_DIR はリポジトリの中を指しているか、場所を確認できないため、設定をリンクしません"
else
  setup_mise_config "$DOTPATH/.config/mise/config.toml" "$MISE_CONFIG_DIR" || true
fi

# 設定ファイルに書かれたツールをまとめてインストール
e_header "mise で管理するツールをインストールしています..."
if mise install; then
  e_success "mise install が完了しました"
else
  e_warning "一部のツールのインストールに失敗しました"
fi

# 設定ファイルのツールが実際に導入されたか確認する（不足は警告のみ）
report_missing_mise_tools "$DOTPATH/.config/mise/config.toml" || true

# Node.js は以降の ni インストールに必須
if ! mise which node >/dev/null 2>&1; then
  e_failure "Node.js のインストールに失敗しました"
  exit 1
fi

# シェル設定を再読み込み（miseのactivate）
e_header "mise環境を有効化しています..."
# eval "$(mise activate bash)" の形では、mise が失敗しても空の文字列の評価が成功し、続く npm が
# PATH にある別の Node の環境に ni を導入してしまう。出力の取得と評価を分けて確かめる。
if ! activate_script="$(mise activate bash)"; then
  e_failure "mise activate に失敗したため、中止します"
  exit 1
fi
# 評価の失敗は、set -e と ERR trap がここで止める
eval "$activate_script"

# niをインストール（mise が選んだ Node の環境に無いときだけ）
# PATH に ni があるかどうかでは判定しない。別の Node の環境の ni を拾うことがあるためである。
# npm ls は、未導入のときも、npm 自身のエラーの多くでも 1 を返すため、1 の中では両者を区別
# できない。1 は未導入とみなす（問い合わせの失敗なら、続く npm install も失敗して警告になる）。
# それ以外（npm が無い、実行できないなど）は問い合わせの失敗とし、導入を試みない。
ni_rc=0
npm ls -g --depth=0 @antfu/ni >/dev/null 2>&1 || ni_rc=$?
if [ "$ni_rc" -eq 0 ]; then
  e_success "ni は導入済みです"
elif [ "$ni_rc" -ne 1 ]; then
  e_warning "ni が導入済みかを確認できないため、導入しません（npm ls の終了コード: ${ni_rc}）"
else
  e_header "ni (パッケージマネージャー統一ツール) をインストールしています..."
  if npm install -g @antfu/ni; then
    e_success "ni がインストールされました"
  else
    e_warning "ni のインストールに失敗しました"
  fi
fi

# インストール済みツールを表示
e_header "インストール済みツール:"
mise list

e_success "mise セットアップが完了しました"
