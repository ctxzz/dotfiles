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

# zsh の更新で消えた場所を指す FPATH を、子のプロセスに引き継がせない（引き継いでも、
# コマンドのたびにエラーを出さない）ことのテスト。番号は docs/design/05a-init-upgrade.md 4.7 節に対応する。
# 環境変数は引き継がず、HOME は一時ディレクトリにする。brew はスタブに置き換える。
# 「対照」は、修正を外した写しで問題が再現することを確かめる。再現しなければ、
# そのテストは修正を検査できていないので、失敗とする。

BASE="$DOTPATH/.zsh/00_base.zsh"
ENV_FILE="$DOTPATH/.zshenv"
COMPLETION="$DOTPATH/.zsh/20_completion.zsh"
UNEXPORT="typeset +x FPATH"
MISSING="colors: function definition file not found"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/zsh_fpath_test.XXXXXX")"
trap 'rm -rf "${TMP:?}"' EXIT

# 更新で消えた場所の代わり。作らない
STALE="$TMP/Cellar/zsh/0.0.1/share/zsh/functions"

mkdir "$TMP/home" "$TMP/bin"
cat > "$TMP/brew" <<'STUB'
#!/bin/bash
# brew shellenv zsh の出力のうち、fpath に関係する 2 行
[ "$*" = "shellenv" ] || exit 1
echo 'fpath[1,0]="/stub/share/zsh/site-functions";'
echo 'export FPATH;'
STUB
chmod +x "$TMP/brew"

# check DESCRIPTION COMMAND...
check() {
    local desc="$1"; shift
    if "$@"; then
        e_success "$desc"
    else
        e_failure "$desc"
        ERR=1
    fi
}

# check で間接的に呼ぶ
# shellcheck disable=SC2317,SC2329
is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }

# run_zsh [VAR=VALUE...] -- ARGS...: 環境変数を引き継がずに zsh を実行する。
# 標準出力は $TMP/out、標準エラーは $TMP/err、終了コードは RC に入れる
run_zsh() {
    local vars=()
    while [ "$1" != "--" ]; do
        vars+=("$1")
        shift
    done
    shift
    RC=0
    env -i HOME="$TMP/home" PATH="$TMP/bin" LANG=C ${vars[@]+"${vars[@]}"} \
        "$ZSH_BIN" "$@" > "$TMP/out" 2> "$TMP/err" || RC=$?
}

# exports_fpath: 直前の run_zsh で、子のプロセスの環境に FPATH があったか
# shellcheck disable=SC2317,SC2329
exports_fpath() { grep -q '^FPATH=' "$TMP/out"; }
# shellcheck disable=SC2317,SC2329
hides_fpath() { ! exports_fpath || { grep '^FPATH=' "$TMP/out" | e_indent; return 1; }; }
# shellcheck disable=SC2317,SC2329
is_quiet() { [ ! -s "$TMP/err" ] || { e_indent < "$TMP/err"; return 1; }; }
# shellcheck disable=SC2317,SC2329
reports_missing() { grep -qF "$MISSING" "$TMP/err"; }

