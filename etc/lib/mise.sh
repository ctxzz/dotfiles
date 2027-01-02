#!/bin/bash
# mise 設定のリンクと旧設定からの移行（etc/init/{osx,linux}/*_mise.sh で共有）。
# source して使う。事前に etc/lib/vital.sh を読み込んでおくこと。
#
# 方針: ~/.config/mise/config.toml はユーザーのものとして触らない。リポジトリの
# 設定は ~/.config/mise/conf.d/ 配下へリンクする。mise は conf.d も読み込み、
# 同じキーは config.toml 側が優先されるので、既存のカスタマイズを保ったまま
# リポジトリで追加したツールが反映される。
# 注意: リポジトリの設定にあるツールに `mise use -g` を実行すると、conf.d のリンクを
# たどってリポジトリのファイルが書き換わる。マシン固有の版は
# `mise use --path ~/.config/mise/config.toml <tool>@<version>` で書く（docs/setup.md）。

# 旧バージョン（コミット 14b944d）が ~/.config/mise/config.toml へコピーしていた
# 設定ファイルの `cksum` 出力（CRC とバイト数）。
LEGACY_MISE_CONFIG_CKSUM="4285589059 1024"

# link_config SRC DST
#   DST が無い                  -> SRC へのリンクを作る
#   DST が SRC へのリンク       -> 何もしない
#   DST が壊れたリンク          -> SRC へ張り直す
#   DST が別のリンク/実ファイル -> 警告して維持する
# 戻り値: 0 = DST は SRC へのリンクになっている
#         1 = 既存のファイル/リンクと競合したため維持した
#         2 = 操作に失敗した（SRC が無い、mkdir / rm / ln の失敗）
# NOTE: `link_config ... || true` や `if link_config ...` のように呼ばれると
# 関数内でも set -e が効かないため、各操作の終了コードを明示的に確認する。
link_config() {
    local src="$1" dst="$2"

    if [ ! -e "$src" ]; then
        e_warning "リンク元が存在しません: $src"
        return 2
    fi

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
        if ! rm -f "$dst"; then
            e_warning "壊れたリンクを削除できませんでした: $dst"
            return 2
        fi
    elif [ -e "$dst" ]; then
        e_warning "$dst は実ファイルのため変更しません"
        return 1
    fi

    if ! mkdir -p "$(dirname "$dst")"; then
        e_warning "ディレクトリを作成できませんでした: $(dirname "$dst")"
        return 2
    fi
    if ! ln -s "$src" "$dst"; then
        e_warning "リンクを作成できませんでした: $dst"
        return 2
    fi
    e_success "リンクしました: $dst -> $src"
}

# retire_legacy_mise_config FILE [REPO_CONFIG]
# FILE が旧バージョンの配った設定のまま（未変更）なら、バックアップへ移動する。
# 内容はリポジトリの設定に含まれており、非推奨の legacy_version_file だけが残る
# ため。FILE が REPO_CONFIG へのリンクの場合（conf.d 方式になる前の配置）は、
# 同じ設定が二重に読まれるのでリンクだけ外す。
# カスタマイズ済みのファイル・その他のリンク・存在しない場合は何もしない。
# 戻り値: 0 = 退避した、または退避の必要が無い / 1 = mv / rm に失敗した
# NOTE: 単体では呼ばないこと。リポジトリの設定が有効になったことを確認して
# から退避する必要があるため、setup_mise_config 経由で使う。
retire_legacy_mise_config() {
    local file="$1" repo_config="${2:-}" backup

    if [ -L "$file" ] && [ -n "$repo_config" ] && [ "$(readlink "$file")" = "$repo_config" ]; then
        if ! rm -f "$file"; then
            e_warning "リポジトリを指す旧リンクを外せませんでした: $file"
            return 1
        fi
        e_success "リポジトリを指す旧リンクを外しました: $file"
        return 0
    fi

    if [ ! -f "$file" ] || [ -L "$file" ]; then
        return 0
    fi
    if [ "$(cksum < "$file" | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')" != "$LEGACY_MISE_CONFIG_CKSUM" ]; then
        return 0
    fi

    backup="$file.bak.$(date +%Y%m%d%H%M%S)"
    if ! mv "$file" "$backup"; then
        e_warning "旧バージョンの設定を退避できませんでした: $file"
        return 1
    fi
    e_success "旧バージョンの未変更設定を退避しました: $backup"
}

# setup_mise_config REPO_CONFIG MISE_CONFIG_DIR
# リポジトリの設定を MISE_CONFIG_DIR/conf.d/dotfiles.toml へリンクし、それが
# 有効になった場合に限って旧設定（MISE_CONFIG_DIR/config.toml）を退避する。
# リンクできなかった場合は旧設定に触れない（旧設定もリポジトリの設定も
# 読まれない状態を作らないため）。
# 戻り値: 0 = リポジトリの設定が有効 / 1 = 有効にできなかった
setup_mise_config() {
    local repo_config="$1" dir="$2" rc=0

    link_config "$repo_config" "$dir/conf.d/dotfiles.toml" || rc=$?
    if [ "$rc" -ne 0 ]; then
        e_warning "リポジトリの mise 設定を有効にできなかったため、$dir/config.toml は変更しません"
        e_warning "  $dir/conf.d/dotfiles.toml を確認して 'make init' を再実行してください"
        return 1
    fi

    # 退避に失敗しても旧設定が残るだけで、リポジトリの設定は有効
    retire_legacy_mise_config "$dir/config.toml" "$repo_config" || true
    return 0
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
