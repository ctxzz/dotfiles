#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/lib/link.sh

ERR=0
export ERR
#
# -- END

# etc/lib/link.sh のテスト。一時ディレクトリだけを使う。
# L-NN は docs/design/01-doctor.md 15.2 節、S-NN と U-NN は
# docs/design/03a-deploy-targets.md 4.4 節と 4.6 節に対応する。
# claude_hooks_state の仕様は docs/design/02a-claude-settings.md 3.2 節にある。

TMP=""

setup() {
    TMP="$(mktemp -d)"
    echo "src" > "$TMP/src"
    echo "other" > "$TMP/other"
}

teardown() {
    [ -n "$TMP" ] && [ -d "$TMP" ] && rm -rf "$TMP"
    TMP=""
}
trap 'unlock_dir; teardown' EXIT

# expect WANT SRC DST DESCRIPTION
expect() {
    local got rc=0
    got="$(link_state "$2" "$3")" || rc=$?
    if [ "$got" = "$1" ] && [ "$rc" -eq 0 ]; then
        e_success "$4: $1"
    else
        e_failure "$4: 期待 $1 / 実際 ${got}（戻り値 ${rc}）"
        ERR=1
    fi
}

unit1() {
    e_header "L-01: SRC へのリンク"
    setup
    ln -s "$TMP/src" "$TMP/dst"
    expect ok "$TMP/src" "$TMP/dst" "SRC へのリンク"
    teardown
}

unit2() {
    e_header "L-02: DST が存在しない"
    setup
    expect missing "$TMP/src" "$TMP/dst" "DST なし"
    teardown
}

unit3() {
    e_header "L-03: 壊れたリンク"
    setup
    ln -s "$TMP/none" "$TMP/dst"
    expect broken "$TMP/src" "$TMP/dst" "存在しないパスへのリンク"
    teardown
}

unit4() {
    e_header "L-04: 別のファイルへのリンク"
    setup
    ln -s "$TMP/other" "$TMP/dst"
    expect foreign "$TMP/src" "$TMP/dst" "別ファイルへのリンク"
    teardown
}

unit5() {
    e_header "L-05: 実ファイル、実ディレクトリ"
    setup
    mkdir "$TMP/dir"
    expect conflict "$TMP/src" "$TMP/other" "実ファイル"
    expect conflict "$TMP/src" "$TMP/dir" "実ディレクトリ"
    teardown
}

unit6() {
    e_header "L-06: SRC が存在しない"
    setup
    ln -s "$TMP/none" "$TMP/dst"
    expect src_missing "$TMP/none" "$TMP/dst" "SRC なし（DST は壊れたリンク）"
    expect src_missing "$TMP/none" "$TMP/other" "SRC なし（DST は実ファイル）"
    teardown
}

unit7() {
    e_header "L-07: SRC がリンク経由のパス"
    setup
    mkdir "$TMP/real"
    echo "x" > "$TMP/real/file"
    ln -s "$TMP/real" "$TMP/alias"
    ln -s "$TMP/real/file" "$TMP/dst"
    expect ok "$TMP/alias/file" "$TMP/dst" "実体が同じリンク"
    teardown
}

unit8() {
    e_header "L-08: 空白を含むパス"
    setup
    local d="$TMP/a b"
    mkdir "$d"
    echo "x" > "$d/s rc"
    ln -s "$d/s rc" "$d/o k"
    ln -s "$d/no ne" "$d/bro ken"
    ln -s "$TMP/other" "$d/for eign"
    echo "y" > "$d/con flict"
    expect ok "$d/s rc" "$d/o k" "空白を含むパス"
    expect broken "$d/s rc" "$d/bro ken" "空白を含むパス"
    expect foreign "$d/s rc" "$d/for eign" "空白を含むパス"
    expect conflict "$d/s rc" "$d/con flict" "空白を含むパス"
    expect missing "$d/s rc" "$d/mis sing" "空白を含むパス"
    expect src_missing "$d/no ne" "$d/o k" "空白を含むパス"
    teardown
}

