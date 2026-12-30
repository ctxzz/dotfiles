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
#   - リンクと、リンクのディレクトリの中のファイル。リポジトリの外を読んで表示しないよう、開かずに、名前だけを出す
#   - Containerfile と .github/workflows/ の中のコマンド。利用者の機械では動かず、CI とコンテナで実行して確かめる

# 引数に checks を渡すと、検査（BV-01 〜 BV-03）だけを行う。検査そのもののテスト（BV-04 〜 BV-07）が、
# 使い捨てのリポジトリに置いた写しを起動するときに使う

# lock PERM FILE...: FILE から u+PERM を外す。もとの権限は umask で変わるため、戻すときは、外した分だけを戻す
LOCK_PERM=""
LOCKED=()
lock() {
    LOCK_PERM="$1"; shift
    LOCKED=("$@")
    chmod "u-$LOCK_PERM" "$@"
}
unlock() {
    [ -n "$LOCK_PERM" ] || return 0
    chmod "u+$LOCK_PERM" "${LOCKED[@]}"
    LOCK_PERM=""
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/bash32_test.XXXXXX")" || exit 1
trap 'unlock; rm -rf "${TMP:?}"' EXIT
TMP="$(unset CDPATH; cd -P "$TMP" && pwd -P)"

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

# find_wide: 標準入力のうち、波括弧の無い書き方がある行を「行番号:内容」で出力する。
# grep は、見つからなければ 1、エラーなら 2 以上を返す。エラーのときだけ失敗する
find_wide() {
    local rc=0
    LC_ALL=C grep -n -e "$WIDE" || rc=$?
    [ "$rc" -le 1 ]
}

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

# list_known_targets: ShellCheck と zsh -n の対象を出力する。まだ git に足していないファイルも入る。
# どちらの一覧も、bin/ の中のファイルの 1 行目を head で読む。リンクの先を読まず、読めなかったものを
# 見落とさないように、head を置き換える
# shellcheck disable=SC2317,SC2329
list_known_targets() (
    head() {
        local file="${3#"$DOTPATH"/}"
        is_repo_file "$file" || return 0
        command head "$@" 2>/dev/null || printf '%s\0' "$file" >> "$TMP/unreadable"
    }
    list_shellcheck_targets
    list_zsh_targets
)

# is_shell_file FILE: 名前か 1 行目から、シェルのファイルかを調べる。読めなければ 2 を返す
SHEBANG='^#!.*[/ ](ba|da|z)?sh( |$)'
is_shell_file() {
    local first=""
    case "$1" in *.sh|*.zsh|.zshrc|.zshenv|Makefile) return 0 ;; esac
    { IFS= read -r first || :; } < "$DOTPATH/$1" || return 2
    [[ "$first" =~ $SHEBANG ]]
}

FOUND=""     # 見つかった違反（「名前:行番号:内容」）
# / の連続は名前に現れないので、次の 2 つは // で区切る
SEEN="//"    # 調べたシェルのファイル
BROKEN="//"  # 調べる処理が失敗したファイル
TOTAL=0

broken() {
    case "$BROKEN" in *"//$1//"*) return 0 ;; esac
    BROKEN="$BROKEN$1//"
    echo "調べられません: $(display_name "$1")" | e_indent
}

# add_found FILE HITS: find_wide の結果の各行に、名前を付けて FOUND に足す
add_found() {
    local name line
    [ -n "$2" ] || return 0
    name="$(display_name "$1")"
    while IFS= read -r line; do
        FOUND="$FOUND$name:$line"$'\n'
    done < <(printf '%s\n' "$2")
}

# scan_shell FILE: 1 度だけ調べる
scan_shell() {
    local hits
    case "$SEEN" in *"//$1//"*) return 0 ;; esac
    SEEN="$SEEN$1//"
    TOTAL=$((TOTAL + 1))
    if hits="$(find_wide < "$DOTPATH/$1")"; then add_found "$1" "$hits"; else broken "$1"; fi
}

# add_link FILE: まだ無ければ、TMP/links に足す
add_link() {
    local file
    while IFS= read -r -d '' file; do
        if [ "$file" = "$1" ]; then return 0; fi
    done < "$TMP/links"
    printf '%s\0' "$1" >> "$TMP/links"
}