# next_code FILE LINE: FILE で LINE（前後の空白を除く）の次にある、コメントではない行
next_code() {
    awk -v want="$2" '
        { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
        /^#/ || /^$/ { next }
        found { print; exit }
        $0 == want { found = 1 }
    ' "$1"
}

static_checks() {
    e_header "FP-01: 書き方（zsh が無くても確かめる）"
    # shellcheck disable=SC2016
    check "00_base.zsh は brew shellenv の直後に FPATH の export を外す" \
        is_equal "$(next_code "$BASE" 'eval "$(/opt/homebrew/bin/brew shellenv)"')" "$UNEXPORT"
    check ".zshenv は fpath を export しない形で宣言する" \
        is_equal "$(grep -E '^[[:space:]]*(typeset|export|declare)[^#]*(fpath|FPATH)' "$ENV_FILE")" "typeset -gU fpath"
    check "colors を、見つからないときに黙って飛ばす形でだけ呼ぶ" \
        is_equal "$(cat "$ENV_FILE" "$DOTPATH"/.zsh/*.zsh | grep -E '&&[[:space:]]*colors|^[[:space:]]*colors' | sort -u)" \
        "autoload -Uz colors && colors 2>/dev/null"
}

# base_copy FILE: 00_base.zsh の写しを作る。brew の場所だけをスタブに変える。
# 絶対パスで書かれた brew は、PATH を空にしても実行される。brew に触れる行（コメントを除く）が
# 期待する 2 行と完全に一致しなければ、本物を実行しうるので、失敗を返す
base_copy() {
    local want got
    # shellcheck disable=SC2016
    want='if [[ -x $FAKE_BREW ]]; then
eval "$($FAKE_BREW shellenv)"'
    # shellcheck disable=SC2016
    sed 's|/opt/homebrew/bin/brew|$FAKE_BREW|g' "$BASE" > "$1" || return 1
    got="$(sed 's/^[[:space:]]*//' "$1" | grep -v '^#' | grep -i 'brew')" || got=""
    is_equal "$got" "$want"
}

# run_base FILE [VAR=VALUE...]: FILE を読み込んだあとの、子のプロセスの環境と fpath を出力する。
# PATH は空のディレクトリなので、direnv と mise の初期化は行わない
run_base() {
    local file="$1"; shift
    # shellcheck disable=SC2016
    run_zsh FAKE_BREW="$TMP/brew" "$@" -- -f -c \
        'source "$1"; /usr/bin/env; print -r -- "first=$fpath[1]"; print -r -- "last=$fpath[-1]"' _ "$file"
}

unexport_checks() {
    e_header "FP-02: brew shellenv のあとで FPATH を export しない"
    if ! base_copy "$TMP/base.zsh"; then
        e_failure "brew をスタブに置き換えられないため、00_base.zsh の写しを実行しません"
        ERR=1
        return 0
    fi
    e_success "写しの brew は、すべてスタブに変わっている"
    test_require zsh "FP-02" || return 0

    run_base "$TMP/base.zsh"
    check "終了コードが 0" is_equal "$RC" 0
    check "エラーを出さない" is_quiet
    check "子のプロセスの環境に FPATH が無い" hides_fpath
    check "brew shellenv が足した場所は fpath に残る" \
        is_equal "$(grep '^first=' "$TMP/out")" "first=/stub/share/zsh/site-functions"

    run_base "$TMP/base.zsh" FPATH="$TMP/one:$TMP/two"
    check "先に export されていた FPATH（~/.zprofile の分）も、子のプロセスの環境から外れる" hides_fpath
    check "fpath の中身は変わらない" is_equal "$(grep '^last=' "$TMP/out")" "last=$TMP/two"

    grep -vF "$UNEXPORT" "$TMP/base.zsh" > "$TMP/base_old.zsh"
    run_base "$TMP/base_old.zsh"
    check "対照: 修正を外した写しでは、子のプロセスの環境に FPATH がある" exports_fpath
}

# old_colors FILE: 修正の前の書き方に戻した内容を出力する
old_colors() {
    sed 's/^autoload -Uz colors.*/autoload -Uz colors \&\& colors/' "$1"
}

zshenv_checks() {
    e_header "FP-03: 消えた場所を指す FPATH を引き継いだ .zshenv"
    test_require zsh "FP-03" || return 0
    local fpath_ok red=$'\033[31m' print_red
    # shellcheck disable=SC2016
    print_red='print -r -- "${fg[red]}"'

    cp "$ENV_FILE" "$TMP/home/.zshenv"
    run_zsh FPATH="$STALE" -- -c 'print done'
    check "終了コードが 0" is_equal "$RC" 0
    check "後のコマンドが実行される" is_equal "$(< "$TMP/out")" "done"
    check "標準エラーに何も出さない" is_quiet

    # shellcheck disable=SC2016
    run_zsh FPATH="$STALE" -- -c 'source "$1"; print done' _ "$COMPLETION"
    check "20_completion.zsh も、標準エラーに何も出さない" is_quiet

    run_zsh -- -c "$print_red"
    check "FPATH を引き継がなければ、colors が使える" is_equal "$(< "$TMP/out")" "$red"
    # shellcheck disable=SC2016
    run_zsh -- -f -c 'print -r -- "$FPATH"'
    fpath_ok="$(< "$TMP/out")"
    run_zsh FPATH="$fpath_ok" -- -c "$print_red"
    check "正しい FPATH を引き継いでも、colors が使える" is_equal "$(< "$TMP/out")" "$red"
    check "正しい FPATH では、標準エラーに何も出さない" is_quiet

    old_colors "$ENV_FILE" > "$TMP/home/.zshenv"
    run_zsh FPATH="$STALE" -- -c 'print done'
    check "対照: 修正を外した .zshenv では、エラーが出る" reports_missing

    cp "$ENV_FILE" "$TMP/home/.zshenv"
    old_colors "$COMPLETION" > "$TMP/completion_old.zsh"
    # shellcheck disable=SC2016
    run_zsh FPATH="$STALE" -- -c 'source "$1"; print done' _ "$TMP/completion_old.zsh"
    check "対照: 修正を外した 20_completion.zsh では、エラーが出る" reports_missing
}

declare_checks() {
    e_header "FP-04: .zshenv の fpath の宣言"
    test_require zsh "FP-04" || return 0
    local old=no dup="$TMP/one:$TMP/two:$TMP/one" new_fpath print_fpath
    # shellcheck disable=SC2016
    print_fpath='print -rl -- $fpath'
    cp "$ENV_FILE" "$TMP/home/.zshenv"
    run_zsh -- -c '/usr/bin/env'
    check ".zshenv だけでは、子のプロセスの環境に FPATH が無い" hides_fpath
    run_zsh FPATH="$dup" -- -c "$print_fpath"
    new_fpath="$(< "$TMP/out")"
    check "重複した場所は 1 つにまとまる" \
        is_equal "$(grep -cxF "$TMP/one" "$TMP/out") $(grep -cxF "$TMP/two" "$TMP/out")" "1 1"
    # 以前の宣言（-x 付き）の動作は zsh の版によって変わりうるので、記録だけを残す
    sed 's/^typeset -gU fpath$/typeset -gx -U fpath/' "$ENV_FILE" > "$TMP/home/.zshenv"
    run_zsh -- -c '/usr/bin/env'
    if exports_fpath; then old=yes; fi
    run_zsh FPATH="$dup" -- -c "$print_fpath"
    check "fpath の中身と順序は、以前の宣言（-x 付き）と同じ" is_equal "$new_fpath" "$(< "$TMP/out")"
    echo "    $("$ZSH_BIN" --version): 以前の宣言（typeset -gx -U fpath）で FPATH を export するか: $old"
}

ZSH_BIN="$(command -v zsh)" || ZSH_BIN=""
RC=0
static_checks
unexport_checks
zshenv_checks
declare_checks

if [ "$ERR" -eq 0 ]; then
    e_success "すべての FPATH のテストが成功しました"
else
    e_failure "一部の FPATH のテストが失敗しました"
fi
exit "$ERR"