unit9() {
    e_header "L-09: ファイルシステムを変更しない"
    setup
    ln -s "$TMP/src" "$TMP/ok"
    ln -s "$TMP/none" "$TMP/broken"
    ln -s "$TMP/other" "$TMP/foreign"
    local before after name
    # -a だと .. （共有の一時ディレクトリ）も出力され、他のプロセスの影響を受ける
    before="$(ls -lAR "$TMP")"
    for name in ok broken foreign other missing; do
        link_state "$TMP/src" "$TMP/$name" >/dev/null
    done
    link_state "$TMP/none" "$TMP/ok" >/dev/null
    after="$(ls -lAR "$TMP")"
    if [ "$before" = "$after" ]; then
        e_success "実行の前後で変化しない"
    else
        e_failure "ディレクトリの内容が変わった"
        ERR=1
    fi
    teardown
}

# make_claude_state STATE HOME_DIR REPO: HOME_DIR/.claude を指定した状態にする
make_claude_state() {
    local link="$2/.claude" repo="$3" base
    base="$(dirname "$repo")"
    case "$1" in
        absent) ;;
        dir)          mkdir "$link" ;;
        file)         echo "x" > "$link" ;;
        dot-claude)   ln -s "$repo/.claude" "$link" ;;
        claude)       ln -s "$repo/claude" "$link" ;;
        repo)         ln -s "$repo" "$link" ;;
        relative)     ln -s "../repo/.claude" "$link" ;;
        dotdot)       ln -s "$base/outside/../repo/.claude" "$link" ;;
        chain)        ln -s "$repo/.claude" "$base/middle"; ln -s "$base/middle" "$link" ;;
        similar)      ln -s "$base/repo-backup/.claude" "$link" ;;
        outside)      ln -s "$base/outside" "$link" ;;
        dangling)     ln -s "$base/none" "$link" ;;
        to-file)      ln -s "$base/other" "$link" ;;
        loop)         ln -s "$base/loop" "$link"; ln -s "$link" "$base/loop" ;;
        *)            e_failure "未定義の状態: $1"; ERR=1 ;;
    esac
}

# setup_claude HOME_NAME: HOME とリポジトリに見立てたディレクトリを作る
setup_claude() {
    setup
    mkdir -p "$TMP/$1" "$TMP/repo/claude" "$TMP/repo-backup/.claude" "$TMP/outside"
}

unit10() {
    e_header "S-01 〜 S-16: claude_home_state"
    local id state want home before after got rc
    while read -r id state want home; do
        setup_claude "$home"
        mkdir "$TMP/repo/.claude"
        make_claude_state "$state" "$TMP/$home" "$TMP/repo"
        before="$(ls -lAR "$TMP")"
        rc=0
        got="$(claude_home_state "$TMP/$home/.claude" "$TMP/repo")" || rc=$?
        after="$(ls -lAR "$TMP")"
        if [ "$got" = "$want" ] && [ "$rc" -eq 0 ]; then
            e_success "$id: ${state}（HOME は ${home}）: $want"
        else
            e_failure "$id: ${state}: 期待 $want / 実際 ${got}（戻り値 ${rc}）"
            ERR=1
        fi
        if [ "$before" != "$after" ]; then
            e_failure "S-16: $state でディレクトリの内容が変わった"
            ERR=1
        fi
        teardown
    done <<'CASES'
S-01 absent absent home
S-02 dir dir home
S-03 file broken home
S-04 dot-claude inside home
S-05 claude inside home
S-06 repo inside home
S-07 relative inside home
S-08 dotdot inside home
S-09 chain inside home
S-10 similar outside home
S-11 outside outside home
S-12 dangling broken home
S-13 to-file broken home
S-14 dot-claude inside ho me
S-15 loop broken home
CASES
    [ "$ERR" -ne 0 ] || e_success "S-16: どの状態でも、実行の前後で変化しない"
}