control_checks() {
    e_header "BV-01: 対照"
    check "波括弧の無い書き方を見つける" is_equal "$(printf 'a="$%s、$b"\n' a | find_wide)" "$(printf '1:a="$%s、$b"' a)"
    check "波括弧のある書き方は許す" is_equal "$(echo 'a="${a}、$b"' | find_wide)" ""
    check "コードブロックの中だけを、もとの行番号で調べる" is_equal "$(printf '%s\n' '@a、' '```bash' '@b、' '```' '@c、' \
        '   ```sh' '   @d、' '   ```' '```text' '@e、' '```' '```zsh' '@f、' '```' | tr '@' '$' | code_blocks | find_wide | cut -d: -f1 | tr '\n' ' ')" "3 7 13 "
}

file_checks() {
    local file rc targets text hits blocks=0
    e_header "BV-02: 全角の文字の直前の変数は、波括弧で囲む"
    can_list_repo_files "BV-02" || return 0
    : > "$TMP/unreadable"
    if ! write_repo_files "$TMP" || ! targets="$(list_known_targets)"; then
        e_failure "リポジトリのファイルの一覧を作れません"
        ERR=1
        return 0
    fi

    while IFS= read -r -d '' file; do
        rc=0
        is_shell_file "$file" || rc=$?
        case "$rc" in
            0) scan_shell "$file" ;;
            2) broken "$file" ;;
        esac
    done < "$TMP/files"
    while IFS= read -r file; do
        case "$file" in "$DOTPATH"/*) file="${file#"$DOTPATH"/}" ;; *) continue ;; esac
        rc=0
        is_repo_file "$file" || rc=$?
        case "$rc" in
            0) scan_shell "$file" ;;
            1) add_link "$file" ;;
            3) broken "$file" ;;
        esac
    done < <(printf '%s\n' "$targets")
    while IFS= read -r -d '' file; do broken "$file"; done < "$TMP/unreadable"
    show_links "$TMP/links" | e_indent
    check "シェルの $TOTAL 個のファイルに、波括弧の無い書き方が無い" is_equal "$FOUND" ""
    check "調べるファイルがある" [ "$TOTAL" -gt 1 ]
    # 拡張子の無いもの、ShellCheck の対象に無いもの、zsh のもの
    for file in etc/install etc/test/mock/brew .zshrc bin/tmuxx Makefile; do
        case "$SEEN" in
            *"//$file//"*) e_success "$file も調べる" ;;
            *) e_failure "$file も調べる"; ERR=1 ;;
        esac
    done

    FOUND=""
    while IFS= read -r -d '' file; do
        case "$file" in *.md) ;; *) continue ;; esac
        if ! text="$(code_blocks < "$DOTPATH/$file")"; then
            broken "$file"
            continue
        fi
        # 空の行だけなら、コードブロックが無い
        case "$text" in *[!$'\n']*) blocks=$((blocks + 1)) ;; *) continue ;; esac
        if hits="$(set -o pipefail; printf '%s\n' "$text" | find_wide)"; then
            add_found "$file" "$hits"
        else
            broken "$file"
        fi
    done < "$TMP/files"
    check "$blocks 個の文書のコードブロックに、波括弧の無い書き方が無い" is_equal "$FOUND" ""
    check "調べるコードブロックがある" [ "$blocks" -gt 0 ]
    check "調べられなかったファイルが無い" [ "$BROKEN" = "//" ]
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

# ---- 検査そのもののテスト ----
# 使い捨てのリポジトリに、このファイルの写しを置いて起動する。本物のリポジトリには何も置かない

REPO=""
OUTSIDE=""  # リポジトリの外
OUT=""
RC=0
MARKER=SYNTHETIC_MARKER

# bad_line: 違反の行。このファイル自身が違反にならないように、printf で作る
bad_line() { printf 'echo "$%s、%s"\n' abc "$MARKER"; }

fixture_git() { env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$REPO" "$@"; }
add_all() { fixture_git add -A; }

# new_repo [nogit]: 違反の無い、最小のリポジトリを作る。nogit なら .git を作らない
new_repo() {
    local dir file
    dir="$(mktemp -d "$TMP/case.XXXXXX")" || exit 1
    REPO="$dir/re po"
    OUTSIDE="$dir/outside"
    mkdir -p "$REPO/etc/lib" "$REPO/etc/test/mock" "$REPO/bin" "$REPO/.zsh" "$OUTSIDE"
    cp "$DOTPATH/etc/lib/vital.sh" "$REPO/etc/lib/"
    for file in test_lib.sh shellcheck_targets.sh bash32_test.sh; do
        cp "$DOTPATH/etc/test/$file" "$REPO/etc/test/"
    done
    for file in etc/install etc/test/mock/brew; do echo '#!/bin/bash' > "$REPO/$file"; done
    echo '#!/bin/zsh' > "$REPO/bin/tmuxx"
    : > "$REPO/.zshrc"
    : > "$REPO/Makefile"
    printf '%s\n' '```bash' 'echo ok' '```' > "$REPO/README.md"
    if [ "${1:-}" != nogit ]; then fixture_git init -q; fi
}

# run_inner [NAME=VALUE...]: REPO の写しで、検査だけを実行する。スキップは、この実行の記録と分ける
run_inner() {
    RC=0
    OUT="$(env -u TEST_SKIP_LOG -u CI DOTPATH="$REPO" "$@" bash "$REPO/etc/test/bash32_test.sh" checks 2>&1 < /dev/null)" || RC=$?
}
# shellcheck disable=SC2317,SC2329
has_out() { case "$OUT" in *"$1"*) return 0 ;; esac; printf '出力に無い: %s\n%s\n' "$1" "$OUT" | e_indent; return 1; }
# shellcheck disable=SC2317,SC2329
no_out() { case "$OUT" in *"$1"*) printf '出力にある: %s\n%s\n' "$1" "$OUT" | e_indent; return 1 ;; esac; }
# shellcheck disable=SC2317,SC2329
rc_is() { [ "$RC" -eq "$1" ] || { printf '終了コード: %s\n%s\n' "$RC" "$OUT" | e_indent; return 1; }; }

# make_tools NAME...: 検査が使うコマンドだけを置いた場所を TOOLS に作る。NAME は置かない
# PATH の 2 つ目のもの（TOOLS/next）も置く。1 つ目が、PATH の次のものを呼ぶ包みのことがあるためである
TOOLS=""
make_tools() {
    local cmd path
    TOOLS="$(mktemp -d "$TMP/tools.XXXXXX")" || exit 1
    mkdir "$TOOLS/next"
    for cmd in bash env git grep awk sed sort head tail cat tr cut wc locale zsh uname find mktemp chmod mkdir rm ls dirname; do
        case " $* " in *" $cmd "*) continue ;; esac
        while IFS= read -r path; do
            if [ ! -L "$TOOLS/$cmd" ]; then
                ln -s "$path" "$TOOLS/$cmd"
            elif [ ! -L "$TOOLS/next/$cmd" ]; then
                ln -s "$path" "$TOOLS/next/$cmd"
            fi
        done < <(type -aP "$cmd")
    done
}

# make_failing CMD: 標準入力に STUB_FAILS があるときだけ、2 を返す CMD を置いた TOOLS を作る
make_failing() {
    make_tools "$1"
    {
        echo '#!/bin/bash'
        printf 'input="$(mktemp %q)"\ncat > "$input"\n' "$TOOLS/input.XXXXXX"
        echo 'while IFS= read -r line; do case "$line" in *STUB_FAILS*) exit 2 ;; esac; done < "$input"'
        printf 'exec %q "$@" < "$input"\n' "$(command -v "$1")"
    } > "$TOOLS/$1"
    chmod +x "$TOOLS/$1"
}

link_checks() {
    e_header "BV-04: リポジトリの外を指すリンクを読まない"
    local cmd before blob
    new_repo
    add_all
    run_inner
    check "対照: 違反が無ければ成功する" rc_is 0
    check "対照: リンクが無ければ、何も表示しない" no_out "リンクのため"

    { echo '#!/bin/bash'; bad_line; } > "$OUTSIDE/script"
    { echo '```bash'; bad_line; echo '```'; } > "$OUTSIDE/doc.md"
    cp "$OUTSIDE/script" "$OUTSIDE/in dir.sh"
    ln -s "$OUTSIDE/script" "$REPO/symlink.sh"
    ln -s "$OUTSIDE/script" "$REPO/no_extension"
    ln -s "$OUTSIDE/doc.md" "$REPO/doc.md"
    add_all
    # 途中のディレクトリがリンク: git には、ふつうのディレクトリの中のファイルとして記録しておく
    blob="$(fixture_git hash-object -w --stdin < /dev/null)"
    fixture_git update-index --add --cacheinfo "100644,$blob,linked/in dir.sh"
    ln -s "$OUTSIDE" "$REPO/linked"
    # git に足していないもの。どちらも、ShellCheck か zsh -n の対象の場所にある
    ln -s "$OUTSIDE/script" "$REPO/bin/untracked"
    ln -s "$OUTSIDE/script" "$REPO/.zsh/untracked.zsh"

    # コマンドに渡された引数を記録する
    make_tools head grep awk sed cat
    for cmd in head grep awk sed cat; do
        printf '#!/bin/bash\nprintf "%%s\\n" "$@" >> %q\nexec %q "$@"\n' "$TOOLS/args" "$(command -v "$cmd")" > "$TOOLS/$cmd"
        chmod +x "$TOOLS/$cmd"
    done
    run_inner PATH="$TOOLS:$TOOLS/next"
    check "リンクがあるだけでは、失敗にしない" rc_is 0
    check "外のファイルの内容を表示しない" no_out "$MARKER"
    check "件数と名前だけを、1 か所に表示する" is_equal \
        "$(printf '%s\n' "$OUT" | grep -A 6 'リンクのため' | sed 's/^ *//')" "リンクのため調べない: 6 件
