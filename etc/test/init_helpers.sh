#!/bin/bash
# 初期化スクリプトを、実際のマシンから隔離して実行するための補助関数。source して使う。
# etc/lib/vital.sh、test_lib.sh、deploy_helpers.sh を先に読み込み、ERR=0 と、
# make_test_home で作った TEST_HOME を用意してから init_harness を呼ぶこと。
# 設計: docs/design/05a-init-upgrade.md 4.1 節
#
# 本物のコマンド（brew、sudo、curl など）に到達しない理由:
#   - 環境変数は env -i で空から作る。
#   - PATH には、スタブの SB_STUB と、基本のコマンドへのリンクだけを集めた SB_BASE しか無い。
#     スタブを置き忘れたコマンドは「見つからない」扱いになり、本物は動かない。
#   - Homebrew の探索先（DOTFILES_BREW_PREFIX）は、必ず疑似プレフィックス SB_PREFIX にする。
#   - 実行するのは、リポジトリの使い捨ての写し SB_REPO である。HOME と TMPDIR も使い捨てにする。
#   - スタブは、自分の場所と PATH も記録する。run_target が実行のたびに、すべてが
#     使い捨ての環境の中であることを確かめる（check_isolation）。

# 初期化スクリプトが使う、基本のコマンド。ほかに要るものがあれば init_harness に渡す。
INIT_BASE_COMMANDS="bash env basename dirname tr sed awk grep cksum cmp readlink id date
    mkdir ln cp mv rm chmod mktemp"

REAL_MAKE=""
REPO_TEMPLATE=""

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }

# init_harness [COMMAND...]: テスト全体で 1 回だけ呼ぶ準備。COMMAND は基本のコマンドに足す
init_harness() {
    local file dir
    if [ "$#" -gt 0 ]; then INIT_BASE_COMMANDS="$INIT_BASE_COMMANDS $*"; fi
    REAL_MAKE="$(command -v make)" || REAL_MAKE=""
    case "$REAL_MAKE" in
        /*) ;;
        *) ng "make の場所を確認できません"; exit 1 ;;
    esac

    # 追跡されているファイルだけを写す（.git と submodule の中身は写さない）
    new_tmp_dir; REPO_TEMPLATE="$NEW_DIR/repo"
    mkdir "$REPO_TEMPLATE"
    if ! env -i PATH="$PATH" HOME="$TEST_HOME" git -C "$DOTPATH" ls-files -z > "$NEW_DIR/files"; then
        ng "追跡されているファイルの一覧を取得できません"
        exit 1
    fi
    while IFS= read -r -d '' file; do
        if [ -d "$DOTPATH/$file" ] && [ ! -L "$DOTPATH/$file" ]; then continue; fi
        if [ ! -e "$DOTPATH/$file" ] && [ ! -L "$DOTPATH/$file" ]; then continue; fi
        case "$file" in
            */*) dir="$REPO_TEMPLATE/${file%/*}" ;;
            *) dir="$REPO_TEMPLATE" ;;
        esac
        [ -d "$dir" ] || mkdir -p "$dir" || exit 1
        cp -pP "$DOTPATH/$file" "$REPO_TEMPLATE/$file" || exit 1
    done < "$NEW_DIR/files"
    if [ ! -f "$REPO_TEMPLATE/etc/init/init.sh" ]; then
        ng "リポジトリの写しを作れませんでした"
        exit 1
    fi
}

