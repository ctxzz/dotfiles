#!/bin/bash
# zsh に渡す文字列は、bash に展開させない
# shellcheck disable=SC2016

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
. "$DOTPATH"/etc/lib/zinit.sh
. "$DOTPATH"/etc/doctor/checks/40_zsh.sh

ERR=0
export ERR
#
# -- END

# zinit の固定（.zsh/zinit.lock）のテスト。設計は docs/design/05b-sources.md。
# make doctor の確認（ZSH-09）のテストは、doctor_test.sh にある。
#
# 取得元は、一時ディレクトリに作った git のリポジトリである。PATH の先頭に置いた git が、
# https://github.com/ の URL を、その場所に置き換える。ほかの URL は失敗にする。本物の設定に、
# 取得元を変える経路は作らない。実行するスクリプトと zsh には、env -i で決めた環境変数だけを渡す。

# macOS では標準の bash 3.2 で実行する
SCRIPT_BASH="/bin/bash"
[ -x "$SCRIPT_BASH" ] || SCRIPT_BASH="$(command -v bash)"
REAL_GIT="$(command -v git)" || REAL_GIT=""
ZSH_BIN="$(command -v zsh)" || ZSH_BIN=""
NONE="1111111111111111111111111111111111111111"
PLUGINS="$(zinit_plugins "$DOTPATH/.zsh/60_zinit.zsh")"

# 名前に空白を含め、パスが分割されないことも、すべての検査で確かめる
TMP="$(mktemp -d "${TMPDIR:-/tmp}/zinit test.XXXXXX")"
TMP="$(unset CDPATH; cd "$TMP" && pwd -P)"
trap 'rm -rf "${TMP:?}"' EXIT
RC=0
OUT=""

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
{
is_equal() { [ "$1" = "$2" ] || { printf '期待: %s\n実際: %s\n' "$2" "$1" | e_indent; return 1; }; }
has_out() { [[ "$OUT" == *"$1"* ]] || { printf '出力に無い: %s\n%s\n' "$1" "$OUT" | e_indent; return 1; }; }
no_out() { [[ "$OUT" != *"$1"* ]] || { printf '出力にある: %s\n%s\n' "$1" "$OUT" | e_indent; return 1; }; }
is_missing() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
}

# --- 記録のファイル（zsh を使わない） ----------------------------------------------

lock_checks() {
    local file="$DOTPATH/.zsh/zinit.lock"
    e_header "ZL-01: 固定の記録"
    check "ファイルを読める" zinit_lock_readable "$file"
    check "正しくない行も、重なる行も無い" is_equal "$(zinit_lock_errors "$file")" ""
    check "行の形は「<owner>/<repo> <40 桁の 16 進数>」だけ" \
        is_equal "$(grep -vE '^(#.*|[A-Za-z0-9._-]+/[A-Za-z0-9._-]+ [0-9a-f]{40})?$' "$file" || :)" ""
    check "プラグインの一覧を読める" [ -n "$PLUGINS" ]
    check "本体とすべてのプラグインに行があり、余分な行が無い" \
        is_equal "$(zinit_lock_rows "$file" | sed 's/ .*//' | LC_ALL=C sort)" \
        "$(printf '%s\n' "$ZINIT_REPO" "$PLUGINS" | LC_ALL=C sort)"
    check "取得した日付の行がある" grep -qE '^# 最後に取得した日付: [0-9]{4}-[0-9]{2}-[0-9]{2}$' "$file"
    # zinit ice は、次の zinit light だけに効き、2 回続けて書くと前の指定が捨てられる
    check "すべてのプラグインで、直前の 1 行の ice に、同じ名前の ver がある" \
        is_equal "$(awk '
            /^[[:space:]]*(#|$)/ { next }
            /^zinit light "/ {
                split($0, part, "\"")
                want = "ver\"${_zinit_lock[" part[2] "]-}\""
                if (ice !~ /^zinit ice / || !index(ice, want)) print part[2]
                if (before ~ /^zinit ice /) print part[2] ": ice が 2 行"
            }
            { before = ice; ice = $0 }' "$DOTPATH/.zsh/60_zinit.zsh")" ""

    e_header "ZL-02: 記録の読み取り"
    {
        printf '# comment\n\n'
        printf 'a/one %s\n' "$NONE"
        printf 'a/one %s\n' "2222222222222222222222222222222222222222"
        printf 'a/short 1234\n'
        printf 'a/upper %s\n' "ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD"
        printf 'a/extra %s x\n' "$NONE"
        printf 'a/crlf %s\r\n' "$NONE"
        printf '../../up %s\n' "$NONE"
        printf 'a/last %s' "$NONE"
    } > "$TMP/lock"
    check "正しい行だけを読む。重なる行は、はじめの行を使う。最後に改行が無くてもよい" \
        is_equal "$({ LC_ALL=en_US.UTF-8 zinit_lock_rows "$TMP/lock"; } 2>/dev/null)" "a/one $NONE
a/last $NONE"
    check "正しくない行の番号を出す" is_equal "$(zinit_lock_errors "$TMP/lock" | sed 's/ .*//' | tr '\n' ' ')" "4 5 6 7 8 9 "
}

