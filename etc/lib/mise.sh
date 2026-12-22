#!/bin/bash
# mise 設定のリンクと旧設定からの移行（etc/init/{osx,linux}/*_mise.sh で共有）。
# source して使う。事前に etc/lib/vital.sh を読み込んでおくこと。
#
# 方針: ~/.config/mise/config.toml はユーザーのものとして触らない。リポジトリの
# 設定は ~/.config/mise/conf.d/ 配下へリンクする。mise は conf.d も読み込み、
# 同じキーは config.toml 側が優先されるので、既存のカスタマイズを保ったまま
# リポジトリで追加したツールが反映される。`mise use -g` の書き込み先も
# config.toml になるため、リポジトリのファイルは書き換えられない。

# 旧バージョン（コミット 14b944d）が ~/.config/mise/config.toml へコピーしていた
# 設定ファイルの `cksum` 出力（CRC とバイト数）。
LEGACY_MISE_CONFIG_CKSUM="4285589059 1024"

# link_config SRC DST
#   DST が無い              -> SRC へのリンクを作る
#   DST が SRC へのリンク   -> 何もしない
#   DST が壊れたリンク      -> SRC へ張り直す
#   DST が別のリンク/実ファイル -> 警告して維持し、1 を返す
link_config() {
    local src="$1" dst="$2"

    if [ -L "$dst" ]; then
        if [ "$(readlink "$dst")" = "$src" ]; then
            e_success "リンク済み: $dst"
            return 0
        fi
        if [ -e "$dst" ]; then
            e_warning "$dst は別のファイル（$(readlink "$dst")）へのリンクのため変更しません"
            return 1
        fi
        e_warning "$dst は壊れたリンク（$(readlink "$dst")）のため張り直します"
        rm -f "$dst"
    elif [ -e "$dst" ]; then
        e_warning "$dst は実ファイルのため変更しません"
        return 1
    fi

    mkdir -p "$(dirname "$dst")"
    ln -s "$src" "$dst"
    e_success "リンクしました: $dst -> $src"
}

# retire_legacy_mise_config FILE [REPO_CONFIG]
# FILE が旧バージョンの配った設定のまま（未変更）なら、バックアップへ移動する。
# 内容はリポジトリの設定に含まれており、非推奨の legacy_version_file だけが残る
# ため。FILE が REPO_CONFIG へのリンクの場合（conf.d 方式になる前の配置）は、
# 同じ設定が二重に読まれるのでリンクだけ外す。
# カスタマイズ済みのファイル・その他のリンク・存在しない場合は何もしない。
retire_legacy_mise_config() {
    local file="$1" repo_config="${2:-}" backup

    if [ -L "$file" ] && [ -n "$repo_config" ] && [ "$(readlink "$file")" = "$repo_config" ]; then
        rm -f "$file"
        e_success "リポジトリを指す旧リンクを外しました: $file"
        return 0
    fi

    [ -f "$file" ] && [ ! -L "$file" ] || return 0
    [ "$(cksum < "$file" | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')" = "$LEGACY_MISE_CONFIG_CKSUM" ] || return 0

    backup="$file.bak.$(date +%Y%m%d%H%M%S)"
    mv "$file" "$backup"
    e_success "旧バージョンの未変更設定を退避しました: $backup"
}

# mise_config_tools FILE...
# 各 FILE の [tools] セクションに書かれたツール名を 1 行ずつ出力する。
mise_config_tools() {
    awk '
        /^[[:space:]]*\[/ { in_tools = ($0 ~ /^[[:space:]]*\[tools\][[:space:]]*$/); next }
        in_tools && /^[[:space:]]*"?[A-Za-z0-9_.:\/-]+"?[[:space:]]*=/ {
            name = $0
            sub(/[[:space:]]*=.*/, "", name)
            gsub(/^[[:space:]]+|"/, "", name)
            print name
        }
    ' "$@"
}

# report_missing_mise_tools FILE...
# FILE の [tools] のうち mise で導入されていないものを警告し、対処方法を示す。
# 不足が無ければ 0、あれば 1 を返す。
report_missing_mise_tools() {
    local tool missing=""

    while IFS= read -r tool; do
        [ -n "$tool" ] || continue
        mise where "$tool" >/dev/null 2>&1 || missing="$missing $tool"
    done < <(mise_config_tools "$@")

    if [ -z "$missing" ]; then
        e_success "設定ファイルのツールはすべて導入済みです"
        return 0
    fi

    e_warning "次のツールが導入されていません:$missing"
    e_warning "  ~/.config/mise/config.toml で別バージョンを指定している場合はそちらが優先されます"
    e_warning "  ネットワークを確認して 'mise install' を再実行するか、'mise doctor' で原因を確認してください"
    return 1
}
