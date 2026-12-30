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
# 権限を外したまま止まっても、消せるように戻す（chmod -R は、中のリンクをたどらない）
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "${TMP:?}"' EXIT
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
    # 本物の zinit は、60_zinit.zsh の ice が指すファイルが無いとエラーを出す
    case "$1" in
        "$ZINIT_REPO") printf '%s\n' "$FAKE_ZINIT" > "$dir/zinit.zsh" ;;
        junegunn/fzf) mkdir "$dir/bin"; echo "#!/bin/sh" > "$dir/bin/fzf-tmux"; chmod +x "$dir/bin/fzf-tmux" ;;
        sindresorhus/pure) : > "$dir/async.zsh"; : > "$dir/pure.zsh" ;;
    esac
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

# variant REPO TAG FROM COMMAND: 取得元の FROM の作業ツリーで COMMAND を実行し、TAG としてコミットする
variant() {
    local dir
    dir="$(origin "$1")"
    g -C "$dir" checkout -q --detach "$3"
    (cd "$dir" && eval "$4")
    printf 'print -r -- "loaded %s %s" >> "$LOADED"\n' "$1" "$2" > "$dir/main.zsh"
    g -C "$dir" add -A -f
    g -C "$dir" commit -qm "$2"
    g -C "$dir" tag "$2"
    g -C "$dir" checkout -q main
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
        printf '#!/bin/bash\nreal=%q\norigins=%q\nlog=%q\nstop=%q\n' "$REAL_GIT" "$TMP/origins" "$TMP/git.log" "$TMP/stop"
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
# $stop があれば、その名前の checkout の前か後で、呼び出し元のスクリプトを止める
if [ -f "$stop" ]; then
    read -r when name pid < "$stop"
    case "$*" in
        *"$name"*" checkout "*)
            [ "$when" = before ] || "$real" "${args[@]}"
            kill -9 "$pid"
            exit 1 ;;
    esac