unit11() {
    e_header "U-01 〜 U-08: uninstall_guard"
    local id state content want before after msg rc
    while read -r id state content want; do
        if [ "$content" = "unreadable" ] && [ "$(id -u)" -eq 0 ]; then
            test_skip "$id" "root は権限を無視して読み取れるため確認できない"
            continue
        fi
        setup_claude home
        case "$content" in
            none) ;;
            empty)      mkdir "$TMP/repo/.claude" ;;
            data)       mkdir "$TMP/repo/.claude"; echo "x" > "$TMP/repo/.claude/data" ;;
            hidden)     mkdir "$TMP/repo/.claude"; echo "x" > "$TMP/repo/.claude/.data" ;;
            brokenlink) mkdir "$TMP/repo/.claude"; ln -s "$TMP/none" "$TMP/repo/.claude/link" ;;
            file)       echo "x" > "$TMP/repo/.claude" ;;
            unreadable) mkdir "$TMP/repo/.claude"; chmod 000 "$TMP/repo/.claude" ;;
        esac
        make_claude_state "$state" "$TMP/home" "$TMP/repo"
        before="$(ls -lAR "$TMP" 2>/dev/null)" || true
        rc=0
        msg="$(uninstall_guard "$TMP/home" "$TMP/repo" 2>&1 >/dev/null)" || rc=$?
        after="$(ls -lAR "$TMP" 2>/dev/null)" || true
        if [ "$rc" -ne "$want" ]; then
            e_failure "$id: ~/.claude は ${state}、リポジトリの .claude は ${content}: 期待 $want / 実際 $rc"
            ERR=1
        elif [ "$want" -eq 0 ] && [ -n "$msg" ]; then
            e_failure "$id: 続行できるのにメッセージが出た: $msg"
            ERR=1
        elif [ "$want" -eq 1 ] && ! contains "$msg" "error: "; then
            e_failure "$id: 中止の理由が標準エラーに出ていない"
            ERR=1
        elif [ "$before" != "$after" ]; then
            e_failure "$id: ディレクトリの内容が変わった"
            ERR=1
        else
            e_success "$id: ~/.claude は ${state}、リポジトリの .claude は ${content}: $want"
        fi
        [ "$content" != "unreadable" ] || chmod 700 "$TMP/repo/.claude"
        teardown
    done <<'CASES'
U-01 dir none 0
U-02 dir empty 0
U-03 dir data 1
U-03 dir hidden 1
U-03 dir brokenlink 1
U-03 dir file 1
U-03 dir unreadable 1
U-04 dot-claude empty 1
U-04 claude none 1
U-05 dangling none 1
U-05 file none 1
U-06 absent none 0
U-07 absent data 1
U-08 outside none 0
U-08 outside data 1
CASES
}

unit13() {
    e_header "U-12: 確かめられないものを、無いとみなさない（uninstall_guard）"
    local case want msg rc home
    while read -r case want; do
        setup_claude home
        home="$TMP/home"
        # どの場合も、確かめられれば中止する理由になるものを置く
        case "$case" in
            home-0600|home-0000) ln -s "$TMP/repo/claude" "$home/.claude"; lock_dir "${case#home-}" "$home" ;;
            home-missing)        home="$TMP/none" ;;
            home-file)           home="$TMP/file"; echo "x" > "$home" ;;
            home-empty)          home="" ;;
            repo-0600|repo-0000) mkdir "$TMP/repo/.claude"; echo "x" > "$TMP/repo/.claude/data"
                                 lock_dir "${case#repo-}" "$TMP/repo" ;;
        esac
        case "$case" in
            *-0600|*-0000)
                if [ -L "$home/.claude" ] || [ -e "$TMP/repo/.claude" ]; then
                    test_skip "U-12 $case" "権限を外しても検索できる（root など）ため確認できない"
                    unlock_dir
                    teardown
                    continue
                fi ;;
        esac
        rc=0
        if [ "$case" = unknown-state ]; then
            # shellcheck disable=SC2329
            msg="$(claude_home_state() { :; }; uninstall_guard "$home" "$TMP/repo" 2>&1 >/dev/null)" || rc=$?
        elif [ "$case" = failed-state ]; then
            # shellcheck disable=SC2329
            msg="$(claude_home_state() { echo outside; return 1; }
                uninstall_guard "$home" "$TMP/repo" 2>&1 >/dev/null)" || rc=$?
        else
            msg="$(uninstall_guard "$home" "$TMP/repo" 2>&1 >/dev/null)" || rc=$?
        fi
        unlock_dir
        if [ "$rc" -eq 1 ] && contains "$msg" "$want"; then
            e_success "$case: 理由を出して 1 を返す"
        else
            e_failure "$case: 期待 1（${want}）/ 実際 ${rc}（${msg}）"
            ERR=1
        fi
        teardown
    done <<'CASES'
