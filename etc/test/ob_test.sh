#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが未設定の場合はスクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# zsh が無い環境ではスキップ（ob 系は zsh 関数のため）
test_require zsh "ob テスト" || exit "$ERR"

FUNCS="$DOTPATH/.zsh/10_functions.zsh"
DATE="$(date +%Y%m%d)"
OB_TMP=""    # Vault と、zsh に渡す HOME を置く
VAULT=""

# 偽の Vault を構築
setup_vault() {
    OB_TMP="$(mktemp -d "${TMPDIR:-/tmp}/ob-test.XXXXXX")" || exit 1
    VAULT="$OB_TMP/vault"
    mkdir "$VAULT" "$OB_TMP/home" || exit 1
    mkdir -p \
        "$VAULT/00_Inbox" \
        "$VAULT/10_Memo/11_Meetings" \
        "$VAULT/10_Memo/12_Events" \
        "$VAULT/10_Memo/13_Lectures" \
        "$VAULT/10_Memo/14_Workshops" \
        "$VAULT/10_Memo/19_Misc" \
        "$VAULT/20_Note/21_Projects" \
        "$VAULT/20_Note/22_Research" \
        "$VAULT/99_Archive" \
        "$VAULT/System/Templates"
    printf 'QUICK_TEMPLATE_MARKER\n'    > "$VAULT/System/Templates/Quick.md"
    printf 'MEETINGS_TEMPLATE_MARKER\n' > "$VAULT/System/Templates/Meetings.md"
}

teardown_vault() {
    [ -n "$OB_TMP" ] && [ -d "$OB_TMP" ] && rm -rf "$OB_TMP"
    OB_TMP="" VAULT=""
}

# ob_zsh ARGS...: 一時 Vault を指定して zsh -c を実行する。
# -f が無いと、利用者の .zshenv が OBSIDIAN_VAULT を変え、本物の Vault に書き込むことがある。
# HOME も替える。OBSIDIAN_VAULT が無いときの既定の Vault は、HOME の下にあるためである
ob_zsh() {
    HOME="$OB_TMP/home" OBSIDIAN_VAULT="$VAULT" EDITOR=true zsh -f -c "$@"
}

# bash から zsh 関数 _ob_new を実行（エディタ起動・プロンプトは抑止）
ob_new() {
    ob_zsh '
        source "$1"
        _ob_new "$2" "$3"
    ' _ "$FUNCS" "$1" "$2"
}

# bash から _ob_notebooks を実行
ob_notebooks() {
    ob_zsh 'source "$1"; _ob_notebooks' _ "$FUNCS"
}

# bash から _ob_dirs を実行
ob_dirs() {
    ob_zsh 'source "$1"; _ob_dirs "$2"' _ "$FUNCS" "$1"
}

assert_file() {
    local path="$1" desc="$2"
    if [ -f "$path" ]; then
        e_success "$desc: $(basename "$path")"
    else
        e_failure "$desc: 期待したファイルが無い ($path)"
        ERR=1
    fi
}

assert_no_file() {
    local path="$1" desc="$2"
    if [ ! -f "$path" ]; then
        e_success "$desc"
    else
        e_failure "$desc: 想定外のファイルが存在 ($path)"
        ERR=1
    fi
}

# 10_Memo 配下とエイリアスは日付付き＋テンプレ解決
unit1() {
    e_header "10_Memo: エイリアス解決・日付プレフィックス・テンプレート"
    setup_vault
    ob_new meeting "週次MTG"
    local f="$VAULT/10_Memo/11_Meetings/${DATE}_週次mtg.md"
    assert_file "$f" "meeting は日付付きで作成される"
    if [ -f "$f" ] && grep -q MEETINGS_TEMPLATE_MARKER "$f"; then
        e_success "Meetings.md テンプレートが適用される"
    else
        e_failure "Meetings.md テンプレートが適用されていない"
        ERR=1
    fi
    teardown_vault
}

# 00_Inbox は日付付き
unit2() {
    e_header "00_Inbox: 日付プレフィックス付き"
    setup_vault
    ob_new inbox "メモ"
    assert_file "$VAULT/00_Inbox/${DATE}_メモ.md" "inbox は日付付きで作成される"
    teardown_vault
}

# 20_Note 配下は日付なし（名前一致で解決）＋テンプレは Quick.md にフォールバック
unit3() {
    e_header "20_Note: 日付なし・名前解決・テンプレフォールバック"
    setup_vault
    ob_new research "量子計算"
    local dated="$VAULT/20_Note/22_Research/${DATE}_量子計算.md"
    local plain="$VAULT/20_Note/22_Research/量子計算.md"
    assert_file "$plain" "research は日付なしで作成される"
    assert_no_file "$dated" "research に日付は付かない"
    if [ -f "$plain" ] && grep -q QUICK_TEMPLATE_MARKER "$plain"; then
        e_success "専用テンプレ不在時は Quick.md にフォールバックする"
    else
        e_failure "Quick.md フォールバックが効いていない"
        ERR=1
    fi
    teardown_vault
}

# 99_Archive も日付なし。番号接頭辞を除いた名前(大小無視)で解決できる
unit4() {
    e_header "99_Archive / 番号接頭辞を除いた名前での解決"
    setup_vault
    ob_new archive "古いメモ"
    assert_file "$VAULT/99_Archive/古いメモ.md" "archive は日付なしで作成される"
    ob_new projects "新規PJ"
    assert_file "$VAULT/20_Note/21_Projects/新規pj.md" "projects -> 21_Projects に解決される"
    teardown_vault
}