fi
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
# stop_script WHEN NAME: zinit_sync.sh を、NAME の checkout の前（before）か後（after）で強制的に終わらせる
stop_script() {
    { (cd "$TMP" && env -i HOME="$TMP/home" PATH="$TMP/bin:$PATH" LANG=C DOTPATH="$TMP/repo" "$SCRIPT_BASH" -c '
        echo "$1 $2 $$" > "$3"
        exec "$BASH" "$DOTPATH/etc/init/zinit_sync.sh"' - "$1" "$2" "$TMP/stop") || :; } > /dev/null 2>&1
    rm "$TMP/stop"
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
        check "$name: 警告する" has_out "警告 $([ "$name" = 読めない記録 ] && echo 1 || echo 2) 件"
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
# 標準出力は $TMP/out、標準エラーは $TMP/err、読み込まれた版は $TMP/loaded に入る。
# 引数は、足す環境変数（NAME=VALUE）。そのあとの GIT_* の状態を $TMP/env に書く
ZSH_FLAGS=(-f)
run_zsh() {
    : > "$TMP/loaded"
    : > "$TMP/git.log"
    RC=0
    (cd "$TMP" && env -i HOME="$TMP/home" ZDOTDIR="$TMP/home" PATH="$TMP/bin:$PATH" LANG=C LOADED="$TMP/loaded" \
        ZINIT_HOME="$TMP/home/.local/share/zinit/zinit.git" ENV_FILE="$TMP/env" "$@" "$ZSH_BIN" "${ZSH_FLAGS[@]}" -c '
            GIT_COMMON_DIR_COPY=${GIT_COMMON_DIR-}
            [[ $GIT_COMMON_DIR_COPY != not-exported ]] || typeset +x GIT_COMMON_DIR
            source "$HOME/.zsh/60_zinit.zsh"
            env | grep "^GIT_" | sort > "$ENV_FILE"
            print -r -- "${GIT_COMMON_DIR-} ${(t)GIT_COMMON_DIR} $((${+_zinit_lock} + ${+_zinit_git_env}))" >> "$ENV_FILE"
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
    test_require zsh "ZL-12、ZL-13、ZL-14、ZL-16、ZL-18" || return 0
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
    run_zsh GIT_DIR="$TMP/user-repo/.git"
    check "次の起動で取得できる。空のディレクトリがあってもよい。GIT_DIR に影響されない" \
        is_equal "$(head_of "$ZINIT_REPO") $(data_names)" "$(commit "$ZINIT_REPO" v1) plugins zinit.git "
    rm "$TMP/home/.local/share/zinit/zinit.git/zinit.zsh"
    run_zsh
    check "中身のある、壊れた本体がある: 最後まで進み、消さない" \
        is_equal "$RC $(tail -n 1 "$TMP/out") $(data_names)" "0 alive plugins zinit.git "
    check "中身のある、壊れた本体がある: 失敗を示す" has_out "既にあるため、取得しません"
}

# outside: 外のリポジトリの HEAD、index、作業ツリーを含む、$TMP/outside の中のすべて
outside() { (unset CDPATH; cd "$TMP/outside" && find . | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort -k 3); }
# env_case NAME ASSIGNMENT...: 環境変数がある状態で、まっさらな HOME から起動する
env_case() {
    local name="$1" repo before want wrong=""; shift
    rm -rf "${TMP:?}/outside"
    mkdir "$TMP/outside" "$TMP/outside/empty"
    # 固定のコミットを持つリポジトリ（プラグインの写し）なら、HEAD まで変えられてしまう
    g clone -q "$(origin sindresorhus/pure)" "$TMP/outside/repo"
    before="$(outside)"
    want="$(printf '%s\n' "$@" | grep -v '=not-exported$' | LC_ALL=C sort)"
    new_home
    ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
    run_zsh "$@"
    # 本物の zinit は、同じ行の前に、カーソルを戻す制御文字を出す
    check "$name: 最後まで進む" is_equal "$RC $(tail -n 1 "$TMP/out" | grep -o 'alive$')" "0 alive"
    check "$name: 別のリポジトリも、外の場所も変わらない" is_equal "$(outside)" "$before"
    while read -r repo before; do
        [ "$(head_of "$repo")" = "$before" ] || wrong="$wrong $repo"
    done <<< "$(zinit_lock_rows "$LOCK")"
    check "$name: 本体とすべてのプラグインが、記録のコミットになる" is_equal "$wrong" ""
    check "$name: 環境変数が元に戻る" is_equal "$(sed '$d' "$TMP/env")" "$want"
}
env_cases() {
    env_case "$1、GIT_DIR が別のリポジトリ" GIT_DIR="$TMP/outside/repo/.git"
    env_case "$1、GIT_INDEX_FILE だけが外" GIT_INDEX_FILE="$TMP/outside/empty/index"
    env_case "$1、対象のすべて" GIT_DIR="$TMP/outside/repo/.git" GIT_WORK_TREE="$TMP/outside/repo" \
        GIT_INDEX_FILE="$TMP/outside/empty/index" GIT_OBJECT_DIRECTORY="$TMP/outside/empty/objects" \
        GIT_ALTERNATE_OBJECT_DIRECTORIES="$TMP/outside/repo/.git/objects" GIT_NAMESPACE= \
        GIT_QUARANTINE_PATH="$TMP/outside/empty" GIT_COMMON_DIR=not-exported
    check "$1: export されていない変数は、そのまま残る。途中で使った変数は残らない" \
        is_equal "$(tail -n 1 "$TMP/env")" "not-exported scalar 0"
}
env_checks() {
    local dir commit
    has zsh || return 0
    e_header "ZL-16: 取得のとき、GIT_* が指す別のリポジトリを変えない"
    write_lock "$LOCK" v1
    env_cases "代わりの zinit"
    second_start "取得のあと"
    set_lock "$ZINIT_REPO" "$NONE"
    new_home
    ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
    run_zsh GIT_DIR="$TMP/outside/repo/.git" GIT_INDEX_FILE=
    check "本体を取得できず、途中で終わる: 環境変数が元に戻る" is_equal "$(cat "$TMP/env")" "GIT_DIR=$TMP/outside/repo/.git
GIT_INDEX_FILE=
  0"

    # 固定した本物の zinit を取得する。プラグインの取得元は、手元のものを使う
    if [ "${SKIP_NETWORK_TESTS:-0}" = 1 ]; then
        test_skip "ZL-16（本物の zinit）" "SKIP_NETWORK_TESTS=1"
        return 0
    fi
    commit="$(zinit_lock_rows "$DOTPATH/.zsh/zinit.lock" | sed -n "s|^$ZINIT_REPO ||p")"
    dir="$(origin "$ZINIT_REPO")"
    mv "$dir" "$TMP/origins/fake"
    if zinit_git clone -q "https://github.com/$ZINIT_REPO" "$dir"; then
        write_lock_real "$commit"
        ZSH_FLAGS=(-f -i)
        env_cases "本物の zinit"
        run_zsh GIT_DIR="$TMP/outside/repo/.git"
        check "本物の zinit: 2 回目は、何も出さない" is_equal "$RC $OUT" "0 alive"
        ZSH_FLAGS=(-f)
        rm -rf "${dir:?}"
    else
        check "本物の zinit を取得できる（ネットワークが無ければ SKIP_NETWORK_TESTS=1 にする）" false
    fi
    mv "$TMP/origins/fake" "$dir"
}
# write_lock_real COMMIT: 本体だけを COMMIT に、ほかを v1 に固定する
write_lock_real() {
    local repo
    {
        echo "$ZINIT_REPO $1"
        while IFS= read -r repo; do echo "$repo $(commit "$repo" v1)"; done <<< "$PLUGINS"
    } > "$LOCK"
}

# --- make init が、消してはいけないもの、切り替えてはいけないもの -------------------------

# place REPO FROM TO: すべてを v1 で取得済みにし、REPO だけを FROM にして、記録を TO にする
place() {
    write_lock "$LOCK" v1
    new_home v1
    g -C "$(dir_of "$1")" reset -q --hard "$2"
    set_lock "$1" "$(commit "$1" "$3")"
}

safe_checks() {
    local p="zsh-users/zsh-autosuggestions" dir name kind links before out="$TMP/outer dir"
    dir="$(dir_of "$p")"
    links="$TMP/home/.local/share/zinit/completions"

    e_header "ZL-17: .zwc を消すとき、リンクをたどらない"
    mkdir "$out"
    variant "$p" dir v1 'mkdir lib; echo a > lib/foo.zsh; echo a > src/foo.zsh'
    variant "$p" absolute dir "rm -r lib; ln -s '$out' lib"
    variant "$p" relative dir 'rm -r lib; ln -s "../../../../../../outer dir" lib'
    variant "$p" inside dir 'rm -r lib; ln -s src lib'
    for name in absolute relative inside; do
        # 前のディレクトリに .zwc が無くても、リンクの先のものを消さない
        for kind in あり なし; do
            place "$p" dir "$name"
            echo keep > "$out/foo.zsh.zwc"
            echo keep > "$dir/src/foo.zsh.zwc"
            [ "$kind" = なし ] || echo stale > "$dir/lib/foo.zsh.zwc"
            run_script zinit_sync.sh
            check "ディレクトリがリンクに変わる（${name}、.zwc ${kind}）: 切り替わる" is_equal "$(head_of "$p")" "$(commit "$p" "$name")"
            check "ディレクトリがリンクに変わる（${name}、.zwc ${kind}）: リンクの先の .zwc が残る" \
                is_equal "$(cat "$out/foo.zsh.zwc" "$dir/src/foo.zsh.zwc" 2>&1)" "keep
keep"
        done
    done
    place "$p" absolute dir
    run_script zinit_sync.sh
    check "リンクがディレクトリに変わる: 切り替わり、リンクの先の .zwc が残る" \
        is_equal "$(head_of "$p") $(cat "$out/foo.zsh.zwc")" "$(commit "$p" dir) keep"
    check "リンクがディレクトリに変わる: 残したことを示す" has_out "リンクの先にあるため、消さずに残します"
    place "$p" v1 v2
    ln -s "$out/foo.zsh.zwc" "$dir/main.zsh.zwc"
    run_script zinit_sync.sh
    check ".zwc がリンク: 警告して、切り替えない" has_out "$p: 通常のファイルではない .zwc があるため、切り替えません"
    check ".zwc がリンク: リンクも、その先も残る" is_equal "$(head_of "$p") $(cat "$dir/main.zsh.zwc")" "$(commit "$p" v1) keep"

    place "$p" v1 v2
    echo compiled > "$dir/main.zsh.zwc"
    mv "$dir" "$out/moved"
    ln -s "$out/moved" "$dir"
    mkdir "$links"
    ln -s "$dir/none" "$links/_none"
    before="$(cd "$out" && find . -type f -exec cksum {} + | LC_ALL=C sort)"
    run_script zinit_sync.sh
    check "プラグインのディレクトリがリンク: 終了コードが 0 で、警告する" \
        has_out "$p: 自分で管理している可能性があるため（ディレクトリがリンク）、切り替えません"
    check "プラグインのディレクトリがリンク: リンクの先が変わらず、補完のリンクも残る" \
        is_equal "$RC $(cd "$out" && find . -type f -exec cksum {} + | LC_ALL=C sort) $(ls "$links")" "0 $before _none"
    rm "$dir"
    mv "$out/moved" "$dir"
    mv "$dir/.git" "$out/moved.git"
    ln -s "$out/moved.git" "$dir/.git"
    run_script zinit_sync.sh
    check ".git がリンク: 切り替えない" is_equal "$(head_of "$p")" "$(commit "$p" v1)"
    check ".git がリンク: 理由を示す" has_out "$p: 自分で管理している可能性があるため（.git がリンク）、切り替えません"
    rm -rf "${out:?}/moved.git"

    e_header "ZL-18: 途中で強制的に終わっても、もう一度実行すれば直る"
    for name in before after; do
        write_lock "$LOCK" v2
        new_home v1
        ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
        mkdir "$links"
        ln -s "$dir/src/_gone" "$links/_gone"
        if has zsh; then zsh_compile_all; else echo stale > "$dir/main.zsh.zwc"; fi
        # .zwc のほうが新しければ、zsh は .zwc を使う
        touch -t 203001010000 "$dir/main.zsh.zwc"
        stop_script "$name" "${dir##*/}"
        check "checkout の $name で止まる: .zwc は、もう無い" is_missing "$dir/main.zsh.zwc"
        check "checkout の $name で止まる: 対照: 途中で止まっている" is_equal "$(head_of "$p")" \
            "$(commit "$p" "$([ "$name" = before ] && echo v1 || echo v2)")"
        run_script zinit_sync.sh
        check "checkout の $name で止まる: 次の実行で、記録のコミットになる" is_equal "$RC $(head_of "$p")" "0 $(commit "$p" v2)"
        check "checkout の $name で止まる: 次の実行で、壊れた補完のリンクが片付く" is_missing "$links/_gone"
        if has zsh; then
            run_zsh
            check "checkout の $name で止まる: zsh が、新しいコードを読む" is_equal "$(loaded_versions)" "v2 "
        fi
    done

    e_header "ZL-19: 無視対象の、利用者のファイルを上書きしない"
    variant "$p" ignored v1 'echo notes.txt > .gitignore'
    variant "$p" tracked ignored 'echo upstream > notes.txt'
    place "$p" ignored tracked
    echo mine > "$dir/notes.txt"
    echo compiled > "$dir/main.zsh.zwc"
    for name in "1 回目" "2 回目"; do
        run_script zinit_sync.sh
        check "$name: 終了コードが 0 で、利用者の内容が残り、切り替えない" \
            is_equal "$RC $(cat "$dir/notes.txt") $(head_of "$p")" "0 mine $(commit "$p" ignored)"
        check "$name: 警告する" has_out "$p: 切り替えに失敗しました"
        check "$name: 妨げになっているファイルの名前を示す" has_out "notes.txt"
        check "$name: 追跡されているファイルは変わらない" \
            is_equal "$(g -C "$dir" status --porcelain --untracked-files=no)" ""
    done
    mv "$dir/notes.txt" "$TMP/notes.txt"
    run_script zinit_sync.sh
    check "ファイルを移せば、切り替わる" is_equal "$(head_of "$p") $(cat "$dir/notes.txt")" "$(commit "$p" tracked) upstream"

    e_header "ZL-20: 途中の操作があれば、切り替えない"
    printf '#!/bin/sh\nsed "1s/^pick/edit/" "$1" > "$1.new" && mv "$1.new" "$1"\n' > "$TMP/bin/todo"
    chmod +x "$TMP/bin/todo"
    place "$p" v2 v1
    GIT_SEQUENCE_EDITOR="\"$TMP/bin/todo\"" g -C "$dir" rebase -q -i "$(commit "$p" v1)" > /dev/null 2>&1
    check "対照: rebase が途中で、変更は無い" is_equal \
        "$([ -d "$dir/.git/rebase-merge" ] && echo rebase) $(head_of "$p") $(g -C "$dir" status --porcelain --untracked-files=no)" \
        "rebase $(commit "$p" v2) "
    run_script zinit_sync.sh
    check "rebase の途中: 終了コードが 0 で、切り替えない" is_equal "$RC $(head_of "$p")" "0 $(commit "$p" v2)"
    check "rebase の途中: 理由を示す" has_out "$p: git の操作が途中のため（rebase-merge）、切り替えません"
    check "rebase の途中: rebase を続けられる" g -C "$dir" rebase --abort
    place "$p" v1 v2
    g -C "$dir" merge -q -s ours --no-ff --no-commit "$(commit "$p" v2)" > /dev/null 2>&1
    run_script zinit_sync.sh
    check "merge の途中: 切り替えない" is_equal "$RC $(head_of "$p")" "0 $(commit "$p" v1)"
    check "merge の途中: 理由を示す" has_out "$p: git の操作が途中のため（MERGE_HEAD）、切り替えません"
    place "$p" v1 v2
    for name in rebase-apply CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG sequencer; do
        : > "$dir/.git/$name"
        run_script zinit_sync.sh
        check "$name がある: 切り替えない" is_equal "$(head_of "$p")" "$(commit "$p" v1)"
        check "$name がある: 理由を示す" has_out "$p: git の操作が途中のため（${name}）、切り替えません"
        rm "$dir/.git/$name"
    done
    run_script zinit_sync.sh
    check "途中の操作が無ければ、切り替える" is_equal "$(head_of "$p")" "$(commit "$p" v2)"
}

# --- 別のリポジトリを使うプラグインと、補完のディレクトリ ----------------------------------

# state_of DIR: DIR の中のすべての種類、時刻、リンク先と、ファイルの内容。HEAD、index、作業ツリーを含む
state_of() {
    (unset CDPATH; cd "$1" && LC_ALL=C ls -lAR . && find . -type f -exec cksum {} + | LC_ALL=C sort -k 3)
}

# foreign_case KIND: プラグインの git の管理ディレクトリを、$1 の形で、別のリポジトリに向ける
foreign_case() {
    local p="zsh-users/zsh-autosuggestions" kind="$1" out="$TMP/foreign dir" dir reason item
    dir="$(dir_of "$p")"
    rm -rf "${out:?}"
    mkdir "$out"
    place "$p" v1 v2
    g clone -q "$(origin "$p")" "$out/repo"
    g -C "$out/repo" checkout -q --detach v1
    mv "$dir/.git" "$out/original.git"
    reason=".git がディレクトリではない"
    case "$kind" in
        別のリポジトリ) echo "gitdir: $out/repo/.git" > "$dir/.git" ;;
        写した相対の指定)
            echo "gitdir: ../../../../../../foreign dir/repo/.git" > "$dir/.git" ;;
        写したworktree)
            g -C "$out/repo" worktree add -q --detach "$out/worktree" v1
            cp "$out/worktree/.git" "$dir/.git" ;;
        separate-git-dir)
            mv "$out/original.git" "$dir/.git"
            g -C "$dir" init -q --separate-git-dir "$out/separate.git" ;;
        new-workdir)
            reason=".git の中の config がリンク"
            mkdir "$dir/.git"
            for item in config objects packed-refs refs; do ln -s "$out/repo/.git/$item" "$dir/.git/$item"; done
            cp "$out/repo/.git/HEAD" "$out/repo/.git/index" "$dir/.git" ;;
        commondir)
            reason=".git の中の commondir が別の場所を指す"
            mkdir "$dir/.git"
            cp "$out/repo/.git/HEAD" "$out/repo/.git/index" "$dir/.git"
            echo "$out/repo/.git" > "$dir/.git/commondir" ;;
    esac
    check "${kind}: 対照: git は、別の場所の HEAD を読む" is_equal "$(head_of "$p")" "$(commit "$p" v1)"
    # 記録のコミットが手元に無くても、取得に進まない
    [ "$kind" != commondir ] || set_lock "$p" "$NONE"
    refuse_case "$kind" "$p" "$reason"
}