- doc.md
- linked/in dir.sh
- no_extension
- symlink.sh
- bin/untracked
- .zsh/untracked.zsh"
    check "対照: コマンドに渡したファイルが記録される" grep -q 'bin/tmuxx$' "$TOOLS/args"
    check "リンクを、コマンドに渡さない" is_equal \
        "$(grep 'symlink\|no_extension\|doc\.md\|linked\|untracked' "$TOOLS/args")" ""

    before="$OUT"
    lock r "$OUTSIDE/script" "$OUTSIDE/doc.md" "$OUTSIDE/in dir.sh"
    if (cat "$OUTSIDE/script") > /dev/null 2>&1; then
        test_skip "BV-04 外のファイルを読めない場合" "権限を外しても読める（root など）ため確認できない"
    else
        run_inner PATH="$TOOLS:$TOOLS/next"
        check "外のファイルを読めなくても、結果が変わらない（開いていない）" is_equal "$RC $OUT" "0 $before"
    fi
    unlock
}

name_checks() {
    e_header "BV-05: 名前によって見逃さない"
    local name shown
    local names=(日本語.sh 'quote"case.sh' 'case#1.sh' 'with space.sh' -hyphen.sh -dir/a.sh 'back\slash.sh' 'amp&.sh'
        $'new\nline.sh' 'no#extension' 'doc"#1.md')
    new_repo
    mkdir "$REPO/-dir"
    for name in "${names[@]}"; do
        if ! { : > "$REPO/$name"; } 2>/dev/null; then
            test_skip "BV-05 $(display_name "$name")" "このファイルシステムでは作れません"
            continue
        fi
        case "$name" in
            *.md) { echo '```sh'; bad_line; echo '```'; } > "$REPO/$name" ;;
            *) { echo '#!/bin/sh'; bad_line; } > "$REPO/$name" ;;
        esac
    done
    add_all
    run_inner
    check "失敗する" rc_is 1
    for name in "${names[@]}"; do
        [ -e "$REPO/$name" ] || continue
        shown="$(display_name "$name")"
        check "$shown の違反を、名前と行番号で示す" has_out "$shown:2:echo"
    done
}