# new_sandbox [NAME]: 使い捨ての環境を新しく作る。NAME は環境を置くディレクトリの名前で、
# 空白を含めると、空白を含む TMPDIR と HOME での動作を確かめられる。
#   SB_HOME    HOME              SB_STUB   スタブ（PATH の先頭）
#   SB_REPO    リポジトリの写し  SB_BASE   基本のコマンドへのリンク（PATH の 2 番目）
#   SB_TMP     TMPDIR            SB_PREFIX Homebrew の疑似プレフィックス（はじめは空）
#   SB_LOG     スタブの記録      SB_STATE  スタブの状態（set_state、clear_state）
new_sandbox() {
    local cmd path
    new_tmp_dir; SB="$NEW_DIR/${1:-sandbox}"
    SB_HOME="$SB/home"; SB_REPO="$SB/repo"; SB_TMP="$SB/tmp"
    SB_STUB="$SB/stub"; SB_BASE="$SB/base"; SB_PREFIX="$SB/brew-prefix"
    SB_STATE="$SB/state"; SB_LOG="$SB/calls.log"
    mkdir "$SB" "$SB_HOME" "$SB_TMP" "$SB_STUB" "$SB_BASE" "$SB_PREFIX" "$SB_STATE" || exit 1
    cp -Rp "$REPO_TEMPLATE" "$SB_REPO" || exit 1
    : > "$SB_LOG"
    for cmd in $INIT_BASE_COMMANDS; do
        path="$(command -v "$cmd")" || path=""
        case "$path" in
            /*) ln -s "$path" "$SB_BASE/$cmd" ;;
            *) ng "テストの前提となるコマンドがありません: $cmd"; exit 1 ;;
        esac
    done
}

set_state() { printf '%s\n' "${2:-}" > "$SB_STATE/$1"; }
clear_state() { rm -f "${SB_STATE:?}/${1:?}"; }

# make_stub NAME [DIR]: 標準入力の内容を、呼び出しを記録するスタブにして DIR（既定は
# SB_STUB）に置く。中では bash の組み込みと、変数 SB_STATE、SB_PREFIX、SB_LOG だけを使う。
# 記録は 1 回の呼び出しで 1 行。タブ区切りで、次の 4 項目を書く。
#   コマンド名と引数 / HOMEBREW_NO_AUTO_UPDATE と HOMEBREW_NO_INSTALL_CLEANUP の値 /
#   スタブの場所 / 呼ばれたときの PATH
make_stub() {
    local dir="${2:-$SB_STUB}"
    {
        printf '#!/bin/bash\nSB_LOG=%q\nSB_STATE=%q\nSB_PREFIX=%q\n' "$SB_LOG" "$SB_STATE" "$SB_PREFIX"
        cat <<'STUB'
nl=$'\n'
args="$*"
record() {
    printf '%s\t%s\t%s\t%s\n' "${1//$nl/ }" \
        "${HOMEBREW_NO_AUTO_UPDATE:--} ${HOMEBREW_NO_INSTALL_CLEANUP:--}" "$0" "$PATH" >> "$SB_LOG"
}
has_state() { [ -e "$SB_STATE/$1" ]; }
record "${0##*/}${args:+ $args}"
STUB
        cat
    } > "$dir/$1"
    chmod +x "$dir/$1"
}

# forbid NAME...: 呼ばれてはならないコマンド。記録したうえで失敗する
forbid() {
    local cmd
    for cmd in "$@"; do
        echo "exit 1" | make_stub "$cmd"
    done
}

# remove_stub NAME...: スタブを外す（そのコマンドが無いマシンにする）
remove_stub() {
    local cmd
    for cmd in "$@"; do rm -f "${SB_STUB:?}/${cmd:?}"; done
}

# stub_uname SYSTEM MACHINE: OS を切り替える
stub_uname() {
    make_stub uname <<STUB
case "\${1:-}" in
    ""|-s) echo "$1" ;;
    -m) echo "$2" ;;
    *) exit 1 ;;
esac
STUB
}