# late REPO: 取得元に新しい枝を作り、記録をそのコミットにする。取得済みのものは、fetch が要る
late() {
    local dir
    dir="$(origin "$1")"
    g -C "$dir" checkout -q -B late v2
    g -C "$dir" commit -q --allow-empty -m late
    g -C "$dir" checkout -q main
    set_lock "$1" "$(commit "$1" late)"
}

# inner_case KIND [REPO]: 取得済みの REPO の .git の中を、KIND の状態にする
inner_case() {
    local kind="$1" p="${2:-zsh-users/zsh-autosuggestions}" out="$TMP/foreign dir" git reason="" mode="" locked=""
    git="$(dir_of "$p")/.git"
    rm -rf "${out:?}"
    mkdir "$out"
    place "$p" v1 v2
    g clone -q "$(origin "$p")" "$out/repo"
    g -C "$out/repo" checkout -q --detach v1
    case "$kind" in
        refs/remotes)
            late "$p"
            check "${kind}: 対照: 記録のコミットは、手元に無い" is_equal \
                "$(g --git-dir="$git" cat-file -e "$(commit "$p" late)" 2>/dev/null || echo none)" none
            mv "$git/refs/remotes" "$out/original"
            ln -s "$out/repo/.git/refs/remotes" "$git/refs/remotes" ;;
        logs/HEAD)
            mv "$git/logs/HEAD" "$out/original"
            ln -s "$out/repo/.git/logs/HEAD" "$git/logs/HEAD" ;;
        hooks/*)
            mkdir -p "$git/${kind%/*}"
            echo mine > "$out/hook"
            ln -s "$out/hook" "$git/$kind" ;;
        一覧を読めない.git)
            mv "$git/logs" "$out/original"
            ln -s "$out/repo/.git/logs" "$git/logs"
            mode=300 locked="$git" ;;
        読めないrefs) mode=000 locked="$git/refs" ;;
        読めないhooks) mkdir -p "$git/hooks"; mode=000 locked="$git/hooks" ;;
        findが失敗する) printf '#!/bin/sh\nexit 1\n' > "$TMP/bin/find" ;;
        findが無い) printf '#!/bin/sh\nexit 127\n' > "$TMP/bin/find" ;;
    esac
    case "$kind" in
        */*) reason=".git の中の $kind がリンク" ;;
        *) reason=".git の中を確かめられない" ;;
    esac
    [ ! -e "$TMP/bin/find" ] || chmod +x "$TMP/bin/find"
    refuse_case "$kind" "$p" "$reason" "$mode" "$locked"
    rm -f "$TMP/bin/find"
}

