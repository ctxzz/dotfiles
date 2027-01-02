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
. "$DOTPATH"/etc/lib/config_file.sh
. "$DOTPATH"/etc/lib/verify_source.sh

if ! is_linux; then
    e_failure "error: this script is only supported on Linux"
    exit 1
fi

# mise の公開鍵と、その指紋。鍵の出どころと更新の手順は keys/README.md に書いてある
MISE_KEY_FILE="$DOTPATH/etc/init/linux/keys/mise-release.asc"
MISE_KEY_FINGERPRINT="24853EC9F655CE80B48E6C3A8B81C9D17413A06D"
MISE_KEY_DOC="etc/init/linux/keys/README.md"

# 消せなくても警告にとどめ、終了コードを変えない。残るのは、取得したインストーラとその署名、
# 検証の作業用のファイル（gpg の状態の出力など）だけで、秘密は無い
mise_tmp=""
cleanup_mise_tmp() {
    verify_end
    if [ -n "$mise_tmp" ] && ! rm -rf "$mise_tmp" 2>/dev/null; then
        e_warning "一時ディレクトリを消せませんでした: $mise_tmp" || :
    fi
}
trap cleanup_mise_tmp EXIT

# run_mise_installer FILE: インストーラを、決めた環境変数だけを渡して実行する。
# インストーラは、版、待機の長さ、導入先、OS、取得元などを MISE_ で始まる環境変数で変えられる。普段の
# シェルの設定に左右されないよう、すべて消してから、必要なものだけを設定する。サブシェルの中なので、
# このあとの mise には影響しない。
#   MISE_SELF_UPDATE_MINIMUM_RELEASE_AGE  公開から 24 時間たった版を選ぶ（版は固定しない）
#   MISE_INSTALL_PATH                     dotfiles が PATH に入れる場所に導入する
run_mise_installer() (
    # shellcheck disable=SC2086
    unset ${!MISE_@}
    export MISE_SELF_UPDATE_MINIMUM_RELEASE_AGE=24h
    export MISE_INSTALL_PATH="$HOME/.local/bin/mise"
    exec sh "$1" < /dev/null
)

# install_mise: 公式のインストーラを、署名を検証してから実行する（docs/design/05b-sources.md 3 章）。
# 検証できなければ、何も実行せずに失敗する。検証なしの方法（curl https://mise.run | sh）には切り替えない
install_mise() {
    if ! mise_tmp="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-mise.XXXXXXXX")"; then
        e_failure "一時ディレクトリを作れません"
        return 1
    fi
    if ! curl -fsSL --proto '=https' --tlsv1.2 -o "$mise_tmp/install.sh.sig" https://mise.jdx.dev/install.sh.sig; then
        e_failure "mise のインストーラを取得できませんでした"
        return 1
    fi
    if ! verify_signed_file "$MISE_KEY_FILE" "$MISE_KEY_FINGERPRINT" \
        "$mise_tmp/install.sh.sig" "$mise_tmp" install.sh; then
        e_failure "mise のインストーラを検証できないため、実行しません: $VERIFY_MESSAGE"
        case "$VERIFY_ERROR" in
            no_gpg) e_warning "gnupg（dnf では gnupg2）を導入してから、make init を再実行してください" ;;
            key_expired|key_revoked|key_mismatch|wrong_signer)
                e_warning "鍵が更新された可能性があります。確認と更新の手順: $MISE_KEY_DOC" ;;
            *) e_warning "対処: docs/troubleshooting.md の「取得元の検証に失敗したとき」" ;;
        esac
        return 1
    fi
    e_success "インストーラの署名を確認しました"
    if ! run_mise_installer "$mise_tmp/install.sh"; then
        e_failure "mise のインストーラが失敗しました"
        return 1
    fi
}

e_header "mise セットアップを開始します"

# mise の公式インストーラの導入先。同じシェルから続けて実行すると、まだ PATH に無いことがある
if ! has "mise" && [ -x "$HOME/.local/bin/mise" ]; then
    export PATH="$HOME/.local/bin:$PATH"
fi

# Install mise if not present
if ! has "mise"; then
    e_header "mise をインストールしています..."
    install_mise || exit 1

    # Add mise to PATH for this session
    export PATH="$HOME/.local/bin:$PATH"

    if ! has "mise"; then
        e_failure "mise のインストールに失敗しました"
        exit 1
    fi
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
    link_config "$DOTPATH/etc/init/linux/mise-tools.toml" "$MISE_CONFIG_DIR/conf.d/linux-tools.toml" || true
fi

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

# Show installed tools
e_header "インストール済みツール:"
mise list

e_success "mise セットアップが完了しました"