# stub_brew [DIR]: 状態 bundle_ok があれば、Brewfile は充足している。
# bundle_fixable があれば、bundle install で充足する。shellenv_once があれば、
# brew shellenv は 1 回目だけ成功する。upgrade_fail があれば、brew upgrade が失敗する。
# brew list --versions zsh は、brew upgrade の前は状態 zsh_before、あとは zsh_after の内容を出力する。
# その状態が無ければ失敗する。
stub_brew() {
    make_stub brew "${1:-$SB_STUB}" <<'STUB'
case "${1:-} ${2:-}" in
    "shellenv ")
        if has_state shellenv_once; then
            if has_state shellenv_used; then exit 1; fi
            : > "$SB_STATE/shellenv_used"
        fi
        case "$0" in
            "$SB_PREFIX"/*) printf 'export PATH="%s/bin:$PATH"\n' "$SB_PREFIX" ;;
        esac
        ;;
    "bundle check") has_state bundle_ok || { echo "stub-package needs to be installed"; exit 1; } ;;
    "bundle install") has_state bundle_fixable || exit 1; : > "$SB_STATE/bundle_ok" ;;
    "services list") echo "sketchybar started" ;;
    "install git"|"install zsh") ;;
    "update ") if has_state update_fail; then exit 1; fi ;;
    "cleanup ")
        # 状態 cleanup_fail があれば、その内容の回数目の呼び出しだけが失敗する
        n=1
        if has_state cleanup_count; then n=$(($(< "$SB_STATE/cleanup_count") + 1)); fi
        echo "$n" > "$SB_STATE/cleanup_count"
        if has_state cleanup_fail && [ "$(< "$SB_STATE/cleanup_fail")" = "$n" ]; then exit 1; fi
        ;;
    "list --versions")
        when=before
        if has_state upgrade_called; then when=after; fi
        has_state "zsh_$when" || exit 1
        echo "$(< "$SB_STATE/zsh_$when")"
        ;;
    "upgrade ")
        : > "$SB_STATE/upgrade_called"
        if has_state upgrade_fail; then exit 1; fi
        ;;
    *) exit 1 ;;
esac
STUB
}

# stub_brew_in_prefix: 疑似プレフィックスに brew を置く（PATH には無い）
stub_brew_in_prefix() {
    mkdir -p "$SB_PREFIX/bin"
    stub_brew "$SB_PREFIX/bin"
}

# stub_sudo: 渡されたコマンドは実行しない。状態 sudo_fail があれば sudo -v が失敗する。
# 状態 sudo_fail_on があれば、その内容（正規表現）に引数が一致したときに失敗する。
# 状態 check_update_rc があれば、dnf check-update がその終了コードになる。
# tee への標準入力は、別の行に記録する
stub_sudo() {
    make_stub sudo <<'STUB'
case "${1:-}" in
    -v) if has_state sudo_fail; then exit 1; fi ;;
    tee) while IFS= read -r line; do record "sudo-stdin $line"; done ;;
esac
if has_state sudo_fail_on; then
    fail_on="$(< "$SB_STATE/sudo_fail_on")"
    if [[ "$*" =~ $fail_on ]]; then exit 1; fi
fi
if [ "${1:-} ${2:-}" = "dnf check-update" ] && has_state check_update_rc; then
    exit "$(< "$SB_STATE/check_update_rc")"
fi
exit 0
STUB
}

# stub_curl: ネットワークには出ない。-o で指定された場所に、URL に応じた内容を書く。
# 状態 curl_fail があれば失敗し、curl_empty があれば、何も書かずに成功する。Homebrew のインストーラは、疑似プレフィックスに
# brew のスタブを置くスクリプトである。署名付きの mise のインストーラは、~/.local/bin に mise の
# スタブを置くスクリプトである（署名は無く、検証の結果は stub_gpg が決める）。
stub_curl() {
    mkdir -p "$SB/installer"
    stub_brew "$SB/installer"
    stub_mise "$SB/installer"
    make_stub curl <<'STUB'
if has_state curl_fail; then exit 22; fi
out="" url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift ;;
        -*) ;;
        *) url="$1" ;;
    esac
    shift
done
if has_state curl_empty; then
    if [ -n "$out" ]; then : > "$out"; fi
    exit 0
fi
if [ -z "$out" ]; then exit 1; fi
case "$url" in
    */Homebrew/install/*)
        {
            printf 'record_to=%q\nprefix=%q\n' "$SB_LOG" "$SB_PREFIX"
            printf 'brew_stub=%q\n' "${SB_STATE%/state}/installer/brew"
            echo 'printf "installer NONINTERACTIVE=%s\t-\t%s\t%s\n" "${NONINTERACTIVE:-}" "$0" "$PATH" >> "$record_to"'
            echo 'mkdir -p "$prefix/bin" && cp "$brew_stub" "$prefix/bin/brew"'
        } > "$out"
        ;;
    https://mise.jdx.dev/install.sh.sig)
        {
            printf 'record_to=%q\nmise_stub=%q\n' "$SB_LOG" "${SB_STATE%/state}/installer/mise"
            echo 'given="$(awk "BEGIN { for (k in ENVIRON) if (k ~ /^MISE_/) printf \"%s=%s \", k, ENVIRON[k] }")"'
            echo 'printf "mise-installer %s\t-\t%s\t%s\n" "$given" "$0" "$PATH" >> "$record_to"'
            echo 'to="${MISE_INSTALL_PATH:-$HOME/.local/bin/mise}"'
            echo 'mkdir -p "${to%/*}" && cp "$mise_stub" "$to"'
        } > "$out"
        ;;
    https://cli.github.com/packages/*) echo "stub-key" > "$out" ;;
    *) exit 1 ;;
esac
STUB
}

# stub_gpg: 鍵の一覧（--show-keys）、取り込み（--import）、検証（--decrypt）だけに答える。
# 出力の形と終了コードは、実物に合わせる（本物の gpg での確認は verify_source_test.sh）。
#   状態 gpg_mise_fprs、gpg_gh_fprs  mise と GitHub CLI の鍵のファイルにある主鍵の指紋（空白で区切る）
#   状態 gpg_verify                  検証の結果。good（既定）、expired、unsigned、other
#   状態 gpg_interrupt               鍵を取り込む間に、呼び出し元のスクリプトを止める
# 実物と同じく、検証に失敗する場合も、中身を --output の場所に書く
stub_gpg() {
    set_state gpg_mise_fprs "24853EC9F655CE80B48E6C3A8B81C9D17413A06D"
    set_state gpg_gh_fprs "2C6106201985B60E6C7AC87323F3D4EA75716059 7F38BBB59D064DBCB3D84D725612B36462313325"
    set_state gpg_verify good
    make_stub gpg <<'STUB'
mode="" out="" file=""
record "gpg-home ${GNUPGHOME:-未設定}"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --show-keys|--import|--decrypt) mode="$1" ;;
        --output) out="$2"; shift ;;
        --status-fd) shift ;;
        -*) ;;
        *) file="$1" ;;
    esac
    shift
done
case "$mode" in
    --show-keys)
        case "$file" in
            */mise-release.asc) fprs="$(< "$SB_STATE/gpg_mise_fprs")" ;;
            *) fprs="$(< "$SB_STATE/gpg_gh_fprs")" ;;
        esac
        for fpr in $fprs; do
            echo "pub:-:4096:1:${fpr:24}:1704211734:::-:::scESC::::::23::0:"
            echo "fpr:::::::::$fpr:"
        done
        ;;
    --import) if has_state gpg_interrupt; then kill -TERM "$PPID"; fi ;;
    --decrypt)
        printf '%s\n' "$(< "$file")" > "$out"
        signer="$(< "$SB_STATE/gpg_mise_fprs")"
        result="$(< "$SB_STATE/gpg_verify")"
        good=GOODSIG
        case "$result" in
            unsigned) echo "[GNUPG:] PLAINTEXT 62 0 " >&3; exit 0 ;;
            expired) good=EXPKEYSIG ;;
            other) signer="0000000000000000000000000000000000000000" ;;
        esac
        echo "[GNUPG:] $good ${signer:24} stub" >&3
        echo "[GNUPG:] VALIDSIG $signer 2026-01-01 0 0 4 0 1 10 00 $signer" >&3
        ;;
    *) exit 2 ;;