# refuse_case KIND REPO REASON [MODE LOCKED]: 切り替えを見送り、$TMP/foreign dir も REPO も変えない。
# MODE があれば、スクリプトを実行する間だけ、LOCKED の権限を MODE にする
refuse_case() {
    local kind="$1" p="$2" reason="$3" mode="${4:-}" locked="${5:-}" out="$TMP/foreign dir" dir links before name
    dir="$(dir_of "$p")"
    links="$TMP/home/.local/share/zinit/completions"
    echo compiled > "$dir/main.zsh.zwc"
    mkdir "$links"
    ln -s "$dir/src/_none" "$links/_none"
    # 実行のあとで 755 に戻すので、比べる前の状態も 755 にそろえる（はじめの権限は、umask で変わる）
    [ -z "$mode" ] || chmod 755 "$locked"
    before="$(state_of "$out"; state_of "$dir")"
    for name in 記録と違う 記録と同じ; do
        [ "$name" = 記録と違う ] || set_lock "$p" "$(commit "$p" v1)"
        [ -z "$mode" ] || chmod "$mode" "$locked"
        run_script zinit_sync.sh
        [ -z "$mode" ] || chmod 755 "$locked"
        check "${kind}（${name}）: 終了コードが 0 で、外もプラグインも変わらない" \
            is_equal "$RC $(state_of "$out"; state_of "$dir")" "0 $before"
        check "${kind}（${name}）: 理由と、対処の場所を示す" \
            has_out "$p: 自分で管理している可能性があるため（${reason}）、切り替えません。README の「zinit の固定」を見てください"
        check "${kind}（${name}）: 補完のリンクが残る" is_equal "$(ls "$links")" _none
        check "${kind}（${name}）: そのプラグインに git を実行しない" is_equal "$(grep -cF "${dir##*/}" "$TMP/git.log")" 0
    done
}

foreign_checks() {
    local p="zsh-users/zsh-autosuggestions" q="sindresorhus/pure" out="$TMP/links dir" kind state dir links from
    e_header "ZL-23: 別のリポジトリを使うプラグインを、切り替えない"
    for kind in 別のリポジトリ 写した相対の指定 写したworktree separate-git-dir new-workdir commondir; do foreign_case "$kind"; done
    for kind in refs/remotes logs/HEAD hooks/pre-commit "hooks/a b/c/pre-commit" findが失敗する findが無い; do inner_case "$kind"; done
    inner_case logs/HEAD "$ZINIT_REPO"
    mkdir "$TMP/locked"
    chmod 300 "$TMP/locked"
    for kind in 一覧を読めない.git 読めないrefs 読めないhooks; do
        if ls "$TMP/locked" > /dev/null 2>&1; then
            test_skip "ZL-23 $kind" "権限を外しても読める（root など）ため確認できない"
        else
            inner_case "$kind"
        fi
    done

    e_header "ZL-24: 補完のディレクトリがリンクなら、片付けない"
    dir="$(dir_of "$p")"
    links="$TMP/home/.local/share/zinit/completions"
    mkdir "$out"
    for kind in 絶対 相対; do
        for from in v1 v2; do
            place "$p" "$from" v2
            ln -sf "$dir/src/_none" "$out/_none"
            if [ "$kind" = 絶対 ]; then ln -s "$out" "$links"; else ln -s "../../../../links dir" "$links"; fi
            check "${kind}のリンク、$from から: 対照: リンクの先が見える" is_equal "$(ls "$links/")" _none
            run_script zinit_sync.sh
            check "${kind}のリンク、$from から: 記録のコミットになり、外のリンクが残る" \
                is_equal "$RC $(head_of "$p") $(ls "$out")" "0 $(commit "$p" v2) _none"
            check "${kind}のリンク、$from から: 警告は 1 度だけ" \
                is_equal "$(grep -c "補完のディレクトリがリンクのため" <<< "$OUT")" 1
        done
    done
    for from in v1 v2; do
        place "$p" "$from" v2
        run_script zinit_sync.sh
        check "ディレクトリが無い、$from から: 警告しない" is_equal "$RC $(grep -c "警告" <<< "$OUT")" "0 0"
        echo mine > "$links"
        run_script zinit_sync.sh
        check "ディレクトリではない、$from から: 何もしない" is_equal "$RC $(cat "$links") $(grep -c "警告" <<< "$OUT")" "0 mine 0"
        rm "$links"
        place "$p" "$from" v2
        mkdir "$links"
        ln -s "$dir/src/_none" "$links/_none"
        ln -s "$out/missing" "$links/_other"
        run_script zinit_sync.sh
        check "通常のディレクトリ、$from から: 壊れたリンクだけを片付け、ほかを指すものは残す" is_equal "$RC $(ls "$links")" "0 _other"
    done

    e_header "ZL-25: 切り替えを見送ったら、補完のリンクに触れない"
    for state in 変更がある 手元のコミットがある 途中の操作がある 調べられない 取得元に無い 切り替えに失敗する; do
        place "$p" v1 v2
        place_state "$state" "$p" "$dir"
        mkdir "$links"
        ln -s "$dir/src/_none" "$links/_none"
        ln -s "$(dir_of "$q")/src/_none" "$links/_done"
        run_script zinit_sync.sh
        check "${state}: 警告し、補完のリンクが残る。ほかのプラグインのものは片付ける" \
            is_equal "$RC $(ls "$links") $(grep -c "$p: " <<< "$OUT")" "0 _none 1"
    done
}

# accept_checks: 切り替えてよい形のリポジトリを、誤って見送らない
accept_checks() {
    local p="zsh-users/zsh-autosuggestions" dir from kind lib="$TMP/library"
    e_header "ZL-26: リンクの無い .git は、形が違っても切り替える"
    dir="$(dir_of "$p")"
    from="$(origin "$p")"
    g init -q "$lib"
    echo lib > "$lib/file"
    g -C "$lib" add -A
    g -C "$lib" commit -qm lib
    variant "$p" module1 v1 'g -c protocol.file.allow=always submodule --quiet add "$lib" module' 2> /dev/null
    variant "$p" module2 module1 'echo 2 > src/two' 2> /dev/null
    for kind in 通常 浅い 共有 サブモジュール; do
        place "$p" v1 v2
        mv "$dir" "$TMP/home/original"
        case "$kind" in
            通常) g clone -q "$from" "$dir"; g -C "$dir" checkout -q --detach v1; late "$p" ;;
            浅い) g clone -q --depth 1 --no-single-branch "file://$from" "$dir"; late "$p" ;;
            共有) g clone -q --shared "$from" "$dir"; g -C "$dir" checkout -q --detach v1 ;;
            サブモジュール)
                g clone -q "$from" "$dir"
                g -C "$dir" checkout -q --detach module1
                g -C "$dir" -c protocol.file.allow=always submodule --quiet update --init
                set_lock "$p" "$(commit "$p" module2)" ;;
        esac
        case "$kind" in
            通常) check "${kind}: 対照: リンクが無い" is_equal "$(find "$dir/.git" -type l)" "" ;;
            浅い) check "${kind}: 対照: 浅い" [ -f "$dir/.git/shallow" ] ;;
            共有) check "${kind}: 対照: alternates がある" [ -s "$dir/.git/objects/info/alternates" ] ;;
            サブモジュール) check "${kind}: 対照: modules があり、中身も取り出してある" [ -d "$dir/.git/modules/module" -a -f "$dir/module/file" ] ;;
        esac
        check "${kind}: 対照: 記録と違う" [ "$(head_of "$p")" != "$(lock_of "$p")" ]
        run_script zinit_sync.sh
        check "${kind}: 切り替わり、警告しない" is_equal "$RC $(head_of "$p") $(grep -c 警告 <<< "$OUT")" "0 $(lock_of "$p") 0"
    done
}
# lock_of REPO: 記録のコミット
lock_of() { zinit_lock_rows "$LOCK" | sed -n "s|^$1 ||p"; }

