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

# ロケールの変数（LC_ で始まるもの、LANG、LANGUAGE）の指定を、コマンドの前に直接付けていないことの検査。
# macOS の bash 5.3 は、コマンド置換などの子のプロセスの中で、LC_ALL=C sort のような一時的な指定を元に戻すときに、
# SIGSEGV で落ちることがある（終了コード 139。出力は正しく届く）。env LC_ALL=C sort と書けば、bash は自分の
# ロケールを変えないので、起きない。Linux では再現しないので、動かすのではなく、書き方を調べる。
#
# 対象: git が追跡している bash と sh のファイルと、Makefile のレシピと $(shell ...) に直接書いた行。
# 対象外: zsh のファイル。文字列として書いてから別のシェルに渡すコード（bash -c '...' など）。文書。
# Makefile の $(foreach ...) の本体と、LINK のようにレシピの外で定義したシェルの関数の本体も、調べない。
# レシピは /bin/sh が実行し（Makefile は SHELL を指定していない）、/bin/sh は、macOS では bash 3.2、
# Linux では dash なので、この不具合の対象ではないためである。
# 読み方は env_locale.awk にある。一時ファイルは作らない。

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

is_makefile() { case "$1" in Makefile|*/Makefile|*.mk) return 0 ;; esac; return 1; }

# find_prefix NAME: 標準入力を NAME の内容として読み、指定を前に付けたコマンドを「行番号:内容」で出力する。
# 読めないか、読み違えたら失敗する
find_prefix() {
    local make=0
    if is_makefile "$1"; then make=1; fi
    env LC_ALL=C awk -v make="$make" -f "$DOTPATH/etc/test/env_locale.awk"
}

# is_bash_file FILE: 名前か 1 行目から、bash か sh が実行するファイルかを調べる。読めなければ 2 を返す。
# 1 行目が zsh なら、名前が .sh でも対象にしない
SHEBANG='^#!.*[/ ](ba|da)?sh( |$)'
is_bash_file() {
    local first=""
    if is_makefile "$1"; then return 0; fi
    case "$1" in .bashrc|.bash_profile) return 0 ;; *.zsh|.zshrc|.zshenv) return 1 ;; esac
    { IFS= read -r first || :; } 2>/dev/null < "$DOTPATH/$1" || return 2
    case "$first" in '#!'*zsh*) return 1 ;; esac
    case "$1" in *.sh|*.bash) return 0 ;; esac
    [[ "$first" =~ $SHEBANG ]]
}

# check_lines DESCRIPTION NAME WANT: 標準入力を NAME の内容として調べ、見つけた行の番号を WANT と比べる。
# bash 3.2 は、コマンド置換の中のヒアドキュメントにある case や引用符を正しく読めないので、標準入力で受け取る
check_lines() {
    local hits
    if hits="$(find_prefix "$2")"; then
        hits="$(printf '%s\n' "$hits" | cut -d : -f 1 | tr '\n' ' ' | sed 's/ $//')"
    else
        hits="読めない"
    fi
    check "$1" is_equal "$hits" "$3"
}

control_checks() {
    e_header "EL-01: 対照"
    check_lines "指定を前に付けたコマンドを見つける" a.sh "1 2 3 4 5 6 8 10 11 12 13 15 17 18 19" <<'END'
LC_ALL=C sort file
a="$(LC_ALL=C dpkg-query -W "$pkg" 2>&1)" || rc=$?
printf x | LC_ALL="$loc" sort
if ! LC_CTYPE=C sort a; then LANG=C sort b; fi
HOME="$HOME" LC_ALL=C awk 1
LC_ALL=C GNUPGHOME="$home" gpg \
    --batch
LANGUAGE=en \
    ls
done < <(LC_ALL=C sort x)
case "$x" in a) LC_ALL=C sort ;; esac
f() { LC_ALL=C sort; }
echo `LC_ALL=C sort x`
cat <<EOF
$(LC_ALL=C sort x)
EOF
2>/dev/null LC_ALL=C sort x
x="${y:-$(LC_ALL=C sort)}"
LC_ALL=C read -r line
END
    check_lines "ほかの書き方と、コメントと、文字列の中は、見つけない" a.sh "" <<'END'