esac
STUB
}

# stub_mise [DIR]: activate は何も出力しない。状態 activate_fail があれば activate が失敗し、
# activate_bad があれば、評価すると失敗する内容を出力する
stub_mise() {
    make_stub mise "${1:-$SB_STUB}" <<'STUB'
case "${1:-}" in
    install|where|which|list|upgrade) ;;
    activate)
        if has_state activate_fail; then exit 13; fi
        if has_state activate_bad; then echo "false"; fi
        ;;
    *) exit 1 ;;
esac
STUB
}

# stub_npm: 状態 ni があれば、@antfu/ni は導入済み。install すると状態が付く
stub_npm() {
    make_stub npm <<'STUB'
case "$*" in
    "ls -g --depth=0 @antfu/ni") has_state ni || exit 1 ;;
    "install -g @antfu/ni") : > "$SB_STATE/ni" ;;
    *) exit 1 ;;
esac
STUB
}

# Linux のパッケージの状態は、パッケージごとの状態で切り替える（set_pkg、unset_pkg）。
#   pkg_NAME        導入の状態。内容は dpkg の状態名で、installed なら導入済み。無ければ未導入
#   candidate_NAME  導入できる候補がある
#   query_fail      問い合わせ自体が失敗する（データベースを読めないなど）
set_pkg() { set_state "pkg_$1" "${2:-installed}"; }
unset_pkg() { clear_state "pkg_$1"; }