# place_state STATE REPO DIR: 切り替えを見送る状態にする
place_state() {
    case "$1" in
        変更がある) echo mine >> "$3/main.zsh" ;;
        手元のコミットがある) echo mine >> "$3/main.zsh"; g -C "$3" commit -qam mine ;;
        途中の操作がある) : > "$3/.git/MERGE_HEAD" ;;
        調べられない) echo broken > "$3/.git/index" ;;
        取得元に無い) set_lock "$2" "$NONE" ;;
        # v2 で増えるファイルを、利用者が先に置いている
        切り替えに失敗する) echo mine > "$3/src/_new" ;;
    esac
}

# --- 記録の空白と、行の欠落 ------------------------------------------------------------

lack_checks() {
    local p="junegunn/fzf" q="sindresorhus/pure" indented
    e_header "ZL-21: 行頭に空白がある記録"
    write_lock "$LOCK" v1
    sed "s|^$p |  $p |; s|^$q |$(printf '\t')$q  |" "$LOCK" > "$TMP/lock.new"
    cat "$TMP/lock.new" > "$LOCK"
    indented="$(cat "$LOCK")"
    check "対照: 空白がある" is_equal "$(grep -c '^[[:space:]]' "$LOCK")" 2
    check "正しい行として読む" is_equal "$(zinit_lock_errors "$LOCK")$(zinit_lock_rows "$LOCK" | grep -c .)" "$(grep -vc '^#' "$LOCK")"
    if has zsh; then
        new_home
        ln -s "$TMP/repo/.zsh" "$TMP/home/.zsh"
        run_zsh
        check "対話シェルも、正しい行として読む" is_equal "$(head_of "$p") $(head_of "$q")" "$(commit "$p" v1) $(commit "$q" v1)"
    fi
    new_home
    run_script zinit_lock.sh "$p"
    check "make zinit-lock（1 件）: 書き換わる" is_equal \
        "$RC $(zinit_lock_rows "$LOCK" | grep "^$p ")" "0 $p $(commit "$p" main)"
    printf '%s\n' "$indented" > "$LOCK"
    run_script zinit_lock.sh
    check "make zinit-lock（すべて）: すべての行が書き換わる" is_equal \
        "$RC $(zinit_lock_rows "$LOCK")" "0 $(write_lock "$TMP/want" main; zinit_lock_rows "$TMP/want")"
    # 書き換えの部分を壊した写しで、読み直しの確認を試す
    write_lock "$LOCK" v1
    indented="$(cat "$LOCK")"
    sed 's/then line="$repo $new"; fi/then :; fi/' "$TMP/repo/etc/init/zinit_lock.sh" > "$TMP/repo/etc/init/broken.sh"
    check "対照: 壊した写しである" is_equal "$(diff "$TMP/repo/etc/init/zinit_lock.sh" "$TMP/repo/etc/init/broken.sh" | grep -c '^>')" 1
    run_script broken.sh
    check "書き換えの漏れ: 失敗し、理由を示す" has_out "ファイルを置き換えません"
    check "書き換えの漏れ: 終了コードが 0 でなく、記録も一時ファイルも残さない" is_equal \
        "$([ "$RC" -ne 0 ] && echo NG) $(cat "$LOCK") $(find "$(dirname "$LOCK")" -name "zinit.lock.*")" "NG $indented "
    rm "$TMP/repo/etc/init/broken.sh"

    e_header "ZL-22: 空の記録と、行の欠けた記録"
    new_home v1
    printf '# コメントだけ\n' > "$LOCK"
    run_script zinit_sync.sh
    check "空の記録: 終了コードが 0 で、何も変えない" is_equal "$RC $(head_of "$p")" "0 $(commit "$p" v1)"
    check "空の記録: 警告する" has_out "固定の記録に、正しい行が 1 つもありません"
    check "空の記録: 記録と同じとは示さない" no_out "記録と同じ"
    write_lock "$LOCK" v2
    grep -v "^$p " "$LOCK" > "$TMP/lock.new"
    cat "$TMP/lock.new" > "$LOCK"
    for indented in "1 回目" "2 回目"; do
        run_script zinit_sync.sh
        check "行が欠けた記録（${indented}）: 終了コードが 0 で、名前を警告する" has_out "$p: 固定の記録に行が無いため"
        check "行が欠けた記録（${indented}）: 記録と同じとは示さない" no_out "すべて記録と同じ"
        check "行が欠けた記録（${indented}）: ほかのものは切り替え、その 1 件は変えない" is_equal \
            "$RC $(head_of "$q") $(head_of "$p")" "0 $(commit "$q" v2) $(commit "$p" v1)"
    done
}

