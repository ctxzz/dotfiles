#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/mise.sh

ERR=0
export ERR
#
# -- END

# etc/lib/mise.sh（mise 設定のリンク・移行）のテスト。
# 一時ディレクトリだけを使い、実際の ~/.config/mise には触れない。

TMP=""

setup() {
    TMP="$(mktemp -d)"
    printf '[tools]\nnode = "lts"\n' > "$TMP/src.toml"
    printf '[tools]\nnode = "20"\n' > "$TMP/other.toml"
}

teardown() {
    [ -n "$TMP" ] && [ -d "$TMP" ] && rm -rf "$TMP"
    TMP=""
}

ok() {
    e_success "$1"
}

ng() {
    e_failure "$1"
    ERR=1
}

# リンク先が無ければ新規作成する（親ディレクトリも作る）
unit1() {
    e_header "link_config: 新規作成"
    setup
    link_config "$TMP/src.toml" "$TMP/conf.d/dotfiles.toml" >/dev/null
    if [ "$(readlink "$TMP/conf.d/dotfiles.toml")" = "$TMP/src.toml" ]; then
        ok "リンクが作成される"
    else
        ng "リンクが作成されていない"
    fi
    teardown
}

# 同じファイルを指すリンクは何もしない（再実行しても結果が変わらない）
unit2() {
    e_header "link_config: 冪等性"
    setup
    link_config "$TMP/src.toml" "$TMP/dst.toml" >/dev/null
    local before after
    before="$(ls -l "$TMP")"
    if link_config "$TMP/src.toml" "$TMP/dst.toml" >/dev/null; then
        after="$(ls -l "$TMP")"
        if [ "$before" = "$after" ]; then
            ok "再実行しても変化しない"
        else
            ng "再実行で内容が変わった"
        fi
    else
        ng "同じリンクの再実行が失敗扱いになった"
    fi
    teardown
}

# 別のファイルを指すリンクは維持する
unit3() {
    e_header "link_config: 別ファイルへのリンクを維持"
    setup
    ln -s "$TMP/other.toml" "$TMP/dst.toml"
    if link_config "$TMP/src.toml" "$TMP/dst.toml" >/dev/null; then
        ng "別リンクがあるのに成功扱いになった"
    else
        ok "維持した場合は非 0 を返す"
    fi
    if [ "$(readlink "$TMP/dst.toml")" = "$TMP/other.toml" ]; then
        ok "既存のリンクは変更されない"
    else
        ng "既存のリンクが差し替えられた"
    fi
    teardown
}

# 実ファイルは維持する
unit4() {
    e_header "link_config: 実ファイルを維持"
    setup
    cp "$TMP/other.toml" "$TMP/dst.toml"
    link_config "$TMP/src.toml" "$TMP/dst.toml" >/dev/null || true
    if [ ! -L "$TMP/dst.toml" ] && cmp -s "$TMP/dst.toml" "$TMP/other.toml"; then
        ok "実ファイルは変更されない"
    else
        ng "実ファイルが変更された"
    fi
    teardown
}

# 壊れたリンク（リンク先が存在しない）は張り直す
unit5() {
    e_header "link_config: 壊れたリンクを張り直す"
    setup
    ln -s "$TMP/does-not-exist.toml" "$TMP/dst.toml"
    link_config "$TMP/src.toml" "$TMP/dst.toml" >/dev/null
    if [ "$(readlink "$TMP/dst.toml")" = "$TMP/src.toml" ]; then
        ok "壊れたリンクは置き換えられる"
    else
        ng "壊れたリンクが残っている"
    fi
    teardown
}

# 旧バージョンが配った未変更の config.toml はバックアップして退避する
unit6() {
    e_header "retire_legacy_mise_config: 未変更の旧設定を退避"
    setup
    local legacy="$TMP/config.toml"
    git -C "$DOTPATH" show 14b944d:.config/mise/config.toml > "$legacy" 2>/dev/null || {
        e_warning "旧設定を git 履歴から取得できないためスキップします（shallow clone）"
        teardown
        return 0
    }
    retire_legacy_mise_config "$legacy" >/dev/null
    if [ ! -e "$legacy" ] && ls "$TMP"/config.toml.bak.* >/dev/null 2>&1; then
        ok "旧設定はバックアップへ移動される"
    else
        ng "旧設定が退避されていない"
    fi
    teardown
}

# カスタマイズ済みの config.toml には触れない
unit7() {
    e_header "retire_legacy_mise_config: カスタマイズ済みは維持"
    setup
    cp "$TMP/other.toml" "$TMP/config.toml"
    retire_legacy_mise_config "$TMP/config.toml" >/dev/null
    if cmp -s "$TMP/config.toml" "$TMP/other.toml" && ! ls "$TMP"/config.toml.bak.* >/dev/null 2>&1; then
        ok "カスタマイズ済みの設定は変更されない"
    else
        ng "カスタマイズ済みの設定が変更された"
    fi
    # 存在しない場合・リンクの場合も何もしない
    retire_legacy_mise_config "$TMP/none.toml" >/dev/null
    ln -s "$TMP/other.toml" "$TMP/link.toml"
    retire_legacy_mise_config "$TMP/link.toml" >/dev/null
    if [ -L "$TMP/link.toml" ]; then
        ok "リンクには触れない"
    else
        ng "リンクが変更された"
    fi
    # リポジトリの設定を指すリンク（conf.d 方式になる前の配置）だけは外す
    ln -s "$TMP/src.toml" "$TMP/own.toml"
    retire_legacy_mise_config "$TMP/own.toml" "$TMP/src.toml" >/dev/null
    if [ ! -L "$TMP/own.toml" ] && [ -f "$TMP/src.toml" ]; then
        ok "リポジトリを指す旧リンクは外し、リンク先は残す"
    else
        ng "リポジトリを指す旧リンクが残っている"
    fi
    teardown
}

# 設定ファイルの [tools] からツール名を取り出す
unit8() {
    e_header "mise_config_tools: [tools] のツール名を列挙"
    local got want
    got="$(mise_config_tools "$DOTPATH/.config/mise/config.toml" "$DOTPATH/etc/init/linux/mise-tools.toml" | tr '\n' ' ')"
    want="node bun python go uv neovim tree-sitter ripgrep fd bat eza delta fzf zoxide "
    if [ "$got" = "$want" ]; then
        ok "コメントや [settings] を除いてツール名だけを返す"
    else
        ng "ツール名の抽出が期待と異なる: $got"
    fi
}

main() {
    unit1
    unit2
    unit3
    unit4
    unit5
    unit6
    unit7
    unit8

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての mise 設定テストが成功しました"
    else
        e_failure "一部の mise 設定テストが失敗しました"
    fi
}

main
exit "$ERR"
