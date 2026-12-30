#!/bin/bash
# 対照の検査では、シェルに展開させない文字列を使う
# shellcheck disable=SC2016

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/shellcheck_targets.sh

ERR=0
export ERR
#
# -- END

# 変数の直後に、波括弧なしで全角の文字を置いていないことの検査。
# macOS の bash 3.2 は、全角の文字の先頭のバイトまでを変数の名前と読むことがある。set -u のスクリプトは、
# そこで止まる。Linux の新しい bash では起きないので、動かすのではなく、書き方を調べる。
#
# 対象: git が追跡している bash、sh、zsh のファイルと、Makefile（macOS の /bin/sh も bash 3.2 である）。
#       README.md や docs/ などの文書（*.md）の、bash、sh、zsh のコードブロック。
# zsh も対象にするのは、UTF-8 のロケールで、仮名と漢字を変数の名前の一部と読むためである（BV-03）。
# 対象外:
#   - .gitconfig など、シェルのコードではないファイル（.gitconfig のコメントに 1 か所ある）
#   - PowerShell（*.ps1）。bash でも zsh でも実行しない
#   - Containerfile と .github/workflows/ の中のコマンド。利用者の機械では動かず、CI とコンテナで実行して確かめる

# ASCII の文字とタブのほかを、全角の文字とみなす。バイトで比べるため、LC_ALL=C で使う
WIDE='\$[A-Za-z_][A-Za-z0-9_]*[^ -~'$'\t'']'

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

# find_wide: 標準入力のうち、波括弧の無い書き方がある行を「行番号:内容」で出力する
find_wide() { LC_ALL=C grep -n "$WIDE" || :; }

# code_blocks: 標準入力の Markdown のうち、bash、sh、zsh のコードブロックの中だけを残す。
# 行番号が変わらないように、ほかの行は空にする
code_blocks() {
    LC_ALL=C awk '
        /^[ \t]*```/ {
            lang = $0
            sub(/^[ \t]*```/, "", lang)
            sub(/[ \t].*/, "", lang)
            on = !open && (lang == "bash" || lang == "sh" || lang == "zsh")
            open = !open
            print ""
            next
        }
        { print on ? $0 : "" }'
}

# list_shell_files: 調べるシェルのファイルを、相対パスで出力する。
# ShellCheck と zsh -n の対象（まだ git に足していないファイルも入る）に、追跡しているほかのファイルを足す
list_shell_files() {
    local file
    {
        { list_shellcheck_targets; list_zsh_targets; } | while IFS= read -r file; do
            printf '%s\n' "${file#"$DOTPATH"/}"
        done
        while IFS= read -r file; do
            [ -f "$DOTPATH/$file" ] || continue
            case "$file" in
                *.sh|*.zsh|.zshrc|.zshenv|Makefile) echo "$file" ;;
                *) if head -n 1 "$DOTPATH/$file" | LC_ALL=C grep -Eq '^#!.*[/ ](ba|da|z)?sh( |$)'; then echo "$file"; fi ;;
            esac
        done < <(printf '%s\n' "$REPO_FILES")
    } | LC_ALL=C sort -u
}

control_checks() {
    e_header "BV-01: 対照"
    check "波括弧の無い書き方を見つける" is_equal "$(printf 'a="$%s、$b"\n' a | find_wide)" "$(printf '1:a="$%s、$b"' a)"
    check "波括弧のある書き方は許す" is_equal "$(echo 'a="${a}、$b"' | find_wide)" ""
    check "コードブロックの中だけを、もとの行番号で調べる" is_equal "$(printf '%s\n' '@a、' '```bash' '@b、' '```' '@c、' \
        '   ```sh' '   @d、' '   ```' '```text' '@e、' '```' '```zsh' '@f、' '```' | tr '@' '$' | code_blocks | find_wide | cut -d: -f1 | tr '\n' ' ')" "3 7 13 "
}

file_checks() {
    e_header "BV-02: 全角の文字の直前の変数は、波括弧で囲む"
    local file files found="" hit total=0 blocks=0 text
    files="$(list_shell_files)"
    while IFS= read -r file; do
        total=$((total + 1))
        hit="$(find_wide < "$DOTPATH/$file" | sed "s#^#${file}:#")"
        found="$found${hit:+$hit$'\n'}"
    done < <(printf '%s\n' "$files")
    check "シェルの $total 個のファイルに、波括弧の無い書き方が無い" is_equal "$found" ""
    check "調べるファイルがある" [ "$total" -gt 1 ]
    # 拡張子の無いもの、ShellCheck の対象に無いもの、zsh のもの
    for file in etc/install etc/test/mock/brew .zshrc bin/tmuxx Makefile; do
        check "$file も調べる" is_equal "$(printf '%s\n' "$files" | grep -Fx "$file")" "$file"
    done

    found=""
    while IFS= read -r file; do
        case "$file" in *.md) ;; *) continue ;; esac
        [ -f "$DOTPATH/$file" ] || continue
        text="$(code_blocks < "$DOTPATH/$file")"
        # 前後の空の行だけなら、コードブロックが無い
        case "$text" in *[!$'\n']*) blocks=$((blocks + 1)) ;; esac
        hit="$(printf '%s\n' "$text" | find_wide | sed "s#^#${file}:#")"
        found="$found${hit:+$hit$'\n'}"
    done < <(printf '%s\n' "$REPO_FILES")
    check "$blocks 個の文書のコードブロックに、波括弧の無い書き方が無い" is_equal "$found" ""
    check "調べるコードブロックがある" [ "$blocks" -gt 0 ]
}

# zsh を対象にする理由を確かめる。起きなくなったら、対象から外してよい
zsh_checks() {
    e_header "BV-03: zsh も、変数の直後の仮名と漢字を、名前の一部と読む"
    test_require zsh "BV-03" || return 0
    local loc char got
    loc="$(locale -a 2>/dev/null | grep -Ei '^(C|en_US|ja_JP)\.utf-?8$' | LC_ALL=C sort | awk 'NR == 1')"
    if [ -z "$loc" ]; then
        test_skip "BV-03" "UTF-8 のロケールがありません"
        return 0
    fi
    echo "$(zsh --version)、ロケール: $loc" | e_indent
    for char in を 漢 （ 。; do
        got="$(LC_ALL="$loc" zsh -fuc 'eval "a=x; print -r -- \"\$a$1\""' - "$char" 2>/dev/null)" || got="名前の一部と読む"
        echo "直後が「${char}」: $got" | e_indent
        case "$char" in
            を|漢) check "「${char}」を名前の一部と読む" is_equal "$got" "名前の一部と読む" ;;
        esac
        check "「${char}」の前を波括弧で囲めば、正しく読む" is_equal \
            "$(LC_ALL="$loc" zsh -fuc 'eval "a=x; print -r -- \"\${a}$1\""' - "$char" 2>&1)" "x$char"
    done
}

if REPO_FILES="$(list_repo_files)"; then
    control_checks
    file_checks
    zsh_checks
else
    e_failure "リポジトリのファイルの一覧を作れません"
    ERR=1
fi

if [ "$ERR" -eq 0 ]; then
    e_success "すべての全角の文字の検査が成功しました"
else
    e_failure "一部の全角の文字の検査が失敗しました"
fi
exit "$ERR"
