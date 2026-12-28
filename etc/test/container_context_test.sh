#!/bin/bash

# etc/test/container_context.sh のテスト。
# 一時ディレクトリの中に小さなリポジトリを作って確かめる。ネットワークは使わない。
# 設計: docs/design/03c-integration-tests.md 3.2 節

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR
#
# -- END

LIB="$DOTPATH/etc/test/container_context.sh"

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
cleanup_context_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_context_test EXIT

# 利用者の HOME と Git の設定から切り離す
export HOME="$TEST_HOME/home"
mkdir "$HOME"
export GIT_CONFIG_GLOBAL="$HOME/gitconfig" GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"
unset XDG_CONFIG_HOME GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_TEMPLATE_DIR GIT_ATTR_SOURCE
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_CEILING_DIRECTORIES

# 準備したものが残っていないことを、このディレクトリの中身で確かめる
CTX_TMP="$TEST_HOME/context tmp"
mkdir "$CTX_TMP"

NL=$'\n'
RC=0
OUT=""
REPO=""

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }
# check NAME CMD...: CMD が成功すれば合格
check() {
    local name="$1"; shift
    if "$@"; then ok "$name"; else ng "$name"; printf '%s\n' "$OUT" | e_indent; fi
}
not() { ! "$@"; }
no_leftover() { [ -z "$(ls -A "$CTX_TMP")" ]; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }

