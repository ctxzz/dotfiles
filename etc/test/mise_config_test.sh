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
FIXTURE="$DOTPATH/etc/test/fixtures/mise/legacy-config.toml"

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
    # 旧設定は fixture から用意する（git 履歴に依存すると shallow clone の CI で
    # 検証されない）。fixture が無ければスキップせず失敗させる。
    if ! cp "$FIXTURE" "$legacy" 2>/dev/null; then
        ng "fixture がありません: $FIXTURE"
        teardown
        return 0
    fi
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

# fixture は旧バージョン（コミット 14b944d）の設定と同一であること
unit9() {
    e_header "fixture: 旧設定のチェックサム"
    local sum
    sum="$(cksum < "$FIXTURE" 2>/dev/null | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')"
    if [ "$sum" = "4285589059 1024" ] && [ "$sum" = "$LEGACY_MISE_CONFIG_CKSUM" ]; then
        ok "fixture の cksum が期待値と一致する"
    else
        ng "fixture の cksum が期待値と異なる: $sum"
    fi
}

# 1 文字でも変更された旧設定は退避しない
unit10() {
    e_header "retire_legacy_mise_config: 1 文字の変更でも維持"
    setup
    sed 's/jobs = 4/jobs = 5/' "$FIXTURE" > "$TMP/config.toml"
    if cmp -s "$FIXTURE" "$TMP/config.toml"; then
        ng "テストの前提が崩れている（fixture を変更できていない）"
    fi
    cp "$TMP/config.toml" "$TMP/expected.toml"
    retire_legacy_mise_config "$TMP/config.toml" >/dev/null
    if cmp -s "$TMP/config.toml" "$TMP/expected.toml" && ! ls "$TMP"/config.toml.bak.* >/dev/null 2>&1; then
        ok "変更済みの旧設定は退避されない"
    else
        ng "変更済みの旧設定が退避された"
    fi
    teardown
}

# 操作に失敗したら非 0 を返し、成功メッセージを出さない。
# 親ディレクトリに当たるパスを実ファイルにして mkdir を失敗させる（root でも失敗する）。
unit11() {
    e_header "link_config: 操作の失敗を検出"
    setup
    : > "$TMP/blocker"
    local out rc

    # `|| rc=$?`（set -e が関数内で無効になる呼び方）でも失敗を返す
    rc=0
    out="$(link_config "$TMP/src.toml" "$TMP/blocker/dst.toml" 2>&1)" || rc=$?
    if [ "$rc" -eq 2 ]; then
        ok "mkdir の失敗で 2 を返す"
    else
        ng "mkdir が失敗したのに戻り値が $rc"
    fi
    case "$out" in
        *"リンクしました"*) ng "失敗したのに成功メッセージが出た" ;;
        *) ok "失敗時に成功メッセージを出さない" ;;
    esac

    # if の条件として呼んでも同じ
    if link_config "$TMP/src.toml" "$TMP/blocker/dst.toml" >/dev/null 2>&1; then
        ng "if の条件で呼ぶと成功扱いになった"
    else
        ok "if の条件で呼んでも失敗を返す"
    fi

    # `|| true` で呼んでも、リンクが無いのに成功メッセージは出ない
    out="$(link_config "$TMP/src.toml" "$TMP/blocker/dst.toml" 2>&1 || true)"
    case "$out" in
        *"リンクしました"*) ng "|| true で呼ぶと成功メッセージが出た" ;;
        *) ok "|| true で呼んでも成功メッセージを出さない" ;;
    esac

    # リンク元が無い場合もリンクを作らず失敗を返す
    rc=0
    link_config "$TMP/missing.toml" "$TMP/dst.toml" >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ] && [ ! -L "$TMP/dst.toml" ]; then
        ok "リンク元が無ければリンクを作らず 2 を返す"
    else
        ng "リンク元が無いのにリンクが作られた（戻り値 ${rc}）"
    fi

    # 競合（維持）と操作失敗は戻り値で区別できる
    cp "$TMP/other.toml" "$TMP/real.toml"
    rc=0
    link_config "$TMP/src.toml" "$TMP/real.toml" >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 1 ]; then
        ok "既存ファイルとの競合は 1 を返す"
    else
        ng "競合時の戻り値が $rc"
    fi
    teardown
}

# 旧設定を置いた mise 設定ディレクトリを用意する
setup_legacy_dir() {
    setup
    mkdir -p "$TMP/mise"
    cp "$FIXTURE" "$TMP/mise/config.toml"
}