failure_checks() {
    e_header "BV-06: 調べる処理の失敗を、違反なしとしない"
    local file
    new_repo
    mkdir "$REPO/closed"
    for file in unreadable.sh no_ext unreadable.md closed/a.sh; do : > "$REPO/$file"; done
    add_all
    : > "$REPO/bin/untracked"
    lock r "$REPO/unreadable.sh" "$REPO/no_ext" "$REPO/unreadable.md" "$REPO/bin/untracked"
    if (cat "$REPO/unreadable.sh") > /dev/null 2>&1; then
        test_skip "BV-06 読めないファイル" "権限を外しても読める（root など）ため確認できない"
        unlock
    else
        run_inner
        unlock
        check "読めないファイル: 失敗する" rc_is 1
        for file in unreadable.sh no_ext unreadable.md bin/untracked; do
            check "読めないファイル: $file を示す" has_out "調べられません: $file"
        done
        lock x "$REPO/closed"
        run_inner
        unlock
        check "中を調べられないディレクトリ: 失敗する" rc_is 1
        check "中を調べられないディレクトリ: 名前を示す" has_out "調べられません: closed/a.sh"
    fi

    new_repo
    echo '# STUB_FAILS' > "$REPO/target.sh"
    add_all
    make_failing grep
    run_inner PATH="$TOOLS:$TOOLS/next"
    check "grep が 2 を返す: 失敗する" rc_is 1
    check "grep が 2 を返す: 名前を示す" has_out "調べられません: target.sh"

    new_repo
    echo 'STUB_FAILS' > "$REPO/target.md"
    add_all
    make_failing awk
    run_inner PATH="$TOOLS:$TOOLS/next"
    check "awk が失敗する: 失敗する" rc_is 1
    check "awk が失敗する: 名前を示す" has_out "調べられません: target.md"
}