home-0600 HOME（
home-0000 HOME（
home-missing HOME（
home-file HOME（
home-empty HOME（
repo-0600 リポジトリ（
repo-0000 リポジトリ（
unknown-state 確認できません
failed-state 確認できません
CASES
}

unit12() {
    e_header "claude_hooks_state"
    local state want before after got rc path
    while read -r state want; do
        setup
        mkdir -p "$TMP/ho me/.claude" "$TMP/repo/claude/hooks" "$TMP/outside"
        path="$TMP/ho me/.claude/hooks"
        case "$state" in
            absent) ;;
            dir)      mkdir "$path" ;;
            to-dir)   ln -s "$TMP/outside" "$path" ;;
            to-repo)  ln -s "$TMP/repo/claude/hooks" "$path" ;;
            dangling) ln -s "$TMP/none" "$path" ;;
            file)     echo "x" > "$path" ;;
        esac
        before="$(ls -lAR "$TMP")"
        rc=0
        got="$(claude_hooks_state "$path")" || rc=$?
        after="$(ls -lAR "$TMP")"
        if [ "$got" = "$want" ] && [ "$rc" -eq 0 ] && [ "$before" = "$after" ]; then
            e_success "$state: $want"
        else
            e_failure "$state: 期待 $want / 実際 ${got}（戻り値 ${rc}）、または内容が変わった"
            ERR=1
        fi
        teardown
    done <<'CASES'
absent absent
dir dir
to-dir link
to-repo link
dangling link
file other
CASES
}

# make_link_chain DIR COUNT TARGET: DIR/link から s2、s3 … と COUNT 段のリンクをたどって
# TARGET に着くようにする。1 回にたどれる数は OS によって違う（Linux は 40、macOS は 32）
make_link_chain() {
    local dir="$1" count="$2" i=2
    ln -s s2 "$dir/link"
    while [ "$i" -lt "$count" ]; do
        ln -s "s$((i + 1))" "$dir/s$i"
        i=$((i + 1))
    done
    ln -s "$3" "$dir/s$count"
}

unit14() {
    e_header "L-10: can_confirm_absence"
    local case path want want_rc got rc nl=$'\n'
    while read -r case path want; do
        setup
        mkdir -p "$TMP/ho me/dir/sub" "$TMP/out/locked/sub"
        want_rc=1
        [ "$want" != - ] || { want=""; want_rc=0; }
        case "$case" in
            visible|absent|file|to-file) ;;
            dangling) ln -s "$TMP/none/sub" "$TMP/ho me/link" ;;
            loop)     ln -s link "$TMP/ho me/link" ;;
            leaf-*)   lock_dir "${case#leaf-}" "$TMP/ho me/dir/sub" ;;
            home-*)   lock_dir "${case#home-}" "$TMP/ho me" ;;
            mid-*)    lock_dir "${case#mid-}" "$TMP/ho me/dir" ;;
            link)     ln -s "$TMP/out/locked/sub" "$TMP/ho me/link" ;;
            relative) ln -s ../out/locked/sub "$TMP/ho me/link" ;;
            chain)    ln -s ../out/link "$TMP/ho me/link"; ln -s locked/sub/x "$TMP/out/link" ;;
            newline)  ln -s "alias$nl" "$TMP/ho me/link"; ln -s ../out/locked/sub "$TMP/ho me/alias$nl" ;;
            newlines) ln -s "alias$nl$nl" "$TMP/ho me/link"; ln -s ../out/locked/sub "$TMP/ho me/alias$nl$nl" ;;
            newline-dangling) ln -s "alias$nl" "$TMP/ho me/link"; ln -s none "$TMP/ho me/alias$nl" ;;
            many-*)   make_link_chain "$TMP/ho me" 60 "$TMP/out/${case#many-}" ;;
        esac
        [ "$case" != file ] || echo x > "$TMP/ho me/file"
        [ "$case" != to-file ] || ln -s "$TMP/src" "$TMP/ho me/link"
        case "$case" in link|relative|chain|newline|newlines) lock_dir 0600 "$TMP/out/locked" ;; esac
        if [ -n "$LOCKED_DIR" ] && [ -x "$LOCKED_DIR" ]; then
            test_skip "L-10 $case" "権限を外しても検索できる（root など）ため確認できない"
            unlock_dir
            teardown
            continue
        fi
        rc=0
        got="$(can_confirm_absence "$TMP/ho me/$path")" || rc=$?
        unlock_dir
        if [ "$want" = "?" ]; then
            # たどれないリンクは、途中のどれが出るかまでは決めない
            [ ! -L "$got" ] || want="$got"
        else
            # リンクをたどった先は「..」を含むことがあるので、物理パスで比べる
            [ -z "$got" ] || got="$(unset CDPATH; cd -P "$got" && pwd -P)"
            [ -z "$want" ] || want="$(unset CDPATH; cd -P "$TMP/$(printf '%s' "$want" | tr '+' ' ')" && pwd -P)"
        fi
        if [ "$got" = "$want" ] && [ "$rc" -eq "$want_rc" ]; then
            e_success "$case: ${want:-（無し）}"
        else
            e_failure "$case: 期待 [$want] / 実際 [$got]（戻り値 ${rc}）"
            ERR=1
        fi
        teardown
    done <<'CASES'