legacy_kept() {
    cmp -s "$TMP/mise/config.toml" "$FIXTURE" && ! ls "$TMP"/mise/config.toml.bak.* >/dev/null 2>&1
}

# リンクが有効になった場合だけ旧設定を退避する。再実行しても変わらない
unit12() {
    e_header "setup_mise_config: リンク成功時のみ旧設定を退避"
    setup_legacy_dir
    if setup_mise_config "$TMP/src.toml" "$TMP/mise" >/dev/null 2>&1; then
        ok "リンクできた場合は 0 を返す"
    else
        ng "リンクできたのに失敗扱いになった"
    fi
    if [ "$(readlink "$TMP/mise/conf.d/dotfiles.toml")" = "$TMP/src.toml" ] \
        && [ ! -e "$TMP/mise/config.toml" ] \
        && [ "$(find "$TMP/mise" -name 'config.toml.bak.*' | wc -l | tr -d ' ')" = "1" ]; then
        ok "リンク作成後に旧設定が退避される"
    else
        ng "リンクまたは退避の結果が期待と異なる"
    fi

    local before after
    before="$(ls -lR "$TMP/mise")"
    setup_mise_config "$TMP/src.toml" "$TMP/mise" >/dev/null 2>&1 || ng "再実行が失敗した"
    after="$(ls -lR "$TMP/mise")"
    if [ "$before" = "$after" ]; then
        ok "再実行しても変化しない"
    else
        ng "再実行で内容が変わった"
    fi
    teardown
}

# conf.d/dotfiles.toml が既に実ファイルなら、旧設定を維持する
unit13() {
    e_header "setup_mise_config: conf.d に実ファイルがあれば旧設定を維持"
    setup_legacy_dir
    mkdir -p "$TMP/mise/conf.d"
    cp "$TMP/other.toml" "$TMP/mise/conf.d/dotfiles.toml"
    if setup_mise_config "$TMP/src.toml" "$TMP/mise" >/dev/null 2>&1; then
        ng "リンクできていないのに成功扱いになった"
    else
        ok "リンクできなければ非 0 を返す"
    fi
    if legacy_kept && cmp -s "$TMP/mise/conf.d/dotfiles.toml" "$TMP/other.toml"; then
        ok "旧設定も既存の実ファイルも維持される"
    else
        ng "旧設定または既存の実ファイルが変更された"
    fi
    teardown
}

# conf.d/dotfiles.toml が別ファイルへのリンクなら、旧設定を維持する
unit14() {
    e_header "setup_mise_config: conf.d に別リンクがあれば旧設定を維持"
    setup_legacy_dir
    mkdir -p "$TMP/mise/conf.d"
    ln -s "$TMP/other.toml" "$TMP/mise/conf.d/dotfiles.toml"
    setup_mise_config "$TMP/src.toml" "$TMP/mise" >/dev/null 2>&1 || true
    if legacy_kept && [ "$(readlink "$TMP/mise/conf.d/dotfiles.toml")" = "$TMP/other.toml" ]; then
        ok "旧設定も既存のリンクも維持される"
    else
        ng "旧設定または既存のリンクが変更された"
    fi
    teardown
}

# リンク作成に失敗した場合（conf.d が実ファイルで mkdir できない）も旧設定を維持する
unit15() {
    e_header "setup_mise_config: リンク作成に失敗したら旧設定を維持"
    setup_legacy_dir
    : > "$TMP/mise/conf.d"
    local out rc=0
    out="$(setup_mise_config "$TMP/src.toml" "$TMP/mise" 2>&1)" || rc=$?
    if [ "$rc" -ne 0 ] && legacy_kept; then
        ok "失敗を返し、旧設定は維持される"
    else
        ng "リンク作成に失敗したのに旧設定が退避された（戻り値 ${rc}）"
    fi
    case "$out" in
        *"リンクしました"*|*"退避しました"*) ng "失敗したのに成功メッセージが出た" ;;
        *) ok "失敗時に成功メッセージを出さない" ;;
    esac
    # 原因を取り除いて再実行すれば移行が完了する
    rm -f "$TMP/mise/conf.d"
    if setup_mise_config "$TMP/src.toml" "$TMP/mise" >/dev/null 2>&1 && [ ! -e "$TMP/mise/config.toml" ]; then
        ok "原因を解消して再実行すると移行される"
    else
        ng "再実行しても移行されない"
    fi
    teardown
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
    unit9
    unit10
    unit11
    unit12
    unit13
    unit14
    unit15

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての mise 設定テストが成功しました"
    else
        e_failure "一部の mise 設定テストが失敗しました"
    fi
}

main
exit "$ERR"