git_checks() {
    e_header "BV-07: git が無い場合"
    new_repo
    bad_line > "$REPO/bad.sh"
    add_all
    make_tools
    run_inner PATH="$TOOLS:$TOOLS/next"
    check "対照: git があれば、違反を見つける" has_out "bad.sh:1:echo"
    make_tools git
    : > "$TMP/skip.log"
    run_inner PATH="$TOOLS:$TOOLS/next" TEST_SKIP_LOG="$TMP/skip.log"
    check "手元: 失敗にしない" rc_is 0
    check "手元: BV-02 だけのスキップを記録する" is_equal \
        "$(grep -v 'BV-03' "$TMP/skip.log")" $'bash32_test.sh\tBV-02\tgit がありません'
    check "手元: BV-01 は実行する" has_out "コードブロックの中だけを"
    check "手元: BV-03 は実行する" has_out "BV-03: zsh"
    run_inner PATH="$TOOLS:$TOOLS/next" CI=true
    check "CI: 失敗する" rc_is 1
    check "CI: 理由を示す" has_out "BV-02: git がありません（CI では必須）"

    # git があるのに失敗する
    printf '#!/bin/sh\nexit 128\n' > "$TOOLS/git"
    chmod +x "$TOOLS/git"
    run_inner PATH="$TOOLS:$TOOLS/next"
    check "git ls-files が失敗する: 失敗する" rc_is 1
    check "git ls-files が失敗する: 理由を示す" has_out "リポジトリのファイルの一覧を作れません"

    make_tools git
    new_repo nogit
    run_inner PATH="$TOOLS:$TOOLS/next"
    check ".git が無い: 違反が無ければ成功する" rc_is 0
    check ".git が無い: スキップしない" no_out "BV-02: git"
    bad_line > "$REPO/bad.sh"
    run_inner PATH="$TOOLS:$TOOLS/next"
    check ".git が無い: find で調べて、違反を見つける" has_out "bad.sh:1:echo"
}

control_checks
file_checks
zsh_checks
if [ "${1:-}" != checks ] && test_require git "BV-04 〜 BV-07"; then
    link_checks
    name_checks
    failure_checks
    git_checks
fi

if [ "$ERR" -eq 0 ]; then
    e_success "すべての全角の文字の検査が成功しました"
else
    e_failure "一部の全角の文字の検査が失敗しました"
fi
exit "$ERR"