# 次の 3 つは、どのパッケージマネージャーのマシンにするかで選ぶ。更新と導入は sudo を通すため、
# apt-get、dnf、pacman が直接呼ばれるのは問い合わせだけで、それ以外は失敗する。
# 未導入と失敗の出力と終了コードは、実物に合わせる（10_install.sh の query_pkg を参照）。
# 状態 query_fail があれば、問い合わせが失敗する（query_fail_NAME なら NAME だけ）。dnf と pacman では、状態 query_error_NAME が
# あれば、NAME の問い合わせで error を出して成功し、query_warning があれば、warning も出す。
stub_apt() {
    forbid apt-get
    make_stub dpkg-query <<'STUB'
for pkg in "$@"; do :; done
if has_state query_fail || has_state "query_fail_$pkg"; then
    echo "dpkg-query: error: cannot read the database" >&2; exit 2
fi
if ! has_state "pkg_$pkg"; then echo "dpkg-query: no packages found matching $pkg" >&2; exit 1; fi
echo "$(< "$SB_STATE/pkg_$pkg")"
STUB
    make_stub apt-cache <<'STUB'
[ "${1:-}" = show ] && has_state "candidate_${2:-}" || exit 100
STUB
    make_stub dpkg <<'STUB'
[ "$*" = "--print-architecture" ] || exit 1
echo amd64
STUB
}

stub_dnf() {
    make_stub dnf <<'STUB'
[ "${1:-}" = info ] && has_state "candidate_${2:-}" || exit 1
STUB
    make_stub rpm <<'STUB'
[ "${1:-} ${2:-}" = "-q --whatprovides" ] || exit 1
if has_state query_fail || has_state "query_fail_$3"; then echo "error: cannot open Packages database in /var/lib/rpm" >&2; fi
if has_state query_warning; then echo "warning: stub" >&2; fi
if has_state "query_error_$3"; then echo "error: rpmdb: damaged header" >&2; fi
if has_state query_fail || ! has_state "pkg_$3"; then echo "no package provides $3"; exit 1; fi
echo "$3-1.0-1.x86_64"
STUB
}

stub_pacman() {
    make_stub pacman <<'STUB'
case "${1:-}" in
    -Qi)
        if has_state query_fail || has_state "query_fail_$2"; then echo "error: failed to initialize alpm library:" >&2; exit 1; fi
        if has_state query_warning; then echo "warning: database file for 'core' does not exist" >&2; fi
        if ! has_state "pkg_$2"; then echo "error: package '$2' was not found" >&2; exit 1; fi
        if has_state "query_error_$2"; then
            echo "error: could not open file /var/lib/pacman/local/$2-1.0-1/desc: No such file or directory" >&2
        fi
        printf 'Name            : %s\nVersion         : 1.0-1\nDescription     : None\n' "$2"
        ;;
    -Si) has_state "candidate_$2" || exit 1 ;;
    *) exit 1 ;;
esac
STUB
}

# stub_noop NAME...: 記録だけを行い、成功する
stub_noop() {
    local cmd
    for cmd in "$@"; do
        echo "exit 0" | make_stub "$cmd"
    done
}

# stub_login_shell PATH: OS に問い合わせたときのログインシェル。空なら問い合わせが失敗する
stub_login_shell() {
    set_state login_shell "$1"
    make_stub dscl <<'STUB'
shell="$(< "$SB_STATE/login_shell")"
[ -n "$shell" ] || exit 1
echo "UserShell: $shell"
STUB
    make_stub getent <<'STUB'
shell="$(< "$SB_STATE/login_shell")"
[ -n "$shell" ] || exit 2
echo "$2:x:1000:1000::/home/$2:$shell"
STUB
}

# sandbox_env [VAR=VALUE...] COMMAND ARGS...: 隔離した環境で COMMAND を実行する
sandbox_env() {
    env -i PATH="$SB_STUB:$SB_BASE" HOME="$SB_HOME" USER=stub-user SHELL=/bin/zsh \
        TMPDIR="$SB_TMP" DOTFILES_BREW_PREFIX="$SB_PREFIX" "$@" < /dev/null
}

# run_target TARGET [VAR=VALUE...]: リポジトリの写しで make TARGET を実行し、出力を OUT、
# 終了コードを RC に入れる。記録は、この実行の分だけになる。
OUT=""
RC=0
run_target() {
    local target="$1"; shift
    RC=0
    : > "$SB_LOG"
    OUT="$(sandbox_env "$@" "$REAL_MAKE" -s --no-print-directory -C "$SB_REPO" \
        HOME="$SB_HOME" "$target" 2>&1)" || RC=$?
    check_isolation
}