# _ob_notebooks は System を除く全フォルダ(中間階層・最下層の両方)を列挙する
unit5() {
    e_header "_ob_notebooks: 全フォルダ(中間階層含む)を列挙"
    setup_vault
    local out
    out="$(ob_notebooks)"
    if contains "$out" "10_Memo/11_Meetings" && contains "$out" "20_Note/22_Research" && contains "$out" "00_Inbox"; then
        e_success "最下層のノートブックが列挙される"
    else
        e_failure "最下層のノートブックが列挙されない"
        ERR=1
    fi
    if contains "$out" "System"; then
        e_failure "System 配下が除外されていない"
        ERR=1
    else
        e_success "System 配下は除外される"
    fi
    # 中間フォルダ(サブフォルダを持つ)も、その直下にノートを作れるよう列挙する
    if printf '%s\n' "$out" | grep -qx "10_Memo" && printf '%s\n' "$out" | grep -qx "20_Note"; then
        e_success "中間フォルダ(10_Memo, 20_Note)も列挙される"
    else
        e_failure "中間フォルダが列挙されていない"
        ERR=1
    fi
    teardown_vault
}

# 中間フォルダも名前解決の対象になり、その直下にノートを作成できる(ユーザ要望)
unit6() {
    e_header "中間フォルダ直下へのノート作成"
    setup_vault
    # "note" は 20_Note(中間フォルダ)に番号接頭辞を除いた名前で解決される。
    # 中間フォルダが _ob_notebooks に含まれて初めて成立する。
    ob_new note "中間メモ"
    assert_file "$VAULT/20_Note/中間メモ.md" "中間フォルダ 20_Note(note) 直下に作成できる"
    teardown_vault
}

# ob cd の候補: vault ルートから部分一致(大小無視)で検索、隠しフォルダは除外
unit7() {
    e_header "ob cd: vault 内フォルダの検索"
    setup_vault
    mkdir -p "$VAULT/.obsidian/plugins"
    local out
    out="$(ob_dirs research)"
    if [ "$out" = "20_Note/22_Research" ]; then
        e_success "部分一致(大小無視)でフォルダが見つかる"
    else
        e_failure "research の検索結果が想定外: '$out'"
        ERR=1
    fi
    out="$(ob_dirs memo)"
    if printf '%s\n' "$out" | grep -qx "10_Memo" && printf '%s\n' "$out" | grep -qx "10_Memo/11_Meetings"; then
        e_success "中間フォルダ・配下フォルダの両方がヒットする"
    else
        e_failure "memo の検索結果が想定外: '$out'"
        ERR=1
    fi
    out="$(ob_dirs)"
    if printf '%s\n' "$out" | grep -qx "." && printf '%s\n' "$out" | grep -qx "System/Templates"; then
        e_success "query なしは vault ルートを含む全フォルダが候補"
    else
        e_failure "query なしの候補が想定外"
        ERR=1
    fi
    if contains "$out" "obsidian"; then
        e_failure "隠しフォルダ(.obsidian)が除外されていない"
        ERR=1
    else
        e_success "隠しフォルダ(.obsidian)は除外される"
    fi
    if [ -z "$(ob_dirs no_such_folder)" ]; then
        e_success "一致なしは候補が空"
    else
        e_failure "一致なしで候補が出ている"
        ERR=1
    fi
    teardown_vault
}

# 呼び出し元の .zshenv が OBSIDIAN_VAULT を変えても、一時 Vault だけを使う
unit8() {
    e_header "利用者の zsh の設定を読まない"
    local base out before
    setup_vault
    # 失敗しても被害が無いよう、使い捨ての HOME と Vault を指す
    base="$(mktemp -d "${TMPDIR:-/tmp}/ob-test.XXXXXX")" || exit 1
    mkdir -p "$base/home" "$base/outer/00_Inbox" "$base/outer/outer_only"
    printf 'export OBSIDIAN_VAULT=%q\n: > %q\n' "$base/outer" "$base/zshenv-was-read" > "$base/home/.zshenv"
    before="$(find "$base" | env LC_ALL=C sort)"
    ZDOTDIR="$base/home" HOME="$base/home" ob_new inbox "隔離"
    assert_file "$VAULT/00_Inbox/${DATE}_隔離.md" "ノートは一時 Vault に作成される"
    out="$(ZDOTDIR="$base/home" HOME="$base/home" ob_notebooks)
$(ZDOTDIR="$base/home" HOME="$base/home" ob_dirs)"
    if contains "$out" "22_Research" && ! contains "$out" "outer_only"; then
        e_success "一覧と検索は一時 Vault を調べる"
    else
        e_failure "一覧か検索が、外の Vault を調べている"
        ERR=1
    fi
    if [ "$(find "$base" | env LC_ALL=C sort)" = "$before" ]; then
        e_success ".zshenv を読まず、外の Vault が変わらない"
    else
        e_failure ".zshenv を読んだか、外の Vault に書き込んだ"
        ERR=1
    fi
    rm -rf "${base:?}"
    teardown_vault
}

# メイン処理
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
        e_success "すべての ob テストが成功しました"
    else
        e_failure "一部の ob テストが失敗しました"
    fi
}

main
exit "$ERR"