visible dir/sub/x -
absent none/sub/x -
file file/x -
to-file link/x -
dangling link/x -
loop link/x ?
many-locked link/x ?
many-none link/x ?
leaf-0600 dir/sub/x ho+me/dir/sub
leaf-0600 dir/sub -
leaf-0000 dir/sub/x ho+me/dir/sub
mid-0600 dir/sub/x ho+me/dir
mid-0600 dir/none/x ho+me/dir
home-0600 dir/x ho+me
home-0600 x ho+me
link link/x out/locked
relative link/x out/locked
chain link/x out/locked
newline link/x out/locked
newlines link/x out/locked
newline-dangling link/x -
CASES
}

# make_link_src CASE: link_src_state に渡す状態を TMP の下に作り、SRC と DST に入れる。
# DST は、TMP/home/dst.d（実ディレクトリ）か TMP/home/dst（実ファイル）
SRC=""
DST=""
make_link_src() {
    local home="$TMP/home" repo="$TMP/repo" nl=$'\n'
    mkdir -p "$home/dst.d/sub" "$home/dst.d-old" "$home/a dir" "$repo" "$TMP/out"
    echo mine > "$home/dst"
    echo old > "$home/dst-old"
    echo mine > "$home/dst.d/sub/file"
    SRC="$repo/src"
    DST="$home/dst"
    case "$1" in *-dir) DST="$home/dst.d" ;; esac
    case "$1" in
        real-file) echo x > "$SRC" ;;
        real-dir) mkdir "$SRC" ;;
        absolute) ln -s "$DST" "$SRC" ;;
        relative) ln -s ../home/dst "$SRC" ;;
        dotdot) ln -s "$home/dst.d/sub/../../dst" "$SRC" ;;
        chain) ln -s "$TMP/out/next" "$SRC"; ln -s ../home/dst "$TMP/out/next" ;;
        newline) ln -s "$TMP/out/next$nl" "$SRC"; ln -s "$DST" "$TMP/out/next$nl" ;;
        space) ln -s "$home/a dir/next" "$SRC"; ln -s ../dst "$home/a dir/next" ;;
        parent) ln -s "$home" "$TMP/out/link"; ln -s "$TMP/out/link/dst" "$SRC" ;;
        self-dir) ln -s "$DST" "$SRC" ;;
        slash-dir) ln -s "$DST/" "$SRC" ;;
        inside-dir) ln -s "$DST/sub/file" "$SRC" ;;
        through-dir) ln -s "$TMP/out" "$DST/exit"; ln -s "$DST/exit" "$SRC" ;;
        back-dir) ln -s "$DST/../dst-old" "$SRC" ;;
        real-inside-dir) SRC="$DST/sub/file" ;;
        dst-by-link) ln -s "$DST" "$SRC"; ln -s "$home" "$TMP/out/link"; DST="$TMP/out/link/dst" ;;
        src-by-link) echo x > "$SRC"; ln -s "$repo" "$TMP/out/link"; SRC="$TMP/out/link/src" ;;
        outside) echo x > "$TMP/out/file"; ln -s "$TMP/out/file" "$SRC" ;;
        similar) ln -s "$home/dst-old" "$SRC" ;;
        similar-dir) ln -s "$home/dst.d-old" "$SRC" ;;
        hardlink) ln "$DST" "$TMP/out/hard"; ln -s "$TMP/out/hard" "$SRC" ;;
        other-case) ln -s "$home/DST" "$SRC" ;;
        dangling) ln -s "$home/none" "$SRC" ;;
        loop) ln -s src "$SRC" ;;
        many) make_link_chain "$TMP/out" 60 "$DST"; ln -s "$TMP/out/link" "$SRC" ;;
        dst-absent) echo x > "$SRC"; DST="$home/none" ;;
        dst-link) echo x > "$SRC"; ln -s "$TMP/out" "$home/link"; DST="$home/link" ;;
        src-relative) echo x > "$SRC"; SRC=src ;;
        dst-relative) echo x > "$SRC"; DST=dst ;;
        readlink-fails) ln -s "$DST" "$SRC" ;;
        locked) mkdir "$TMP/out/locked"; echo x > "$TMP/out/locked/file"; ln -s "$TMP/out/locked/file" "$SRC" ;;
        *) e_failure "未定義の場面: $1"; ERR=1 ;;
    esac
}