# --- 取得元と、使い捨てのリポジトリ --------------------------------------------------

# g ARGS...: テストの準備と確認に使う git。利用者の設定を読まない
g() {
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 "$REAL_GIT" -c user.name=test -c user.email=test@example.invalid \
        -c init.defaultBranch=main -c commit.gpgsign=false -c advice.detachedHead=false "$@"
}
origin() { printf '%s\n' "$TMP/origins/$1"; }
# commit REPO REV: 取得元の REPO の REV（v1、v2、v3 のタグ、または main）のコミット
commit() { g -C "$(origin "$1")" rev-parse "$2^{commit}"; }
# head_of REPO: 取得済みの REPO の HEAD
head_of() { g --git-dir="$(HOME="$TMP/home" XDG_DATA_HOME="" zinit_dir "$1")/.git" rev-parse HEAD; }
dir_of() { HOME="$TMP/home" XDG_DATA_HOME="" zinit_dir "$1"; }

# make_origin REPO: v1 と v2 の 2 つの版がある取得元を作る。v2 では _gone が無くなり、_new が増える
make_origin() {
    local dir
    dir="$(origin "$1")"
    mkdir -p "$dir/src"
    g init -q "$dir"
    printf 'print -r -- "loaded %s v1" >> "$LOADED"\n' "$1" > "$dir/main.zsh"
    echo "#compdef gone" > "$dir/src/_gone"
    echo "#compdef keep" > "$dir/src/_keep"
    [ "$1" != "$ZINIT_REPO" ] || printf '%s\n' "$FAKE_ZINIT" > "$dir/zinit.zsh"
    g -C "$dir" add -A
    g -C "$dir" commit -qm v1
    g -C "$dir" tag v1
    g -C "$dir" rm -q src/_gone
    echo "#compdef new" > "$dir/src/_new"
    advance "$1" v2
}
# advance REPO VERSION: 取得元の既定の枝を 1 つ進める
advance() {
    local dir
    dir="$(origin "$1")"
    printf 'print -r -- "loaded %s %s" >> "$LOADED"\n' "$1" "$2" > "$dir/main.zsh"
    g -C "$dir" add -A
    g -C "$dir" commit -qm "$2"
    g -C "$dir" tag "$2"
}