env LC_ALL=C sort file
# LC_ALL=C sort
echo a # ; LC_ALL=C sort
export LC_ALL=C
LC_ALL=C
LC_ALL=C; sort file
env -i HOME="$HOME" LANG=C PATH="$PATH" sort
vars=(HOME="$H" LANG=C TERM=x)
run_it LANG=C sort
echo 'x; LC_ALL=C sort' "y; LC_ALL=C sort" $'\'; LC_ALL=C sort'
bash -c '
    LC_ALL=C sort
'
cat <<'EOF'
LC_ALL=C sort
EOF
cat <<EOF
LC_ALL=C sort
EOF
MY_LANG=C sort
echo "${x#"${x%%[! ]*}"}" "${x//\'/}" $((1 << 2)) x#y
case LC_ALL=C in LC_ALL=*) ;; esac
END
    check_lines "Makefile は、レシピと \$(shell ...) に直接書いた行だけを調べる" Makefile "4 6 7 9" <<'END'
export LC_ALL = C
LANG=C
# $(shell LC_ALL=C sort)
FILES := $(shell LC_ALL=C sort x)
all: $(FILES)
	@LC_ALL=C sort "$(X)"
	@env LC_ALL=C sort $$(LC_ALL=C sort x)
	@for f in $(FILES); do \
		LC_ALL=C sort "$$f"; \
	done
	@env LC_ALL=C sort 'LC_ALL=C sort'
END
    check_lines "引用符が閉じていなければ、読めないと伝える" a.sh "読めない" <<< 'echo "a'
    check_lines "括弧が合わなければ、読めないと伝える" a.sh "読めない" <<< 'echo $(a'
}

file_checks() {
    local file rc hits line name note found="" broken="" listed=0 total=0 seen="//"
    e_header "EL-02: ロケールを一時的に指定するときは、env を使う"
    can_list_repo_files "EL-02" || return 0
    # 名前に // は現れないので、一覧を最後まで作れたことの目印に使う
    while IFS= read -r -d '' file; do
        if [ "$file" = "//end" ]; then listed=1; break; fi
        file="${file#./}"
        name="$(display_name "$file")"
        rc=0
        is_repo_file "$file" || rc=$?
        case "$rc" in 0) ;; 3) broken="$broken$name"$'\n'; continue ;; *) continue ;; esac
        is_bash_file "$file" || rc=$?
        [ "$rc" -ne 1 ] || continue
        total=$((total + 1))
        seen="$seen$file//"
        if [ "$rc" -ne 0 ] || ! hits="$(find_prefix "$file" 2>/dev/null < "$DOTPATH/$file")"; then
            broken="$broken$name"$'\n'
            continue
        fi
        [ -n "$hits" ] || continue
        while IFS= read -r line; do found="$found$name:$line"$'\n'; done <<< "$hits"
    done < <(list_repo_files && printf '//end\0')

    check "ファイルの一覧を最後まで読めた" [ "$listed" -eq 1 ]
    check "$total 個のファイルに、指定を前に付けたコマンドが無い" is_equal "$found" ""
    if [ -n "$found" ]; then
        echo "LC_ALL=C コマンド ではなく、env LC_ALL=C コマンド と書いてください。" | e_indent
        echo "関数と組み込みのコマンドは、サブシェルの中で export してから呼んでください。" | e_indent
    fi
    check "読めなかったファイルが無い" is_equal "$broken" ""
    # 拡張子の無いもの、Makefile、テスト自身
    for file in etc/install etc/test/mock/brew .config/sketchybar/sketchybarrc .bashrc Makefile etc/init/linux/10_install.sh etc/test/env_locale_test.sh; do
        note=""
        if is_makefile "$file"; then note="（レシピと \$(shell ...) に直接書いた行だけ）"; fi
        case "$seen" in
            *"//$file//"*) e_success "$file も調べる$note" ;;
            *) e_failure "$file も調べる$note"; ERR=1 ;;
        esac
    done
    for file in bin/tmuxx .zshrc etc/bench/zsh_startup_loop.zsh; do
        case "$seen" in
            *"//$file//"*) e_failure "zsh の $file は調べない"; ERR=1 ;;
            *) e_success "zsh の $file は調べない" ;;
        esac
    done
}

# 不具合は bash の版によるので、どの bash でテストを実行しているかを記録に残す
echo "テストを実行している bash: ${BASH_VERSION}（$(command -v bash)、$(uname -sm)）" | e_indent
control_checks
file_checks

if [ "$ERR" -eq 0 ]; then
    e_success "すべてのロケールの指定の検査が成功しました"
else
    e_failure "一部のロケールの指定の検査が失敗しました"
fi
exit "$ERR"