# make_link_dst CASE: link_dst_state に渡す、DST がリンクの状態を TMP の下に作り、SRC と DST に入れる。
# DST は TMP/home/link で、ふつうは TMP/home/dst（実ファイル）を指す
make_link_dst() {
    local home="$TMP/home" repo="$TMP/repo" nl=$'\n' to=dst
    mkdir -p "$home/dst.d/sub" "$home/a dir" "$repo" "$TMP/out"
    echo mine > "$home/dst"
    echo mine > "$home/dst.d/sub/file"
    echo other > "$TMP/out/file"
    SRC="$repo/src"
    DST="$home/link"
    case "$1" in
        own) to="$SRC" ;;
        broken|to-broken) to=none ;;
        self-loop) to=link ;;
        mutual) to="$SRC" ;;
        hardlink) to="$home/dst" ;;
        *-dir) to=dst.d ;;
    esac
    ln -s "$to" "$DST"
    case "$1" in
        real-file|own|broken|self-loop) echo x > "$SRC" ;;
        real-dir) mkdir "$SRC" ;;
        absolute|to-broken|mutual|ls-fails|ls-silent) ln -s "$DST" "$SRC" ;;
        relative) ln -s ../home/link "$SRC" ;;
        chain) ln -s "$TMP/out/next" "$SRC"; ln -s ../home/link "$TMP/out/next" ;;
        newline) ln -s "$TMP/out/next$nl" "$SRC"; ln -s "$DST" "$TMP/out/next$nl" ;;
        space) ln -s "$home/a dir/next" "$SRC"; ln -s ../link "$home/a dir/next" ;;
        parent) ln -s "$home" "$TMP/out/up"; ln -s "$TMP/out/up/link" "$SRC" ;;
        dst-by-link) ln -s "$DST" "$SRC"; ln -s "$home" "$TMP/out/up"; DST="$TMP/out/up/link" ;;
        self-dir) ln -s "$DST" "$SRC" ;;
        inside-dir) ln -s "$DST/sub/file" "$SRC" ;;
        back-dir) ln -s "$DST/../dst" "$SRC" ;;
        shared) ln -s "$home/dst" "$SRC" ;;
        shared-chain) ln -s "$TMP/out/next" "$SRC"; ln -s "$home/dst" "$TMP/out/next" ;;
        shared-dir) ln -s "$home/dst.d" "$SRC" ;;
        shared-inside-dir) ln -s "$home/dst.d/sub/file" "$SRC" ;;
        same-name) ln -s "$TMP/out/link" "$SRC"; ln -s "$home/dst" "$TMP/out/link" ;;
        unrelated) ln -s "$TMP/out/file" "$SRC" ;;
        # リンク自身のハードリンク。作れない環境では、SRC の先が無い状態のままになる
        hardlink) ln -s "$TMP/out/hard" "$SRC"; ln -P "$DST" "$TMP/out/hard" 2>/dev/null || true ;;
        other-case) ln -s "$home/LINK" "$SRC" ;;
        dangling) ln -s "$home/none" "$SRC" ;;
        src-relative) echo x > "$SRC"; SRC=src ;;
        locked) mkdir "$TMP/out/locked"; echo x > "$TMP/out/locked/file"; ln -s "$TMP/out/locked/file" "$SRC" ;;
        *) e_failure "未定義の場面: $1"; ERR=1 ;;
    esac
}