# zsh_compile_all: 取得済みのプラグインを、zinit と同じようにコンパイルする
zsh_compile_all() {
    env -i HOME="$TMP/home" ZDOTDIR="$TMP/home" PATH="$PATH" "$ZSH_BIN" -f -c \
        'for f in ~/.local/share/zinit/plugins/*/main.zsh; do zcompile $f; done'
}

# 変数名の直後に全角の文字を書くと、macOS の bash 3.2 は、その先頭のバイトまでを名前と読む（set -u の
# スクリプトは、そこで止まる）。Linux では起きないので、書き方を調べる。
# テストのファイルは、原則として対象にしない（全角の表示名が多い）。このファイル自身は対象にする
wide_checks() {
    local file found="" total=0 re='\$[A-Za-z_][A-Za-z0-9_]*[^ -~'$'\t'']'
    e_header "ZL-15: 全角の文字の直前の変数は、波括弧で囲む"
    check "対照: 波括弧の無い書き方を見つける" is_equal "$(printf 'a="$%s、$b"' a | LC_ALL=C grep -c "$re")" 1
    check "対照: 波括弧のある書き方は許す" is_equal "$(echo 'a="${a}、$b"' | LC_ALL=C grep -c "$re")" 0
    while IFS= read -r file; do
        total=$((total + 1))
        found="$found$(LC_ALL=C grep -n "$re" "$file" | sed "s#^#${file#"$DOTPATH"/}:#")"
    done < <(find "$DOTPATH/etc/lib" "$DOTPATH/etc/init" "$DOTPATH/etc/doctor" "$DOTPATH/etc/test/integration" -name '*.sh'
        echo "$DOTPATH/etc/test/zinit_test.sh")
    check "etc の $total 個のスクリプトに、波括弧の無い書き方が無い" is_equal "$found" ""
    check "調べるファイルがある" [ "$total" -gt 0 ]
}

lock_checks
init_checks
wide_checks
if test_require git "ZL-03 〜 ZL-14、ZL-16 〜 ZL-26"; then
    prepare
    sync_checks
    bump_checks
    zsh_checks
    env_checks
    safe_checks
    foreign_checks
    accept_checks
    lack_checks
fi

if [ "$ERR" -eq 0 ]; then
    e_success "すべての zinit の固定のテストが成功しました"
else
    e_failure "一部の zinit の固定のテストが失敗しました"
fi
exit "$ERR"