# zinit の代わり。本物の動作のうち、ice と light の、ここで使う部分だけを写したもの。
#   - zinit ice は、前の zinit ice の指定を捨てる
#   - light は、ディレクトリがあれば取得しない。ver があれば、取得のあとで取り出す。
#     取り出しに失敗しても、メッセージを出して、既定の枝のまま読み込む
FAKE_ZINIT='zinit() {
    local cmd="$1" dir; shift
    case "$cmd" in
        ice) typeset -g ZICE="${(M)@:#ver*}" ;;
        light)
            dir="${ZINIT_HOME:h}/plugins/${1/\//---}"
            if [[ ! -d $dir ]]; then
                command git clone -q "https://github.com/$1" "$dir" || return 1
                if [[ -n ${ZICE#ver} ]]; then
                    command git -C "$dir" checkout -q "${ZICE#ver}" 2>/dev/null || print -r -- "Cannot check out ${ZICE#ver}"
                fi
            fi
            ZICE=""
            source "$dir/main.zsh" ;;
    esac
}'

# write_lock FILE REV: すべてを、取得元の REV に固定する記録を書く
write_lock() {
    local repo
    {
        echo "# test"
        echo "# 最後に取得した日付: 2000-01-01"
        while IFS= read -r repo; do
            echo "$repo $(commit "$repo" "$2")"
        done <<< "$ZINIT_REPO
$PLUGINS"
    } > "$1"
}
# set_lock REPO COMMIT: 記録の 1 行を変える
set_lock() {
    sed "s|^$1 .*|$1 $2|" "$LOCK" > "$TMP/lock.new"
    cat "$TMP/lock.new" > "$LOCK"
}

prepare() {
    local repo
    mkdir "$TMP/origins" "$TMP/bin" "$TMP/repo" "$TMP/repo/etc"
    {
        printf '#!/bin/bash\nreal=%q\norigins=%q\nlog=%q\n' "$REAL_GIT" "$TMP/origins" "$TMP/git.log"
        cat <<'STUB'
printf '%s\n' "$*" >> "$log"
args=()
for arg in "$@"; do
    case "$arg" in
        https://github.com/*) arg="$origins/${arg#https://github.com/}" ;;
        *://*) echo "テストでは使えない URL: $arg" >&2; exit 97 ;;
    esac
    args+=("$arg")
done
exec "$real" "${args[@]}"
STUB
    } > "$TMP/bin/git"
    chmod +x "$TMP/bin/git"
    while IFS= read -r repo; do make_origin "$repo"; done <<< "$ZINIT_REPO
$PLUGINS"
    cp -R "$DOTPATH/etc/lib" "$DOTPATH/etc/init" "$TMP/repo/etc/"
    cp -R "$DOTPATH/.zsh" "$TMP/repo/.zsh"
    cp "$DOTPATH/Makefile" "$TMP/repo/Makefile"
    LOCK="$TMP/repo/.zsh/zinit.lock"
}

# new_home [REV]: 一時 HOME を作り直す。REV があれば、すべてが、その版で取得済みの状態にする。
# 利用者の git の設定には、取り出しを失敗させる hook と、取得元を変える指定を入れておく
new_home() {
    local repo dir
    rm -rf "${TMP:?}/home" "$TMP/hooks"
    mkdir "$TMP/home" "$TMP/hooks"
    printf '#!/bin/sh\necho hook >> "%s/hook.log"\nexit 1\n' "$TMP" > "$TMP/hooks/post-checkout"
    chmod +x "$TMP/hooks/post-checkout"
    [ -n "${1:-}" ] || return 0
    while IFS= read -r repo; do
        dir="$(dir_of "$repo")"
        mkdir -p "${dir%/*}"
        g clone -q "$(origin "$repo")" "$dir"
        g -C "$dir" reset -q --hard "$1"
        echo generated > "$dir/untracked.zwc"
    done <<< "$ZINIT_REPO
$PLUGINS"
}

# run_script NAME ARGS...: 使い捨てのリポジトリの etc/init/NAME を、利用者の設定と環境変数がある状態で実行する
run_script() {
    local name="$1"; shift
    printf '[core]\n\thooksPath = "%s"\n[url "https://example.invalid/"]\n\tinsteadOf = "%s/"\n[fetch]\n\tprune = true\n' \
        "$TMP/hooks" "$TMP/origins" > "$TMP/home/.gitconfig"
    : > "$TMP/git.log"
    rm -f "$TMP/hook.log"
    RC=0
    OUT="$(cd "$TMP" && env -i HOME="$TMP/home" PATH="$TMP/bin:$PATH" LANG=C DOTPATH="$TMP/repo" \
        GIT_DIR="$TMP/decoy/.git" GIT_WORK_TREE="$TMP/decoy" GIT_INDEX_FILE="$TMP/decoy/index" \
        "$SCRIPT_BASH" "$TMP/repo/etc/init/$name" "$@" 2>&1)" || RC=$?
}

# snapshot: 取得済みのものの、ファイルの内容と HEAD の一覧
snapshot() {
    (unset CDPATH; cd "$TMP/home" && find . -type f ! -name .gitconfig -exec cksum {} + | LC_ALL=C sort -k 3
        find . -type l | LC_ALL=C sort)
}

# --- make init（zinit_sync.sh） ----------------------------------------------------

sync_checks() {
    local p="zsh-users/zsh-completions" q="sindresorhus/pure" dir before repo links wrong="" name
    e_header "ZL-03: 未導入なら、何もしない"
    write_lock "$LOCK" v2
    new_home
    run_script zinit_sync.sh
    check "終了コードが 0" is_equal "$RC" 0
    check "未導入と示す" has_out "zinit: 未導入"
    check "git を実行しない" is_equal "$(cat "$TMP/git.log")" ""
    check "何も作らない" is_equal "$(ls "$TMP/home")" ""

    e_header "ZL-04: 記録と違うものを切り替える"
    new_home v1
    dir="$(dir_of "$p")"
    links="$TMP/home/.local/share/zinit/completions"
    mkdir "$links"
    ln -s "$dir/src/_gone" "$links/_gone"
    ln -s "$dir/src/_keep" "$links/_keep"
    ln -s "$TMP/none" "$links/_other"
    # 元のファイルより新しい .zwc があっても、切り替えたあとは使わせない
    echo stale > "$dir/main.zsh.zwc"
    echo same > "$dir/src/_keep.zwc"
    touch -t 203001010000 "$dir/main.zsh.zwc"
    mkdir "$TMP/decoy"
    run_script zinit_sync.sh
    check "終了コードが 0" is_equal "$RC" 0
    check "切り替えた数を示す" has_out "$(printf '%s\n' "$PLUGINS" | awk 'END { print NR + 1 }') 件を切り替えました"
    while IFS= read -r repo; do
        [ "$(head_of "$repo")" = "$(commit "$repo" v2)" ] || wrong="$wrong $repo"
    done <<< "$ZINIT_REPO
$PLUGINS"
    check "本体とすべてのプラグインが、記録のコミットになる" is_equal "$wrong" ""
    check "ファイルの内容も変わる" grep -q " v2" "$dir/main.zsh"
    check "枝を動かさない（detached HEAD）" is_equal "$(g -C "$dir" symbolic-ref -q HEAD || echo detached)" detached
    check "手元にあるコミットには、取得を行わない" is_equal "$(grep -c ' fetch ' "$TMP/git.log" || :)" 0
    check "利用者の hook を実行しない" is_missing "$TMP/hook.log"
    check "GIT_DIR などの場所に、何も作らない" is_equal "$(ls -A "$TMP/decoy")" ""
    check "変わったファイルの .zwc を消す" is_missing "$dir/main.zsh.zwc"
    check "変わらないファイルの .zwc は残す" [ -f "$dir/src/_keep.zwc" ]
    check "無くなったファイルを指す補完のリンクを消す" is_missing "$links/_gone"
    check "使える補完のリンクは残す" [ -e "$links/_keep" ]
    check "ほかの場所を指すリンクには触れない" [ -L "$links/_other" ]
    check "増えた補完の足し方を示す" has_out "zinit creinstall $p"

    e_header "ZL-05: 2 回目は、何も変えない"
    before="$(snapshot)"
    run_script zinit_sync.sh
    check "終了コードが 0" is_equal "$RC" 0
    check "すべて記録と同じと示す" has_out "すべて記録と同じです"
    check "ファイルが変わらない" is_equal "$(snapshot)" "$before"

    e_header "ZL-06: 手元に無いコミットは、取得してから切り替える"
    advance "$p" v3
    set_lock "$p" "$(commit "$p" v3)"
    run_script zinit_sync.sh
    check "切り替わる" is_equal "$(head_of "$p")" "$(commit "$p" v3)"
    check "必要な 1 件だけを取得する" is_equal "$(grep -c ' fetch ' "$TMP/git.log")" 1
    set_lock "$p" "$(commit "$p" v1)"
    run_script zinit_sync.sh
    check "古いコミットへも戻せる" is_equal "$(head_of "$p")" "$(commit "$p" v1)"

    e_header "ZL-07: 切り替えない場合"
    new_home v1
    write_lock "$LOCK" v2
    echo edited >> "$dir/main.zsh"
    before="$(cat "$dir/main.zsh")"
    run_script zinit_sync.sh
    check "変更がある: 終了コードが 0" is_equal "$RC" 0
    check "変更がある: 警告する" has_out "$p: ファイルに変更があるため、切り替えません"
    check "変更がある: 警告の数を最後に示す" has_out "警告 1 件"
    check "変更がある: HEAD が変わらない" is_equal "$(head_of "$p")" "$(commit "$p" v1)"
    check "変更がある: 変更が残る" is_equal "$(cat "$dir/main.zsh")" "$before"
    check "変更がある: ほかのものは切り替える" is_equal "$(head_of "$q")" "$(commit "$q" v2)"

    g -C "$dir" checkout -q --detach
    g -C "$dir" commit -qam local
    before="$(head_of "$p")"
    run_script zinit_sync.sh
    check "手元のコミットがある: 警告する" has_out "$p: 取得元に無いコミットがあるため、切り替えません"
    check "手元のコミットがある: HEAD が変わらない" is_equal "$(head_of "$p")" "$before"

    set_lock "$p" "$before"
    echo edited >> "$dir/main.zsh"
    run_script zinit_sync.sh
    check "HEAD が記録と同じ: 変更があっても、何も警告しない" no_out "警告"

    # プラグインのディレクトリはリポジトリでなく、その上の HOME がリポジトリである場合
    new_home v1
    write_lock "$LOCK" v2
    rm -rf "$dir"
    mkdir "$dir"
    echo binary > "$dir/fzf"
    g init -q "$TMP/home"
    g -C "$TMP/home" commit -q --allow-empty -m home
    before="$(g -C "$TMP/home" rev-parse HEAD)"
    run_script zinit_sync.sh
    check "git のリポジトリではない: 終了コードが 0" is_equal "$RC" 0
    check "git のリポジトリではない: 警告する" has_out "$p: git のリポジトリではない"
    check "git のリポジトリではない: 中身が残る" is_equal "$(cat "$dir/fzf")" binary
    check "git のリポジトリではない: 上のディレクトリのリポジトリに触れない" \
        is_equal "$(g -C "$TMP/home" rev-parse HEAD) $(g -C "$TMP/home" symbolic-ref HEAD)" "$before refs/heads/main"

    rm -rf "$dir"
    run_script zinit_sync.sh
    check "ディレクトリが無い: 警告しない" no_out "警告"
    check "ディレクトリが無い: 取得しない" is_missing "$dir"

    new_home v1
    set_lock "$p" "$NONE"
    run_script zinit_sync.sh
    check "記録のコミットが無い: 終了コードが 0" is_equal "$RC" 0
    check "記録のコミットが無い: 警告する" has_out "$p: 記録のコミットが取得元にありません"
    check "記録のコミットが無い: HEAD が変わらない" is_equal "$(head_of "$p")" "$(commit "$p" v1)"

    mv "$(origin "$p")" "$TMP/origins/moved"
    run_script zinit_sync.sh
    check "取得元に接続できない: 終了コードが 0" is_equal "$RC" 0
    check "取得元に接続できない: 警告する" has_out "$p: 取得元から取得できないため"
    mv "$TMP/origins/moved" "$(origin "$p")"

    new_home v1
    write_lock "$LOCK" v2
    # 追跡されていないファイルを上書きすることになるので、取り出しが失敗する
    echo mine > "$dir/src/_new"
    run_script zinit_sync.sh
    check "取り出しに失敗する: 終了コードが 0" is_equal "$RC" 0
    check "取り出しに失敗する: 警告する" has_out "$p: 切り替えに失敗しました"
    check "取り出しに失敗する: HEAD とファイルが変わらない" \
        is_equal "$(head_of "$p") $(cat "$dir/src/_new")" "$(commit "$p" v1) mine"

    for name in 形式の違う行 読めない記録; do
        new_home v1
        write_lock "$LOCK" v2
        if [ "$name" = 読めない記録 ]; then mv "$LOCK" "$TMP/lock.moved"; else set_lock "$p" broken; fi
        run_script zinit_sync.sh
        check "$name: 終了コードが 0" is_equal "$RC" 0
        check "$name: 警告する" has_out "警告 1 件"
        check "$name: HEAD が変わらない" is_equal "$(head_of "$p")" "$(commit "$p" v1)"
        [ ! -f "$TMP/lock.moved" ] || mv "$TMP/lock.moved" "$LOCK"
    done
}

# 両方の OS の初期化から呼ぶ。通しの実行は、init_test.sh と init_linux_test.sh と統合テストが行う
init_checks() {
    local file
    e_header "ZL-08: make init が、両方の OS で呼ぶ"
    for file in linux/30_zsh.sh osx/70_zsh.sh; do
        check "$file が zinit_sync.sh を呼ぶ" grep -qE '^bash "\$DOTPATH"/etc/init/zinit_sync\.sh \|\| ' "$DOTPATH/etc/init/$file"
    done
}

# --- make zinit-lock（zinit_lock.sh） ------------------------------------------------

bump_checks() {
    local p="junegunn/fzf" q="sindresorhus/pure" before
    e_header "ZL-09: 固定を上げる"
    new_home
    write_lock "$LOCK" v1
    echo "# 末尾のコメント" >> "$LOCK"
    run_script zinit_lock.sh "$p"
    check "1 件だけ: 終了コードが 0" is_equal "$RC" 0
    check "1 件だけ: その行が、取得元の先頭になる" grep -qxF "$p $(commit "$p" main)" "$LOCK"
    check "1 件だけ: ほかの行は変わらない" grep -qxF "$q $(commit "$q" v1)" "$LOCK"
    check "1 件だけ: 変わった行を示す" has_out "$p $(commit "$p" v1) -> $(commit "$p" main)"
    check "日付を書き換える" grep -qxF "# 最後に取得した日付: $(date +%Y-%m-%d)" "$LOCK"
    check "コメントを残す" is_equal "$(sed -n '1p;$p' "$LOCK")" "# test
# 末尾のコメント"
    check "余分なファイルを残さない" is_equal "$(find "$TMP/repo/.zsh" -name 'zinit.lock?*')" ""

    run_script zinit_lock.sh
    check "すべて: 終了コードが 0" is_equal "$RC" 0
    check "すべて: 取得元の先頭になる" is_equal "$(zinit_lock_rows "$LOCK")" "$(write_lock "$TMP/want" main; zinit_lock_rows "$TMP/want")"
    before="$(cat "$LOCK")"
    run_script zinit_lock.sh
    check "変わるものが無い: 終了コードが 0 で、書き換えない" is_equal "$RC $(cat "$LOCK")" "0 $before"

    e_header "ZL-10: 失敗したら、書き換えない"
    write_lock "$LOCK" v1
    before="$(cat "$LOCK")"
    run_script zinit_lock.sh none/none
    check "記録に無い名前: 失敗し、書き換えない" is_equal "$RC $(cat "$LOCK")" "1 $before"
    run_script zinit_lock.sh "$p" "$q"
    check "余分な引数: 失敗し、書き換えない" is_equal "$RC $(cat "$LOCK")" "1 $before"
    mv "$(origin "$q")" "$TMP/origins/moved"
    run_script zinit_lock.sh
    check "1 件を調べられない: 失敗し、書き換えない" is_equal "$RC $(cat "$LOCK")" "1 $before"
    check "1 件を調べられない: 名前を示す" has_out "$q: 取得元の先頭を調べられません"
    mv "$TMP/origins/moved" "$(origin "$q")"
    set_lock "$q" broken
    before="$(cat "$LOCK")"
    run_script zinit_lock.sh
    check "形式の違う行がある: 失敗し、書き換えない" is_equal "$RC $(cat "$LOCK")" "1 $before"

    e_header "ZL-11: make zinit-lock"
    write_lock "$LOCK" v1
    before="$(cat "$LOCK")"
    RC=0
    (cd "$TMP" && env -i HOME="$TMP/home" PATH="$TMP/bin:$PATH" make -C "$TMP/repo" zinit-lock \
        PLUGIN="$p; touch injected" > "$TMP/make.log" 2>&1) || RC=$?
    check "PLUGIN の値を、シェルに解釈させない" is_equal "$RC $(find "$TMP" -name injected) $(cat "$LOCK")" "2  $before"
    RC=0
    (cd "$TMP" && env -i HOME="$TMP/home" PATH="$TMP/bin:$PATH" make -C "$TMP/repo" zinit-lock PLUGIN="$p" \
        > "$TMP/make.log" 2>&1) || RC=$?
    check "PLUGIN で 1 件だけを上げる" is_equal "$RC $(zinit_lock_rows "$LOCK" | grep -cF "$(commit "$p" main)")" "0 1"
    check "PLUGIN で上げたとき、ほかの行は変わらない" grep -qxF "$q $(commit "$q" v1)" "$LOCK"
}

# --- 対話シェル（.zsh/60_zinit.zsh） -------------------------------------------------

# run_zsh: まっさらな環境の zsh -f で 60_zinit.zsh を読み込む。最後まで進めば、alive と出す。
# 標準出力は $TMP/out、標準エラーは $TMP/err、読み込まれた版は $TMP/loaded に入る
run_zsh() {
    : > "$TMP/loaded"
    : > "$TMP/git.log"
    RC=0
    (cd "$TMP" && env -i HOME="$TMP/home" ZDOTDIR="$TMP/home" PATH="$TMP/bin:$PATH" LANG=C LOADED="$TMP/loaded" \
        ZINIT_HOME="$TMP/home/.local/share/zinit/zinit.git" GIT_DIR="${1:-}" "$ZSH_BIN" -f -c '
            [[ -n $GIT_DIR ]] || unset GIT_DIR
            source "$HOME/.zsh/60_zinit.zsh"
            print -r -- alive' > "$TMP/out" 2> "$TMP/err" < /dev/null) || RC=$?
    OUT="$(cat "$TMP/out" "$TMP/err")"
}
# loaded_versions: 読み込まれたプラグインの版を、重なりを除いて出す
loaded_versions() { sed 's/.* //' "$TMP/loaded" | sort -u | tr '\n' ' '; }
# second_start NAME: 2 回目の起動は、何も出さず、git を実行しない
second_start() {
    run_zsh
    check "$1: 2 回目は、標準出力にも標準エラーにも何も出さない" is_equal "$RC $OUT" "0 alive"
    check "$1: 2 回目は、git を実行しない" is_equal "$(cat "$TMP/git.log")" ""
}
data_names() { find "$TMP/home/.local/share/zinit" -mindepth 1 -maxdepth 1 | sed 's|.*/||' | LC_ALL=C sort | tr '\n' ' '; }

zsh_checks() {
    local repo p="sindresorhus/pure" wrong="" n name
    n="$(printf '%s\n' "$PLUGINS" | awk 'END { print NR }')"
    e_header "ZL-12: まっさらな HOME からの起動"
    test_require zsh "ZL-12、ZL-13、ZL-14" || return 0
    # 既定の枝の先頭（v2 か v3）ではないコミットに固定する
    write_lock "$LOCK" v1
    new_home
    ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
    run_zsh
    check "終了コードが 0 で、最後まで進む" is_equal "$RC $(tail -n 1 "$TMP/out")" "0 alive"
    while IFS= read -r repo; do
        [ "$(head_of "$repo")" = "$(commit "$repo" v1)" ] || wrong="$wrong $repo"
    done <<< "$ZINIT_REPO
$PLUGINS"
    check "本体とすべてのプラグインが、記録のコミットで取り出される" is_equal "$wrong" ""
    check "$n 件を読み込む" is_equal "$(grep -c . "$TMP/loaded") $(loaded_versions)" "$n v1 "
    check "一時ディレクトリを残さない" is_equal "$(data_names)" "plugins zinit.git "
    second_start "固定あり"

    # 取得済みの機械を make init でそろえたあとも、シェルは新しい内容を読む
    write_lock "$LOCK" v2
    zsh_compile_all
    run_zsh
    check "記録だけを変えても、読み込む版は変わらない" is_equal "$(loaded_versions)" "v1 "
    run_script zinit_sync.sh
    run_zsh
    check "make init のあとは、古い .zwc ではなく、新しい版を読む" is_equal "$(loaded_versions)" "v2 "

    e_header "ZL-13: 固定できない場合も、シェルを使える"
    for name in 記録のファイルが無い 形式が違う; do
        write_lock "$LOCK" v1
        new_home
        ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
        if [ "$name" = 形式が違う ]; then sed 's/ ./ /' "$LOCK" > "$TMP/lock.new"; cat "$TMP/lock.new" > "$LOCK"; else rm "$LOCK"; fi
        run_zsh
        check "$name: 固定なしで、最後まで進む" is_equal "$RC $(tail -n 1 "$TMP/out") $(head_of "$p")" "0 alive $(commit "$p" main)"
        second_start "$name"
    done

    write_lock "$LOCK" v1
    set_lock "$p" "$NONE"
    new_home
    ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
    run_zsh
    check "プラグインのコミットが無い: 最後まで進み、初回だけメッセージが出る" has_out "Cannot check out $NONE"
    check "プラグインのコミットが無い: 既定の枝の先頭が残る" is_equal "$(head_of "$p")" "$(commit "$p" main)"
    second_start "プラグインのコミットが無い"

    e_header "ZL-14: 本体を取得できない場合"
    write_lock "$LOCK" v1
    set_lock "$ZINIT_REPO" "$NONE"
    new_home
    ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
    run_zsh
    check "コミットが無い: 最後まで進む" is_equal "$RC $(tail -n 1 "$TMP/out")" "0 alive"
    check "コミットが無い: 失敗を示す" has_out "The clone has failed."
    check "コミットが無い: 中途半端なものを残さない" is_equal "$(data_names)" ""
    write_lock "$LOCK" v1
    mkdir "$TMP/home/.local/share/zinit/zinit.git"
    g init -q "$TMP/user-repo"
    run_zsh "$TMP/user-repo/.git"
    check "次の起動で取得できる。空のディレクトリがあってもよい。GIT_DIR に影響されない" \
        is_equal "$(head_of "$ZINIT_REPO") $(data_names)" "$(commit "$ZINIT_REPO" v1) plugins zinit.git "
    rm "$TMP/home/.local/share/zinit/zinit.git/zinit.zsh"
    run_zsh
    check "中身のある、壊れた本体がある: 最後まで進み、消さない" \
        is_equal "$RC $(tail -n 1 "$TMP/out") $(data_names)" "0 alive plugins zinit.git "
    check "中身のある、壊れた本体がある: 失敗を示す" has_out "既にあるため、取得しません"
}
# zsh_compile_all: 取得済みのプラグインを、zinit と同じようにコンパイルする
zsh_compile_all() {
    env -i HOME="$TMP/home" ZDOTDIR="$TMP/home" PATH="$PATH" "$ZSH_BIN" -f -c \
        'for f in ~/.local/share/zinit/plugins/*/main.zsh; do zcompile $f; done'
}

# 変数名の直後に全角の文字を書くと、macOS の bash 3.2 は、その先頭のバイトまでを名前と読む（set -u の
# スクリプトは、そこで止まる）。Linux では起きないので、書き方を調べる。テストのファイルは対象にしない
wide_checks() {
    local file found="" total=0 re='\$[A-Za-z_][A-Za-z0-9_]*[^ -~'$'\t'']'
    e_header "ZL-15: 全角の文字の直前の変数は、波括弧で囲む"
    check "対照: 波括弧の無い書き方を見つける" is_equal "$(echo 'a="$a、$b"' | LC_ALL=C grep -c "$re")" 1
    check "対照: 波括弧のある書き方は許す" is_equal "$(echo 'a="${a}、$b"' | LC_ALL=C grep -c "$re")" 0
    while IFS= read -r file; do
        total=$((total + 1))
        found="$found$(LC_ALL=C grep -n "$re" "$file" | sed "s#^#${file#"$DOTPATH"/}:#")"
    done < <(find "$DOTPATH/etc/lib" "$DOTPATH/etc/init" "$DOTPATH/etc/doctor" "$DOTPATH/etc/test/integration" -name '*.sh')
    check "etc の $total 個のスクリプトに、波括弧の無い書き方が無い" is_equal "$found" ""
    check "調べるファイルがある" [ "$total" -gt 0 ]
}

lock_checks
init_checks
wide_checks
if test_require git "ZL-03 〜 ZL-14"; then
    prepare
    sync_checks
    bump_checks
    zsh_checks
fi

if [ "$ERR" -eq 0 ]; then
    e_success "すべての zinit の固定のテストが成功しました"
else
    e_failure "一部の zinit の固定のテストが失敗しました"
fi
exit "$ERR"