# check_state ID FUNC MAKE CASE WANT: MAKE で CASE の状態を作り、FUNC SRC DST の結果が WANT で、
# ファイルシステムが変わらないことを確かめる
check_state() {
    local id="$1" func="$2" make="$3" case="$4" want="$5" got rc before
    setup
    "$make" "$case"
    if [ "$case" = other-case ] && [ ! -e "$SRC" ]; then
        test_skip "$id $case" "このファイルシステムは、大文字と小文字を区別する"
        teardown
        return 0
    fi
    if [ "$make $case" = "make_link_dst hardlink" ] && [ ! -e "$SRC" ]; then
        test_skip "$id $case" "リンク自身のハードリンクを作れない"
        teardown
        return 0
    fi
    # -a だと .. （共有の一時ディレクトリ）も出力され、他のプロセスの影響を受ける
    before="$(ls -lAR "$TMP")"
    [ "$case" != locked ] || lock_dir 0600 "$TMP/out/locked"
    if [ -n "$LOCKED_DIR" ] && [ -x "$LOCKED_DIR" ]; then
        test_skip "$id $case" "権限を外しても検索できる（root など）ため確認できない"
        unlock_dir
        teardown
        return 0
    fi
    rc=0
    # shellcheck disable=SC2329
    case "$case" in
        readlink-fails) got="$(readlink() { return 1; }; "$func" "$SRC" "$DST")" || rc=$? ;;
        ls-fails) got="$(ls() { return 1; }; "$func" "$SRC" "$DST")" || rc=$? ;;
        ls-silent) got="$(ls() { :; }; "$func" "$SRC" "$DST")" || rc=$? ;;
        *) got="$("$func" "$SRC" "$DST")" || rc=$? ;;
    esac
    unlock_dir
    # 判定できない場合は、何も出力せずに 1 を返す
    if [ "$want" = error ] && [ "$rc:$got" = "1:" ]; then
        e_success "$case: 判定できない"
    elif [ "$want" != error ] && [ "$rc:$got" = "0:$want" ]; then
        e_success "$case: $want"
    else
        e_failure "$case: 期待 $want / 実際 [${got}]（戻り値 ${rc}）"
        ERR=1
    fi
    if [ "$case" != locked ] && [ "$before" != "$(ls -lAR "$TMP")" ]; then
        e_failure "$case: ファイルシステムが変わった"
        ERR=1
    fi
    teardown
}

unit15() {
    e_header "L-11: link_src_state"
    local case want
    while read -r case want; do
        check_state L-11 link_src_state make_link_src "$case" "$want"
    done <<'CASES'
real-file clear
real-dir clear
absolute inside
relative inside
dotdot inside
chain inside
newline inside
space inside
parent inside
self-dir inside
slash-dir inside
inside-dir inside
through-dir inside
back-dir inside
real-inside-dir inside
dst-by-link inside
src-by-link clear
outside clear
similar clear
similar-dir clear
hardlink clear
other-case inside
dangling error
loop error
many error
dst-absent error
dst-link error
src-relative error
dst-relative error
readlink-fails error
locked error
CASES
}

unit16() {
    e_header "L-12: link_dst_state"
    local case want
    while read -r case want; do
        check_state L-12 link_dst_state make_link_dst "$case" "$want"
    done <<'CASES'
real-file clear
real-dir clear
own clear
broken clear
self-loop clear
absolute inside
relative inside
chain inside
newline inside
space inside
parent inside
dst-by-link inside
self-dir inside
inside-dir inside
back-dir inside
to-broken inside
mutual inside
shared clear
shared-chain clear
shared-dir clear
shared-inside-dir clear
same-name clear
unrelated clear
hardlink clear
other-case inside
dangling error
src-relative error
ls-fails error
ls-silent error
locked error
CASES

    # DST がリンクでなければ、link_src_state と同じ結果になる
    while read -r case want; do
        check_state L-12 link_dst_state make_link_src "$case" "$want"
    done <<'CASES'
real-file clear
absolute inside
inside-dir inside
outside clear
hardlink clear
dst-absent error
readlink-fails error
CASES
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
    unit16

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての link.sh のテストが成功しました"
    else
        e_failure "一部の link.sh のテストが失敗しました"
    fi
}

main
exit "$ERR"