# check_isolation: 記録にあるスタブの場所と PATH が、すべて使い捨ての環境の中にある。
# 記録が 1 件も無い場合も、スタブを通っていないとみなして失敗にする
check_isolation() {
    local bad
    bad="$(SB="$SB/" awk -F '\t' '
        BEGIN { sb = ENVIRON["SB"] }
        function outside(path) { return index(path, sb) != 1 }
        NF != 4 { print "形式が違う記録: " $0; next }
        outside($3) { print "環境の外のコマンド: " $3 }
        {
            n = split($4, dirs, ":")
            for (i = 1; i <= n; i++) if (outside(dirs[i])) print "環境の外の PATH: " dirs[i]
        }
        END { if (NR == 0) print "記録が 1 件も無い" }
    ' "$SB_LOG" | env LC_ALL=C sort -u)" || bad="記録を確認できない"
    if [ -n "$bad" ]; then
        ng "隔離されていない: $bad"
        show_run
    fi
}

# calls: 記録のうち、コマンド名と引数だけを出力する
calls() { cut -f 1 "$SB_LOG"; }

# n_calls REGEX: 先頭から REGEX（拡張正規表現）に一致する呼び出しの件数
n_calls() { calls | grep -cE "^($1)" || true; }

show_run() {
    {
        echo "    --- 出力（終了コード ${RC}）"
        printf '%s\n' "$OUT" | sed 's/^/    /'
        echo "    --- 記録（uname を除く）"
        calls | grep -v '^uname' | sed 's/^/    /' || true
    } >&2
}

expect_success() {
    if [ "$RC" -eq 0 ]; then ok "終了コード 0"; else ng "終了コードが 0 ではない: $RC"; show_run; fi
}

expect_failure() {
    if [ "$RC" -ne 0 ]; then ok "終了コードが 0 以外"; else ng "終了コードが 0"; show_run; fi
}

# expect_calls N REGEX [LABEL]: 呼び出しがちょうど N 回ある
expect_calls() {
    local n
    n="$(n_calls "$2")"
    if [ "$n" -eq "$1" ]; then
        ok "${3:-$2}: $1 回"
    else
        ng "${3:-$2}: $1 回のはずが $n 回"
        show_run
    fi
}

# expect_called REGEX / expect_not_called REGEX...
expect_called() {
    if [ "$(n_calls "$1")" -gt 0 ]; then ok "呼ばれる: $1"; else ng "呼ばれていない: $1"; show_run; fi
}

expect_not_called() {
    local pattern
    for pattern in "$@"; do
        if [ "$(n_calls "$pattern")" -eq 0 ]; then
            ok "呼ばれない: $pattern"
        else
            ng "呼ばれた: $(calls | grep -E "^($pattern)" | sort -u | tr '\n' ',')"
            show_run
        fi
    done
}

# expect_output TEXT / expect_no_output TEXT: 出力に TEXT（固定の文字列）がある / 無い
expect_output() {
    if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then
        ok "出力にある: $1"
    else
        ng "出力に無い: $1"; show_run
    fi
}

expect_no_output() {
    if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then
        ng "出力にある: $1"; show_run
    else
        ok "出力に無い: $1"
    fi
}

# snapshot DIR: DIR の一覧を、内容まで含めて出力する。はじめに、種類と権限、パス
# （リンクなら「-> リンク先」）。続けて、通常のファイルのチェックサムとパス。
# stat の書式は BSD と GNU で違うため、両方で同じ形になる ls -ld の 1 列目を使う
# （拡張属性の有無を表す 11 文字目以降は比べない）。時刻は比べない。
snapshot() {
    (
        unset CDPATH
        cd "$1" || exit 1
        find . -exec ls -ldn {} + | awk '{
            mode = substr($1, 1, 10)
            for (i = 1; i <= 8; i++) sub(/^[^ ]+ +/, "")
            print mode " " $0
        }' | env LC_ALL=C sort
        find . -type f -exec cksum {} + | env LC_ALL=C sort
    )
}

# expect_unchanged LABEL BEFORE DIR: DIR の一覧が BEFORE（snapshot の出力）と同じ
expect_unchanged() {
    local after
    after="$(snapshot "$3")" || after=""
    if [ -n "$2" ] && [ "$2" = "$after" ]; then
        ok "変わらない: $1"
    else
        ng "変わった: $1"
        diff <(printf '%s\n' "$2") <(printf '%s\n' "$after") | sed -n '1,20s/^/    /p' >&2 || true
        show_run
    fi
}