# g ARGS...: REPO に対して git を実行する
g() { git -C "$REPO" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

# new_repo: コミットが 1 つあるリポジトリを作り、REPO に入れる。make deploy のリンク元がすべてある
new_repo() {
    local dir
    new_tmp_dir; REPO="$NEW_DIR/re po"
    mkdir "$REPO" || exit 1
    make_fixture "$REPO" || exit 1
    # 空のディレクトリはコミットに入らないので、中にファイルを置く
    while IFS= read -r dir; do : > "$dir/keep"; done < <(find "$REPO" -type d -empty)
    mkdir -p "$REPO/dir/deep" "$REPO/etc/test" || exit 1
    cp "$LIB" "$REPO/etc/test/" || exit 1
    echo 'FROM scratch' > "$REPO/Containerfile"
    printf '*.env\n.gitconfig\n' > "$REPO/.dockerignore"
    echo 'committed content' > "$REPO/plain.txt"
    echo 'deep content' > "$REPO/dir/deep/file.txt"
    echo 'to be removed' > "$REPO/removed.txt"
    # shellcheck disable=SC2016
    echo '$Format:%H$' > "$REPO/subst.txt"
    echo '#!/bin/sh' > "$REPO/run.sh"
    chmod 0755 "$REPO/run.sh"
    ln -s dir/deep/file.txt "$REPO/link"
    ln -s nonexistent "$REPO/dangling"
    echo newline > "$REPO/new${NL}line"
    echo dash > "$REPO/-dash"
    echo quote > "$REPO/\"quote"
    echo japanese > "$REPO/日本語 の名前"
    git init -q ${INIT_ARGS:+"$INIT_ARGS"} "$REPO" 2>/dev/null || return 1
    g add -A || exit 1
    # 中身の無い submodule
    g update-index --add --cacheinfo "160000,$(g hash-object --stdin < /dev/null),sub/mod" || exit 1
    g commit -q -m 'first commit' || exit 1
}

# prepare: REPO について context_prepare を呼び、結果を RC、OUT、CONTEXT_DIR、CONTEXT_COMMIT に入れる
prepare() {
    CONTEXT_BASE="" CONTEXT_DIR="" CONTEXT_COMMIT=""
    local tmp="${TMPDIR-}" path="$PATH"
    export TMPDIR="$CTX_TMP"
    PATH="${STUB_BIN:+$STUB_BIN:}$PATH"
    RC=0
    context_prepare "$REPO" > "$TEST_HOME/out" 2>&1 || RC=$?
    PATH="$path"
    if [ -n "$tmp" ]; then TMPDIR="$tmp"; else unset TMPDIR; fi
    OUT="$(cat "$TEST_HOME/out")"
}
# prepared: 準備ができているはずの場面で使う
prepared() {
    prepare
    check "準備が成功する" [ "$RC" -eq 0 ]
}
# finish: 片付けて、何も残らないことを確かめる
finish() {
    context_cleanup
    check "片付けたあとに何も残らない" no_leftover
}
# rejected REASON: 準備が、その理由で止まり、何も残らない
rejected() {
    prepare
    check "0 でない終了コードで止まる" [ "$RC" -ne 0 ]
    check "理由が出る（$1）" contains "$OUT" "$1"
    check "一時ディレクトリが残らない" no_leftover
    context_cleanup
}

# make_stub NAME BODY: 本物の NAME の前に BODY を実行するスタブを、STUB_BIN に置く。
# BODY の中では、本物を "$REAL" で呼べる
STUB_BIN=""
make_stub() {
    new_tmp_dir; STUB_BIN="$NEW_DIR"
    { printf '#!/bin/bash\nREAL=%q\nREPO=%q\n' "$(command -v "$1")" "$REPO"; printf '%s\n' "$2"; } > "$STUB_BIN/$1"
    chmod 0755 "$STUB_BIN/$1"
}

cc01() {
    e_header "CC-01: コミットの内容だけが、コミットのとおりに入る"
    new_repo
    local before
    before="$(cat "$REPO/.dockerignore")"
    prepared
    check "コミットのハッシュを返す" [ "$CONTEXT_COMMIT" = "$(g rev-parse HEAD)" ]
    check "通常のファイルが入る" has_content "$CONTEXT_DIR/plain.txt" 'committed content'
    check "実行権限が付く" [ -x "$CONTEXT_DIR/run.sh" ]
    check "実行権限の無いものには付かない" [ -z "$(find "$CONTEXT_DIR/plain.txt" -perm -100)" ]
    check "リンクが入る" links_to "$CONTEXT_DIR/link" dir/deep/file.txt
    check "リンク先の無いリンクも入る" links_to "$CONTEXT_DIR/dangling" nonexistent
    check "改行を含む名前が入る" has_content "$CONTEXT_DIR/new${NL}line" newline
    check "- で始まる名前が入る" has_content "$CONTEXT_DIR/-dash" dash
    check "引用符で始まる名前が入る" has_content "$CONTEXT_DIR/\"quote" quote
    check "空白と日本語を含む名前が入る" has_content "$CONTEXT_DIR/日本語 の名前" japanese
    check ".gitconfig が入る" is_real_file "$CONTEXT_DIR/.gitconfig"
    check "claude/ai.env が入る" is_real_file "$CONTEXT_DIR/claude/ai.env"
    check ".git は入らない" is_absent "$CONTEXT_DIR/.git"
    check ".dockerignore が消えている" is_absent "$CONTEXT_DIR/.dockerignore"
    check "元の .dockerignore は変わらない" has_content "$REPO/.dockerignore" "$before"
    finish
}

cc02() {
    e_header "CC-02: 作業ディレクトリだけにあるものは入らない"
    new_repo
    echo untracked-secret > "$REPO/memo.key"
    echo modified >> "$REPO/plain.txt"
    echo staged > "$REPO/staged.txt"; g add staged.txt
    echo ignored > "$REPO/ignored.txt"; echo ignored.txt >> "$REPO/.git/info/exclude"
    rm "$REPO/removed.txt"
    chmod 0644 "$REPO/run.sh"
    # 親のディレクトリをリンクに替える
    new_tmp_dir
    mkdir "$NEW_DIR/deep"
    echo outside > "$NEW_DIR/deep/file.txt"; echo outside > "$NEW_DIR/deep/other.txt"
    rm -r "$REPO/dir"; ln -s "$NEW_DIR" "$REPO/dir"
    # 追跡しているファイルをディレクトリに替える
    rm "$REPO/-dash"; mkdir "$REPO/-dash"; echo inside > "$REPO/-dash/inside.txt"
    prepared
    check "追跡していないファイルが入らない" is_absent "$CONTEXT_DIR/memo.key"
    check "無視しているファイルが入らない" is_absent "$CONTEXT_DIR/ignored.txt"
    check "未コミットの変更が入らない" has_content "$CONTEXT_DIR/plain.txt" 'committed content'
    check "追加しただけのファイルが入らない" is_absent "$CONTEXT_DIR/staged.txt"
    check "消したファイルが、コミットの内容で入る" has_content "$CONTEXT_DIR/removed.txt" 'to be removed'
    check "未コミットの権限の変更が入らない" [ -x "$CONTEXT_DIR/run.sh" ]
    check "リンクに替えた親が、ディレクトリのまま入る" is_real_dir "$CONTEXT_DIR/dir"
    check "リンクの先のファイルが入らない" has_content "$CONTEXT_DIR/dir/deep/file.txt" 'deep content'
    check "リンクの先のほかのファイルが入らない" is_absent "$CONTEXT_DIR/dir/deep/other.txt"
    check "ディレクトリに替えたファイルが、ファイルのまま入る" has_content "$CONTEXT_DIR/-dash" dash
    finish
}

cc03() {
    e_header "CC-03: イメージから除くファイルを決める別の定義があると止まる"
    local name
    for name in .containerignore Containerfile.containerignore etc/test/Containerfile.dockerignore; do
        new_repo
        echo '*' > "$REPO/$name"
        g add -A; g commit -q -m ignore
        rejected "$name"
    done
}

cc04() {
    e_header "CC-04: Git の属性で、抜けたり変わったりしたら止まる"
    new_repo
    echo 'plain.txt export-ignore' > "$REPO/.git/info/attributes"
    rejected plain.txt
    check "内容が出ない" not contains "$OUT" 'committed content'

    e_header "CC-04: フィルタ"
    new_repo
    echo 'plain.txt filter=upper' > "$REPO/.git/info/attributes"
    g config filter.upper.smudge 'tr a-z A-Z'
    rejected plain.txt
    check "内容が出ない" not contains "$OUT" 'COMMITTED'

    e_header "CC-04: export-subst"
    new_repo
    echo 'subst.txt export-subst' > "$REPO/.git/info/attributes"
    rejected subst.txt

    e_header "CC-04: 利用者の設定の core.attributesFile"
    new_repo
    echo 'dir export-ignore' > "$HOME/attributes"
    git config --global core.attributesFile "$HOME/attributes"
    rejected dir/deep/file.txt
    git config --global --unset core.attributesFile
}

# tampered NAME PATH CMD...: 展開したあとに CMD を実行すると、照合が PATH を挙げて失敗する
tampered() {
    local name="$1" path="$2" base; shift 2
    new_tmp_dir; base="$NEW_DIR"
    mkdir "$base/context" "$base/work"
    if ! context_expand "$REPO" "$COMMIT" "$base/context" "$base/work"; then
        ng "$name: 展開できない"
        return
    fi
    if ! context_verify "$REPO" "$COMMIT" "$base/context" "$base/work"; then
        ng "$name: 変える前の照合が失敗する"
        return
    fi
    (cd "$base/context" && "$@") || { ng "$name: 変えられない"; return; }
    RC=0
    OUT="$(context_verify "$REPO" "$COMMIT" "$base/context" "$base/work" 2>&1)" || RC=$?
    check "$name: 照合が失敗する" [ "$RC" -ne 0 ]
    check "$name: パスが出る" contains "$OUT" "$path"
    check "$name: 内容が出ない" not contains "$OUT" 'tampered'
}
write_to() { echo tampered > "$1"; }
relink() { rm "$2" && ln -s "$1" "$2"; }
to_file() { rm "$1" && echo "$2" > "$1"; }
to_link() { mv "$1" "$1.orig" && ln -s "$1.orig" "$1"; }
parent_to_link() { mv dir "$1/moved" && ln -s "$1/moved" dir; }

cc05() {
    e_header "CC-05: 展開したあとに変えると、照合が失敗する"
    new_repo
    local COMMIT
    COMMIT="$(g rev-parse HEAD)"
    tampered "ファイルを消す" plain.txt rm plain.txt
    tampered "ファイルを足す" extra.txt write_to extra.txt
    tampered "空のファイルを足す" dir/deep/empty touch dir/deep/empty
    tampered "リンクを足す" extra.lnk ln -s plain.txt extra.lnk
    tampered "FIFO を足す" pipe mkfifo pipe
    tampered "内容を変える" plain.txt write_to plain.txt
    tampered "改行を含む名前の内容を変える" 'new\nline' write_to "new${NL}line"
    tampered "- で始まる名前の内容を変える" -dash write_to ./-dash
    tampered "実行権限を付ける" plain.txt chmod 0755 plain.txt
    tampered "実行権限を外す" run.sh chmod 0644 run.sh
    tampered "リンク先を変える" link relink plain.txt link
    tampered "リンク先の末尾に改行を足す" link relink "dir/deep/file.txt$NL" link
    tampered "リンクをファイルに替える" link to_file link dir/deep/file.txt
    tampered "ファイルをリンクに替える" plain.txt to_link plain.txt
    new_tmp_dir
    tampered "親のディレクトリをリンクに替える" dir/deep/file.txt parent_to_link "$NEW_DIR"
    tampered "submodule の場所にファイルを置く" sub/mod/file sh -c 'mkdir -p sub/mod && echo x > sub/mod/file'
    tampered "submodule の場所をファイルにする" sub/mod sh -c 'rm -rf sub/mod; mkdir -p sub; echo x > sub/mod'
    tampered "submodule の場所に空のディレクトリを置く" sub/mod mkdir -p sub/mod/inner
}

cc06() {
    e_header "CC-06: 大文字と小文字だけが違う名前"
    new_repo
    local id insensitive=0
    id="$(echo same | g hash-object -w --stdin)"
    g update-index --add --cacheinfo "100644,$id,Case.txt" --cacheinfo "100644,$id,case.txt"
    g commit -q -m case
    : > "$TEST_HOME/CaseProbe"
    if [ -e "$TEST_HOME/caseprobe" ]; then insensitive=1; fi
    if [ "$insensitive" -eq 1 ]; then
        # 内容が同じでも、片方が失われたことを検出する
        rejected ase.txt
    else
        prepared
        check "両方が入る" [ -f "$CONTEXT_DIR/Case.txt" -a -f "$CONTEXT_DIR/case.txt" ]
        finish
    fi
}

cc07() {
    e_header "CC-07: git archive と tar の失敗で止まる"
    # 出力や展開を終えてから失敗するものでも、終了コードで分かる
    new_repo
    # shellcheck disable=SC2016
    make_stub git '"$REAL" "$@" || exit; case " $* " in *" archive "*) exit 3 ;; esac'
    rejected "git archive"
    # shellcheck disable=SC2016
    make_stub tar '"$REAL" "$@"; exit 3'
    rejected "展開"
    # shellcheck disable=SC2016
    make_stub git 'case " $* " in *" ls-tree "*) "$REAL" "$@"; exit 3 ;; esac; exec "$REAL" "$@"'
    rejected "一覧"
    STUB_BIN=""
}

cc08() {
    e_header "CC-08: 途中で HEAD が動いても、確定したコミットが展開される"
    new_repo
    local first
    first="$(g rev-parse HEAD)"
    # 初めの rev-parse のあと、アーカイブの直前にコミットを足す
    # shellcheck disable=SC2016
    make_stub git 'case " $* " in *" archive "*)
        echo later > "$REPO/later.txt"
        "$REAL" -C "$REPO" add later.txt
        "$REAL" -C "$REPO" -c user.name=t -c user.email=t@example.invalid commit -q -m "later commit" ;;
    esac
    exec "$REAL" "$@"'
    prepared
    STUB_BIN=""
    check "HEAD は動いている" [ "$(g rev-parse HEAD)" != "$first" ]
    check "確定したコミットを返す" [ "$CONTEXT_COMMIT" = "$first" ]
    check "あとのコミットのファイルが入らない" is_absent "$CONTEXT_DIR/later.txt"
    RC=0
    OUT="$(context_describe "$REPO")" || RC=$?
    check "確定したコミットを表示する" contains "$OUT" "$(g rev-parse --short "$first") first commit"
    finish
}

cc09() {
    e_header "CC-09: Git のリポジトリでなければ止まる"
    new_repo
    local outer="$REPO" linked
    new_tmp_dir; REPO="$NEW_DIR"
    rejected "Git のリポジトリ"

    e_header "CC-09: 親のディレクトリのリポジトリを拾わない"
    REPO="$outer/dir"
    rejected "Git のリポジトリ"
    # 壊れた .git があると、git は親のリポジトリを探しにいく
    mkdir "$REPO/.git"
    rejected "Git のリポジトリ"

    e_header "CC-09: コミットが無ければ止まる"
    new_tmp_dir; REPO="$NEW_DIR"
    git init -q "$REPO" 2>/dev/null
    rejected "コミット"

    e_header "CC-09: linked worktree（.git がファイル）で動く"
    REPO="$outer"; rmdir "$REPO/dir/.git"
    new_tmp_dir; linked="$NEW_DIR/linked"
    g worktree add -q --detach "$linked" HEAD
    REPO="$linked"
    check ".git がファイルである" is_real_file "$REPO/.git"
    prepared
    finish

    e_header "CC-09: 別のリポジトリを指す環境変数に影響されない"
    new_repo
    export GIT_DIR="$outer/.git" GIT_INDEX_FILE="$outer/.git/index"
    prepare
    unset GIT_DIR GIT_INDEX_FILE
    check "準備が成功する" [ "$RC" -eq 0 ]
    check "指定したリポジトリのコミットを返す" [ "$CONTEXT_COMMIT" = "$(g rev-parse HEAD)" ]
    finish

    e_header "CC-09: git replace による置き換えに影響されない"
    new_repo
    local first
    first="$(g rev-parse HEAD)"
    echo replaced > "$REPO/plain.txt"; g commit -q -a -m replaced
    g replace "$first" HEAD; g reset -q --soft "$first"
    check "置き換えが効いている" [ "$(g show "$first:plain.txt")" = replaced ]
    prepared
    check "元のコミットの内容が入る" has_content "$CONTEXT_DIR/plain.txt" 'committed content'
    finish
}

cc10() {
    e_header "CC-10: リンク元が足りなければ止まる"
    new_repo
    g rm -q -r --cached claude/ai.env; g commit -q -m 'no ai.env'
    rejected claude/ai.env

    e_header "CC-10: skill のリンク元がディレクトリでなければ止まる"
    new_repo
    rm -r "$REPO/claude/skills/commit"; echo file > "$REPO/claude/skills/commit"
    g add -A; g commit -q -m 'skill is a file'
    rejected claude/skills/commit

    e_header "CC-10: リンク元が、外を指すリンクなら止まる"
    local target outside
    new_tmp_dir; outside="$NEW_DIR"; echo outside > "$outside/file"
    for target in "$outside/file" "$outside" ..; do
        new_repo
        rm "$REPO/.zshrc"; ln -s "$target" "$REPO/.zshrc"
        # 外を指すリンクを展開しない tar があるので、展開を通さずに、リンク元の確認だけでも調べる
        new_tmp_dir
        RC=0
        OUT="$(context_check_links "$REPO" "$NEW_DIR" 2>&1)" || RC=$?
        check "リンク元の確認が失敗する（$target）" [ "$RC" -ne 0 ]
        check "実体が外にあると伝える" contains "$OUT" "リンク元の実体が外にある: .zshrc"
        g add -A; g commit -q -m 'outside link'
        rejected .zshrc
    done

    e_header "CC-10: リンク元が、中を指すリンクなら進む"
    new_repo
    rm "$REPO/.zshrc"; ln -s claude/../plain.txt "$REPO/.zshrc"
    new_tmp_dir
    RC=0
    OUT="$(context_check_links "$REPO" "$NEW_DIR" 2>&1)" || RC=$?
    check ".. を含むリンクでも、実体が中にあれば成功する" [ "$RC" -eq 0 ]
    rm "$REPO/.zshrc"; ln -s plain.txt "$REPO/.zshrc"
    g add -A; g commit -q -m 'inside link'
    prepared
    finish

    e_header "CC-10: list-links の出力が正しくなければ止まる"
    local body reason
    while IFS='|' read -r body reason; do
        new_repo
        { sed '/^list-links:/,/^$/d' "$DOTPATH/Makefile"; printf '\nlist-links:\n\t@%s\n' "$body"; } > "$REPO/Makefile"
        g commit -q -a -m 'broken list-links'
        rejected "$reason"
    done <<'END'
:|空
exit 3|make list-links
printf 'file\t%s\n' '$(DOTPATH)/bin'|3 列
printf 'file\t%s\tx\ty\n' '$(DOTPATH)/bin'|3 列
printf 'file\t\t%s\n' '$(HOME)/bin'|3 列
printf 'other\t%s\t%s\n' '$(DOTPATH)/bin' '$(HOME)/bin'|種類
printf 'file\t%s\t%s\n' /etc '$(HOME)/etc'|/etc
END

    e_header "CC-10: MAKEFLAGS などを引き継がない"
    new_repo
    export MAKEFLAGS=n MAKEFILES="$TEST_HOME/none.mk" GNUMAKEFLAGS=-n
    prepare
    unset MAKEFLAGS MAKEFILES GNUMAKEFLAGS
    check "準備が成功する" [ "$RC" -eq 0 ]
    finish
}

cc11() {
    e_header "CC-11: SHA-256 のリポジトリ"
    local INIT_ARGS=--object-format=sha256
    if ! new_repo; then
        test_skip "CC-11" "この git は SHA-256 のリポジトリを作れない"
        return 0
    fi
    check "ハッシュが 64 文字" [ "$(g rev-parse HEAD | tr -d '\n' | wc -c)" -eq 64 ]
    prepared
    finish
    echo 'plain.txt export-ignore' > "$REPO/.git/info/attributes"
    rejected plain.txt
}

cc12() {
    e_header "CC-12: このリポジトリの make deploy のリンク元がすべてある"
    new_tmp_dir
    RC=0
    OUT="$(context_check_links "$DOTPATH" "$NEW_DIR" 2>&1)" || RC=$?
    check "リンク元の確認が成功する" [ "$RC" -eq 0 ]

    e_header "CC-12: このリポジトリの HEAD"
    if [ ! -e "$DOTPATH/.git" ]; then
        test_skip "CC-12" ".git が無いため、このリポジトリの HEAD を確認できない"
        return 0
    fi
    REPO="$DOTPATH"
    prepared
    check ".gitconfig が入る" is_real_file "$CONTEXT_DIR/.gitconfig"
    check "claude/ai.env が入る" is_real_file "$CONTEXT_DIR/claude/ai.env"
    finish
}

main() {
    local tool
    for tool in git tar make; do
        test_require "$tool" "container_context_test.sh 全体" || return 0
    done
    if [ ! -f "$LIB" ]; then
        ng "etc/test/container_context.sh がありません"
        return 0
    fi
    # shellcheck source=etc/test/container_context.sh
    . "$LIB"

    cc01
    cc02
    cc03
    cc04
    cc05
    cc06
    cc07
    cc08
    cc09
    cc10
    cc11
    cc12

    if [ "$ERR" -eq 0 ]; then
        e_success "すべてのコンテナの準備のテストが成功しました"
    else
        e_failure "一部のコンテナの準備のテストが失敗しました"
    fi
}

main
cleanup_context_test
exit "$ERR"
