#!/bin/bash

# etc/test/run_integration.sh（統合テストの入口）と、etc/test/integration/ の中のスクリプトのテスト。
# 本物の podman と、make init は実行しない。統合テストの本体（run.sh）は、関数を読み込んで、
# スタブと一時ディレクトリで確かめる。ネットワークは使わない。
# 設計: docs/design/03c-integration-tests.md 3.4、3.7 〜 3.9 節
#
# 関数の多くは、check の引数として呼ばれる。スタブの中身は、展開せずに書く。run.sh を読み込んで
# 使う変数もある。どれも ShellCheck には使われる場所が見えない。
# in_run は、変数の変更を外に残さないよう、わざとサブシェルの中で行う（SC2030、SC2031）
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2329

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

ENTRY="$DOTPATH/etc/test/run_integration.sh"

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
cleanup_integration_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_integration_test EXIT

# 利用者の HOME と Git の設定から切り離す。Git の環境変数は、名前を列挙せずにすべて消す
unset "${!GIT_@}" "${!XDG_@}"
export HOME="$TEST_HOME/home"
mkdir "$HOME"
# run_entry のスタブを変える変数も、外から引き継がない。STORE は、スタブが中のファイルを消す
unset INFO_RC BUILD_RC RUN_RC KILL RUN_OUT BUILD_OUT IMAGES LS_RC IN_USE STORE RUN_SLEEP RM_SLEEP \
    CLOCK_OFFSET CLOCK_TOOK CLOCK_OUT CLOCK_RC HOST_CLOCK_FAIL
# 環境に残ると、大きな出力を代入したあとに、ほかのコマンドを起動できなくなる
unset OUT
export GIT_CONFIG_GLOBAL="$HOME/gitconfig" GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"

# 入口が使う一時ディレクトリ。残ったものを、この中身で確かめる
ENTRY_TMP="$TEST_HOME/entry tmp"
mkdir "$ENTRY_TMP"

RC=0
OUT=""
REPO=""

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }
check() {
    local name="$1"; shift
    if "$@"; then ok "$name"; else ng "$name"; printf '%s\n' "$OUT" | e_indent; fi
}
not() { ! "$@"; }
g() { git -C "$REPO" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

# --- 入口 -----------------------------------------------------------------------

# 入口が排他に使うディレクトリ。本物の /tmp のものを使わないよう、写しの中で書き換える
LOCK_DIR="$TEST_HOME/lock dir"

# new_repo: 入口を実行できる、小さなリポジトリを作って REPO に入れる
new_repo() {
    local dir
    new_tmp_dir; REPO="$NEW_DIR/re po"
    mkdir "$REPO" || exit 1
    make_fixture "$REPO" || exit 1
    while IFS= read -r dir; do : > "$dir/keep"; done < <(find "$REPO" -type d -empty)
    mkdir -p "$REPO/etc/test/integration" || exit 1
    cp "$DOTPATH/etc/test/container_context.sh" "$REPO/etc/test/" || exit 1
    sed "s|^LOCK_DIR=.*|LOCK_DIR='$LOCK_DIR'|" "$ENTRY" > "$REPO/etc/test/run_integration.sh" || exit 1
    echo 'FROM scratch' > "$REPO/etc/test/integration/Containerfile"
    printf '*.env\n.gitconfig\n' > "$REPO/.dockerignore"
    git init -q "$REPO" || exit 1
    g add -A || exit 1
    g commit -q -m 'first commit' || exit 1
}

# run_entry [ARGS...]: podman をスタブに替えて、REPO の入口を実行する。
# スタブは、引数を 1 行 1 件で PODMAN_LOG に、build の対象の一覧を PODMAN_LOG.tree に書く。
# INFO_RC、BUILD_RC、RUN_RC は終了コード、BUILD_OUT と RUN_OUT は podman build と run の出力、
# KILL は途中で TERM を送る。IMAGES は残っているイメージの一覧（podman image ls の出力）、LS_RC は
# その終了コード、IN_USE は使われていて消せないイメージの名前。
# STORE があれば、イメージの一覧をそのディレクトリに持ち、build で足し、image rm で消す。
# そのとき、build と image rm の順序を STORE.log に書く。RUN_SLEEP は podman run に、RM_SLEEP は
# podman image rm にかける秒数。
# 時計を読む podman run（最後の引数が +%s）は、本体の podman run と分けて、clock として記録する。
# ホストの date もスタブにして、実行にかかる時間で結果が変わらないようにする。CLOCK_OFFSET は、
# 呼び出しの前のホストの時刻から見た、コンテナの時刻のずれ（秒）、CLOCK_TOOK は、呼び出しの前と後の
# ホストの時刻の差、CLOCK_RC と CLOCK_OUT は、時計を読む podman run の終了コードと、時刻の代わりの出力。
# HOST_CLOCK_FAIL が before なら呼び出しの前の、after なら後のホストの date が、時刻を出力してから終了コード 1 を返す
export PODMAN_LOG="" PID_FILE="" RUN_FILE=""
HOLD=""  # 入口と podman run の番号を書くファイルの、名前の初めの部分
BG=""    # 裏の実行の結果と、STORE を置くディレクトリ（IN-09）
# own_store: STORE が、このテストが作った BG の下の store である。スタブが中のファイルを消すので、確かめる
own_store() {
    [ -n "$BG" ] && [ "$STORE" = "$BG/store" ] && printf '%s' "$TMP_DIRS" | grep -qxF -- "$BG" &&
        [ -d "$STORE" ] && [ ! -L "$STORE" ]
}
PASSED_LINE="統合テストの結果: 成功"
run_entry() {
    local stub
    if [ -n "${STORE:-}" ] && ! own_store; then
        echo "STORE が、このテストの作ったディレクトリではありません: $STORE" >&2
        exit 1
    fi
    rm -rf "$ENTRY_TMP"; mkdir "$ENTRY_TMP"
    new_tmp_dir; PODMAN_LOG="$NEW_DIR/log"; PID_FILE="$NEW_DIR/pid"; stub="$NEW_DIR/bin"
    RUN_FILE="$NEW_DIR/run"
    if [ -n "$HOLD" ]; then PID_FILE="$HOLD.pid"; RUN_FILE="$HOLD.run"; fi
    : > "$PODMAN_LOG"
    mkdir "$stub"
    cat > "$stub/podman" <<'END'
#!/bin/bash
name="$1"
if [ "$1" = run ] && [ "${!#}" = +%s ]; then name=clock; fi
printf '%s\n' "== $name" "$@" >> "$PODMAN_LOG"
case "$name" in
    clock)
        # 開いていない 9 番を試したときのエラーは、外側で捨てる
        if { : >&9; } 2> /dev/null; then echo '== clock has lock' >> "$PODMAN_LOG"; fi
        : > "$PODMAN_LOG.clock" # date のスタブに、呼び出しのあとであることを伝える
        echo "podman clock warning" >&2
        if [ -n "${CLOCK_OUT+x}" ]; then printf '%s\n' "$CLOCK_OUT"; else echo "$((1800000000 + ${CLOCK_OFFSET:-0}))"; fi
        exit "${CLOCK_RC:-0}"
        ;;
    info) exit "${INFO_RC:-0}" ;;
    build)
        for dir in "$@"; do :; done
        find "$dir" > "$PODMAN_LOG.tree"
        printf '%s\n' "${BUILD_OUT:-build output}"
        if [ -n "${STORE:-}" ]; then
            echo build >> "$STORE.log"
            while [ "$1" != -t ]; do shift; done
            : > "$STORE/${2##*:}"
        fi
        if [ -n "${KILL:-}" ]; then
            kill -TERM "$(cat "$PID_FILE")"
            sleep 1
            [ ! -d "$dir/etc" ] || echo '== context kept' >> "$PODMAN_LOG"
        fi
        exit "${BUILD_RC:-0}"
        ;;
    run)
        echo "$$" > "$RUN_FILE"
        if [ -n "${STORE:-}" ] && [ ! -e "$STORE/${!##*:}" ]; then echo "no such image" >&2; exit 125; fi
        for ((i = 0; i < ${RUN_SLEEP:-0}; i++)); do sleep 1; done
        printf '%s\n' "$RUN_OUT"
        echo "container stderr" >&2
        exit "${RUN_RC:-0}"
        ;;
    image)
        case "$2" in
            ls)
                if [ -n "${STORE:-}" ]; then
                    ls "$STORE" | sed 's|^|localhost/dotfiles-integration:|'
                    sleep 1 # 一覧を取ってから消すまでに、ほかの実行が割り込めるようにする
                    exit 0
                fi
                printf '%s\n' "${IMAGES:-}"
                exit "${LS_RC:-0}"
                ;;
            rm)
                for name in "$@"; do :; done
                if [ "$name" = "${IN_USE:-}" ]; then echo "podman rm error" >&2; exit 2; fi
                if [ -n "${STORE:-}" ]; then
                    echo "rm start" >> "$STORE.log"
                    for ((i = 0; i < ${RM_SLEEP:-0}; i++)); do sleep 1; done
                    rm "$STORE/${name##*:}" || exit 1
                    echo "rm end" >> "$STORE.log"
                fi
                echo "podman rm output"
                ;;
        esac
        ;;
esac
END
    cat > "$stub/date" <<'END'
#!/bin/bash
[ "$*" = "-u +%s" ] || { echo "unexpected: date $*" >&2; exit 99; }
if [ -e "$PODMAN_LOG.clock" ]; then when=after; echo "$((1800000000 + ${CLOCK_TOOK:-0}))"; else when=before; echo 1800000000; fi
[ "$when" != "${HOST_CLOCK_FAIL:-}" ]
END
    chmod 0755 "$stub/podman" "$stub/date"
    RC=0
    OUT="$(PATH="$stub:$PATH" TMPDIR="$ENTRY_TMP" RUN_OUT="${RUN_OUT-$PASSED_LINE}" BUILD_OUT="${BUILD_OUT:-}" \
        INFO_RC="${INFO_RC:-}" BUILD_RC="${BUILD_RC:-}" RUN_RC="${RUN_RC:-}" KILL="${KILL:-}" \
        IMAGES="${IMAGES:-}" LS_RC="${LS_RC:-}" IN_USE="${IN_USE:-}" STORE="${STORE:-}" RUN_SLEEP="${RUN_SLEEP:-}" \
        RM_SLEEP="${RM_SLEEP:-}" CLOCK_OFFSET="${CLOCK_OFFSET:-}" CLOCK_TOOK="${CLOCK_TOOK:-}" CLOCK_RC="${CLOCK_RC:-}" \
        HOST_CLOCK_FAIL="${HOST_CLOCK_FAIL:-}" \
        bash -c 'echo "$$" > "$PID_FILE"; exec bash "$@"' _ "$REPO/etc/test/run_integration.sh" ${1+"$@"} 2>&1)" || RC=$?
}
# args_of NAME: podman NAME に渡された引数。called NAME: podman NAME が呼ばれた
args_of() { awk -v name="== $1" '/^== / { on = ($0 == name); next } on' "$PODMAN_LOG"; }
called() { grep -qxF "== $1" "$PODMAN_LOG"; }
has_arg() { args_of "$1" | grep -qxF -- "$2"; }
no_context() { [ -z "$(find "$ENTRY_TMP" -name 'dotfiles-context.*')" ]; }
saved_log() { cat "$ENTRY_TMP"/dotfiles-integration.*/integration.log; }

# forbidden_arg ARG: コンテナに、ホストの環境変数、ファイル、権限を渡す引数なら 0。
# 1 文字の指定は、-it のようにまとめて書けるので、まとまりの中の e と v も調べる
forbidden_arg() {
    case "$1" in
        --env|--env=*|--env-*|--volume|--volume=*|--volumes-from*|--mount|--mount=*) return 0 ;;
        --privileged*|--device*|--secret*|--ssh*|--http-proxy|--http-proxy=true) return 0 ;;
        --build-arg|--build-arg=*|--build-arg-file*) return 0 ;;
        --*) return 1 ;;
        -*[ev]*) return 0 ;;
    esac
    return 1
}

in01() {
    e_header "IN-01: 禁止した引数を見分けられる（このテスト自身の確認）"
    local arg
    for arg in -e -eFOO=1 -ite --env --env=FOO=1 --env-file --env-file=x --env-host --env-host=true \
        -v -v/a:/b --volume --volume=/a:/b --mount --mount=type=bind --privileged --privileged=true \
        --build-arg --build-arg=GITHUB_TOKEN=1 --http-proxy --http-proxy=true --secret=id=x; do
        check "禁止: $arg" forbidden_arg "$arg"
    done
    for arg in --rm --http-proxy=false -f -t --name dotfiles-integration /tmp/dev/vol; do
        check "許可: $arg" not forbidden_arg "$arg"
    done
}

in02() {
    e_header "IN-02: コミット済みの内容だけでビルドし、実行する"
    local dir arg name bad
    new_repo
    echo memo > "$REPO/memo"
    export GITHUB_TOKEN=dummy-token-value HTTPS_PROXY=http://user:dummy-proxy-value@proxy.invalid
    run_entry
    unset GITHUB_TOKEN HTTPS_PROXY
    check "成功する" [ "$RC" -eq 0 ]
    dir="$(args_of build | tail -n 1)"
    case "$dir" in
        "$ENTRY_TMP"/*) ok "ビルドの対象が一時ディレクトリの中にある" ;;
        *) ng "ビルドの対象が一時ディレクトリの中にない: $dir" ;;
    esac
    check "定義ファイルも、その中のものを使う" has_arg build "$dir/etc/test/integration/Containerfile"
    check "作業ディレクトリを渡していない" not grep -qF "$REPO" "$PODMAN_LOG"
    check "claude/ai.env がある" grep -qxF "$dir/claude/ai.env" "$PODMAN_LOG.tree"
    check ".gitconfig がある" grep -qxF "$dir/.gitconfig" "$PODMAN_LOG.tree"
    check "追跡していないファイルが無い" not grep -qF memo "$PODMAN_LOG.tree"
    check "未コミットの変更を警告する" contains "$OUT" "1 件"
    for name in build run; do
        check "podman $name を呼ぶ" called "$name"
        check "podman $name に --http-proxy=false を渡す" has_arg "$name" --http-proxy=false
        bad=""
        while IFS= read -r arg; do
            if forbidden_arg "$arg"; then bad="$bad $arg"; fi
        done < <(args_of "$name")
        check "podman $name に、禁止した引数が無い:$bad" [ -z "$bad" ]
    done
    check "podman run は、終わったコンテナを消す" has_arg run --rm
    check "podman run は、イメージが無くても取得しない" has_arg run --pull=never
    name="localhost/dotfiles-integration:$(g rev-parse HEAD)"
    check "イメージの名前に、コミットのハッシュを含める" has_arg build "$name"
    check "作ったイメージを実行する" [ "$(args_of run | tail -n 1)" = "$name" ]
    for name in dummy-token-value dummy-proxy-value GITHUB_TOKEN; do
        check "引数に、ホストの環境変数が無い（${name}）" not grep -qF "$name" "$PODMAN_LOG"
        check "出力に、ホストの環境変数が無い（${name}）" not contains "$OUT" "$name"
    done
    check "Podman machine を操作しない" not called machine
    check "ビルドのための一時ディレクトリが残らない" no_context
}

in03() {
    e_header "IN-03: 出力を、画面とファイルの両方に出す"
    new_repo
    RUN_OUT="container output
$PASSED_LINE" run_entry
    local commit log
    commit="$(g rev-parse HEAD)"
    check "成功する" [ "$RC" -eq 0 ]
    log="$(saved_log)"
    local text
    for text in "build output" "container output" "container stderr" "$commit"; do
        check "画面に出る: $text" contains "$OUT" "$text"
        check "ファイルに残る: $text" contains "$log" "$text"
    done
    check "ファイルの場所を最後に出す" contains "$(printf '%s\n' "$OUT" | tail -n 2)" "/integration.log"
    check "ファイルは本人だけが読める" [ -z "$(find "$ENTRY_TMP" -name 'dotfiles-integration.*' -perm -0044)" ]
}

in04() {
    e_header "IN-04: 失敗を成功にしない"
    new_repo
    RUN_RC=7 RUN_OUT="container failed" run_entry
    check "コンテナの終了コードで終わる" [ "$RC" -eq 7 ]
    check "失敗と伝える" contains "$OUT" "統合テストは失敗しました"
    check "出力のファイルが残る" contains "$(saved_log)" "container failed"
    check "ビルドのための一時ディレクトリが残らない" no_context

    BUILD_RC=9 run_entry
    check "ビルドの終了コードで終わる" [ "$RC" -eq 9 ]
    check "ビルドの失敗と伝える" contains "$OUT" "イメージを作れませんでした"
    check "ビルドが失敗したら、実行しない" not called run
    check "ビルドのための一時ディレクトリが残らない" no_context

    RUN_OUT="nothing was checked" run_entry
    check "成功の行が無ければ、終了コードが 0 でも失敗にする" [ "$RC" -eq 1 ]
    BUILD_OUT="$PASSED_LINE" RUN_OUT="early exit" run_entry
    check "ビルドの出力にある成功の行を、結果と取り違えない" [ "$RC" -eq 1 ]
    check "成功したと伝えない" not contains "$OUT" "統合テストは成功しました"
    RUN_OUT="$PASSED_LINE
統合テストの結果: 失敗" run_entry
    check "最後の結果の行で判定する" [ "$RC" -eq 1 ]

    e_header "IN-04: 準備が失敗したらビルドしない"
    echo '.zshrc export-ignore' > "$REPO/.git/info/attributes"
    run_entry
    check "失敗する" [ "$RC" -eq 1 ]
    check "podman build を呼ばない" not called build
    check "podman run を呼ばない" not called run
    check "何も残らない" [ -z "$(ls -A "$ENTRY_TMP")" ]
    rm "$REPO/.git/info/attributes"

    e_header "IN-04: 定義ファイルが無ければビルドしない"
    g rm -q etc/test/integration/Containerfile
    g commit -q -m removed
    run_entry
    check "失敗する" [ "$RC" -eq 1 ]
    check "podman build を呼ばない" not called build
    check "何も残らない" [ -z "$(ls -A "$ENTRY_TMP")" ]
}

in05() {
    e_header "IN-05: 途中で TERM を受けたとき"
    new_repo
    KILL=1 run_entry
    check "143 で終わる" [ "$RC" -eq 143 ]
    check "podman run を呼ばない" not called run
    check "ビルドが終わるまで、対象を消さない" called 'context kept'
    check "ビルドのための一時ディレクトリが残らない" no_context
}

in06() {
    e_header "IN-06: podman が無いか、動いていないとき"
    local name
    new_repo
    # podman 以外の、必要なコマンドだけを置く。mktemp と git は、呼ばれたら記録する
    new_tmp_dir; PODMAN_LOG="$NEW_DIR/log"; : > "$PODMAN_LOG"
    for name in bash dirname uname; do ln -s "$(command -v "$name")" "$NEW_DIR/$name"; done
    for name in git mktemp; do
        printf '#!%s\necho %s >> %q\nexit 1\n' "$(command -v bash)" "$name" "$PODMAN_LOG" > "$NEW_DIR/$name"
        chmod 0755 "$NEW_DIR/$name"
    done
    RC=0
    OUT="$(PATH="$NEW_DIR" "$BASH" "$REPO/etc/test/run_integration.sh" 2>&1)" || RC=$?
    check "終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "理由が出る" contains "$OUT" "podman がありません"
    check "git も mktemp も呼ばない" [ ! -s "$PODMAN_LOG" ]

    INFO_RC=125 run_entry
    check "podman info が失敗したら、終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "理由が出る" contains "$OUT" "podman を使えません"
    check "ビルドしない" not called build
    check "Podman machine を操作しない" not called machine
    check "何も残らない" [ -z "$(ls -A "$ENTRY_TMP")" ]

    run_entry fedora
    check "引数を受け付けない" [ "$RC" -eq 1 ]
    check "podman を呼ばない" [ ! -s "$PODMAN_LOG" ]
}

in07() {
    e_header "IN-07: make test-integration が、入口を呼ぶ"
    new_repo
    echo 'echo "entry:$#"' > "$REPO/etc/test/run_integration.sh"
    OUT="$(run_make "$REPO" "$HOME" test-integration 2>&1)"
    check "引数なしで呼ぶ" [ "$OUT" = "entry:0" ]
    : > "$REPO/test-integration"
    OUT="$(run_make "$REPO" "$HOME" test-integration 2>&1)"
    check "同じ名前のファイルがあっても呼ぶ" [ "$OUT" = "entry:0" ]
    echo 'exit 3' > "$REPO/etc/test/run_integration.sh"
    RC=0
    OUT="$(run_make "$REPO" "$HOME" test-integration 2>&1)" || RC=$?
    check "失敗が、make の失敗になる" [ "$RC" -ne 0 ]
    OUT="$(run_make "$REPO" "$HOME" help 2>&1)"
    check "help に出る" contains "$OUT" "make test-integration"
}

# removed: podman image rm で消そうとしたイメージの名前を、1 行に 1 件ずつ出力する
removed() { args_of image | awk '$0 == "rm" { getline; print }'; }
in08() {
    e_header "IN-08: 前の実行のイメージだけを片付ける"
    local base="localhost/dotfiles-integration" now old
    new_repo
    now="$base:$(g rev-parse HEAD)"
    old="$base:0123456789012345678901234567890123456789"
    local images="$now
$base:latest
$old
docker.io/library/ubuntu:24.04
localhost/dotfiles-integration-other:latest
localhost/dotfiles:latest
example.com/localhost/dotfiles-integration:latest
$base:<none>
<none>:<none>"
    local want="$base:latest
$old"
    IMAGES="$images" run_entry
    check "成功する" [ "$RC" -eq 0 ]
    check "この名前の、今回でないタグだけを消す" [ "$(removed)" = "$want" ]
    check "名前とタグの形で一覧を取る" [ "$(args_of image | awk '$0 == "--format" { getline; print }')" = "{{.Repository}}:{{.Tag}}" ]
    check "消したことを伝える" contains "$OUT" "$old"
    check "確かめが済んでから片付ける" [ "$(awk '/^== / { print $2 }' "$PODMAN_LOG" | uniq | tr '\n' ' ')" = "info build clock run image " ]
    check "強制しない" not grep -qE '^(--force.*|-[a-z]*f[a-z]*|--all|-a)$' <(args_of image)
    check "まとめて消すコマンドを使わない" not grep -qxE 'prune|system' "$PODMAN_LOG"
    check "podman の出力をそのまま出さない" not contains "$OUT" "podman rm output"
    check "ファイルの場所を最後に出す" contains "$(printf '%s\n' "$OUT" | tail -n 2)" "/integration.log"

    IMAGES="$images" IN_USE="$base:latest" run_entry
    check "消せないイメージがあっても、成功のまま" [ "$RC" -eq 0 ]
    check "成功したと伝える" contains "$OUT" "統合テストは成功しました"
    check "残りの片付けを続ける" [ "$(removed)" = "$want" ]
    check "消せなかったことを、1 行で伝える" [ "$(printf '%s\n' "$OUT" | grep -c "消せませんでした.*$base:latest")" -eq 1 ]
    check "podman のエラーをそのまま出さない" not contains "$OUT" "podman rm error"

    IMAGES="$images" LS_RC=1 run_entry
    check "一覧を取れなくても、成功のまま" [ "$RC" -eq 0 ]
    check "一覧を取れなければ、何も消さない" [ -z "$(removed)" ]
    check "調べられなかったことを伝える" contains "$OUT" "調べられませんでした"

    IMAGES="$images" RUN_RC=7 run_entry
    check "統合テストが失敗しても、終了コードを変えない" [ "$RC" -eq 7 ]
    check "失敗しても、片付ける" [ "$(removed)" = "$want" ]
    IMAGES="$images" RUN_OUT="early exit" run_entry
    check "成功の行が無い失敗を、成功にしない" [ "$RC" -eq 1 ]
    IMAGES="$images" BUILD_RC=9 run_entry
    check "ビルドが失敗したら、片付けない" not called image
    IMAGES="$now" run_entry
    check "今回のイメージしか無ければ、何も消さない" [ -z "$(removed)" ]
}

# background_entry NAME: 裏で入口を実行する。結果を $BG/NAME.rc、.out、.built に、入口の番号を .pid に、
# podman run の番号を .run に残す
background_entry() {
    ENTRY_TMP="$BG/$1.tmp" HOLD="$BG/$1"
    run_entry
    if called build; then : > "$BG/$1.built"; fi
    printf '%s\n' "$OUT" > "$BG/$1.out"
    echo "$RC" > "$BG/$1.rc"
}
# wait_for CMD...: CMD が成功するまで、10 秒まで待つ
wait_for() {
    local i
    for i in $(seq 100); do ! "$@" 2>/dev/null || return 0; sleep 0.1; done
    echo "待ちきれませんでした（$i 回）: $*" >&2
    return 1
}
in09() {
    e_header "IN-09: 同時に実行しても、イメージが 1 つ残る"
    local first store holder pid job target STORE="" RUN_SLEEP=""
    new_tmp_dir; BG="$NEW_DIR"; store="$BG/store"; mkdir "$store"
    new_repo; first="$REPO"
    new_repo
    g commit -q --allow-empty -m 'second commit'
    STORE="$store"; RUN_SLEEP=1
    (REPO="$first"; background_entry a) &
    (background_entry b) &
    wait
    check "どちらも成功する" [ "$(cat "$BG/a.rc" "$BG/b.rc" | tr '\n' ' ')" = "0 0 " ]
    OUT="$(cat "$BG/a.out" "$BG/b.out"; ls "$store")"
    check "イメージが、ちょうど 1 つ残る" [ "$(ls "$store" | grep -c .)" -eq 1 ]
    check "待つほうは、待っていることを 1 度だけ伝える" [ "$(printf '%s\n' "$OUT" | grep -c '終わるのを待ちます')" -eq 1 ]
    STORE=""; RUN_SLEEP=""

    e_header "IN-09: 実行中のものがあれば、ビルドを始めずに待つ"
    (RUN_SLEEP=30; background_entry c) &
    job=$!
    check "先の実行が、コンテナを始める" wait_for test -s "$BG/c.run"
    holder="$(cat "$BG/c.pid")"
    (background_entry d) &
    pid=$!
    sleep 3
    kill -TERM "$(cat "$BG/d.pid")"
    wait "$pid" || :
    OUT="$(cat "$BG/d.out")"
    check "待っているあいだに TERM を受けたら、143 で終わる" [ "$(cat "$BG/d.rc")" = 143 ]
    check "待っていることを伝える" contains "$OUT" "終わるのを待ちます"
    check "ビルドを始めていない" is_absent "$BG/d.built"
    check "一時ディレクトリが残らない" [ -z "$(ls -A "$BG/d.tmp")" ]

    e_header "IN-09: 強制終了しても、次の実行を妨げない"
    kill -KILL "$holder"
    # 残った podman（のスタブ）が、排他を持ち続けない
    check "podman は、まだ動いている" kill -0 "$(cat "$BG/c.run")"
    run_entry
    check "次の実行が成功する" [ "$RC" -eq 0 ]
    check "待たずに始まる" not contains "$OUT" "待ちます"
    kill -KILL "$(cat "$BG/c.run")"
    wait "$job" || :

    e_header "IN-09: 片付けの途中で強制終了しても、片付けが終わるまで次の実行を始めない"
    STORE="$store"
    rm "$store"/*; : > "$store/old"; : > "$STORE.log"
    (RM_SLEEP=5; background_entry e) &
    job=$!
    check "先の実行が、片付けを始める" wait_for grep -qx 'rm start' "$STORE.log"
    kill -KILL "$(cat "$BG/e.pid")"
    background_entry f
    wait "$job" || :
    check "次の実行は、待ってから成功する" [ "$RC" -eq 0 ]
    check "待っていることを伝える" contains "$OUT" "終わるのを待ちます"
    OUT="$(cat "$STORE.log")"
    check "先の片付けが終わってから、ビルドを始める" [ "$(head -n 4 "$STORE.log" | tr '\n' ',')" = "build,rm start,rm end,build," ]
    STORE=""

    e_header "IN-09: 排他のためのディレクトリを、信用できなければ止まる"
    rm -r "$LOCK_DIR"
    new_tmp_dir; target="$NEW_DIR"; ln -s "$target" "$LOCK_DIR"
    run_entry
    check "リンクなら、失敗する" [ "$RC" -eq 1 ]
    check "ビルドしない" not called build
    check "理由が出る" contains "$OUT" "排他"
    check "リンクの先に、何も作らない" [ -z "$(ls -A "$target")" ]
    rm "$LOCK_DIR"
    run_entry
    check "無ければ、本人だけが使えるものを作る" [ -n "$(find "$LOCK_DIR" -prune -type d -perm 0700)" ]
}

in10() {
    e_header "IN-10: 呼び出し元の環境変数で、テストの外のファイルを変えない"
    local outer
    # 失敗しても被害が無いよう、使い捨てのディレクトリを指す
    new_tmp_dir; outer="$NEW_DIR/outer"; mkdir "$outer"; echo placeholder > "$outer/test-marker"
    RC=0
    OUT="$(STORE="$outer" bash "$DOTPATH/etc/test/run_integration_test.sh" in02 2>&1)" || RC=$?
    check "STORE が渡されても、成功する" [ "$RC" -eq 0 ]
    check "目印が変わらず、ファイルが増えない" [ "$(ls -A "$outer"):$(cat "$outer/test-marker")" = "test-marker:placeholder" ]
    check "隣にも、ファイルを作らない" [ "$(ls -A "$NEW_DIR")" = outer ]
    RC=0
    OUT="$(INFO_RC=9 BUILD_RC=9 RUN_RC=9 KILL=1 RUN_OUT=x BUILD_OUT=x IMAGES=x LS_RC=9 IN_USE=x RUN_SLEEP=9 RM_SLEEP=9 \
        CLOCK_OFFSET=999 CLOCK_TOOK=999 CLOCK_OUT=x CLOCK_RC=9 HOST_CLOCK_FAIL=before \
        bash "$DOTPATH/etc/test/run_integration_test.sh" in02 2>&1)" || RC=$?
    check "スタブを変えるほかの変数が渡されても、成功する" [ "$RC" -eq 0 ]
    # 環境にあった変数は、代入しても環境に残る。RS-05 の大きな出力が残ると、次のコマンドを起動できない
    RC=0
    OUT="$(OUT=x bash "$DOTPATH/etc/test/run_integration_test.sh" rs05 in02 2>&1)" || RC=$?
    check "OUT が渡されても、成功する" [ "$RC" -eq 0 ]

    new_repo
    RC=0
    OUT="$( (STORE="$outer"; run_entry) 2>&1)" || RC=$?
    check "テストが作っていないディレクトリを STORE にしたら、止まる" [ "$RC" -eq 1 ]
    check "理由が出る" contains "$OUT" "STORE"
    check "止まったときも、目印が変わらない" [ "$(ls -A "$outer"):$(cat "$outer/test-marker")" = "test-marker:placeholder" ]
}

# stops_for_clock NAME DIRECTION SIZE...: 直前の実行が、時計のずれで正しく止まった。
# SIZE は、表示されるずれの大きさ（秒と、読みやすい形）
stops_for_clock() {
    local name="$1" text log
    shift
    log="$(saved_log)"
    check "${name}: 終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "${name}: 統合テストを実行しない" not called run
    for text in "時計がずれている" "$@" "podman machine stop" "podman machine start" \
        "docs/troubleshooting.md の「統合テストが時計のずれで止まったとき」"; do
        check "${name}: 画面に出る: $text" contains "$OUT" "$text"
        [ "$text" = "時計がずれている" ] || check "${name}: ファイルに残る: $text" contains "$log" "$text"
    done
    check "${name}: 出力のファイルの場所を最後に出す" contains "$(printf '%s\n' "$OUT" | tail -n 1)" "/integration.log"
    check "${name}: ビルドのための一時ディレクトリが残らない" no_context
    check "${name}: Podman machine を操作しない" not called machine
}
# runs_after_clock NAME TEXT: 直前の実行が、時計の表示を 1 行だけ足して、統合テストを最後まで実行した
runs_after_clock() {
    check "$1: 成功する" [ "$RC" -eq 0 ]
    check "$1: 統合テストを実行する" called run
    check "$1: 時計のことを、1 行だけ出す" [ "$(printf '%s\n' "$OUT" | grep -cE '時計|podman clock|^[0-9]+$')" -eq 1 ]
    check "$1: 内容: $2" contains "$OUT" "$2"
}
in11() {
    e_header "IN-11: 時計がずれていなければ、いままでどおり実行する"
    local arg bad="" image value
    new_repo
    image="localhost/dotfiles-integration:$(g rev-parse HEAD)"
    run_entry
    runs_after_clock "ずれが無い" "ずれ: 0 秒"
    check "成功したと伝える" contains "$OUT" "統合テストは成功しました"
    check "ビルドのあと、統合テストの前に、1 回だけ時計を読む" \
        [ "$(awk '/^== / { print $2 }' "$PODMAN_LOG" | tr '\n' ' ')" = "info build clock run image " ]
    for arg in --rm --pull=never --http-proxy=false; do
        check "時計を読む podman run に、$arg を渡す" has_arg clock "$arg"
    done
    while IFS= read -r arg; do
        if forbidden_arg "$arg"; then bad="$bad $arg"; fi
    done < <(args_of clock | sed '/^localhost\//,$d')
    check "時計を読む podman run に、禁止した引数が無い:$bad" [ -z "$bad" ]
    check "作ったイメージで、date だけを実行する" \
        [ "$(args_of clock | sed -n '/^localhost\//,$p' | tr '\n' ' ')" = "$image date -u +%s " ]
    check "時計を読む podman に、排他を渡さない" not called 'clock has lock'
    check "読んだ時刻と podman の警告が、ファイルに残る" \
        contains "$(saved_log | tr '\n' ' ')" "podman clock warning コンテナの時計: 1800000000"

    e_header "IN-11: 時計がずれていれば、統合テストを実行せずに止まる"
    CLOCK_OFFSET=-12120 run_entry
    stops_for_clock "3 時間 22 分遅れ" "12120 秒" "約 3 時間 22 分" "遅れています"
    check "進んでいるとは言わない" not contains "$OUT" "進んでいます"
    run_entry
    check "止めたあと、次の実行が成功する" [ "$RC" -eq 0 ]
    check "待たずに始まる（排他が解放されている）" not contains "$OUT" "待ちます"
    CLOCK_OFFSET=600 run_entry
    stops_for_clock "10 分進み" "600 秒" "約 10 分" "進んでいます"
    check "遅れているとは言わない" not contains "$OUT" "遅れています"
    CLOCK_OFFSET=-93600 run_entry
    stops_for_clock "1 日を超える遅れ" "93600 秒" "約 1 日 2 時間）" "遅れています"

    e_header "IN-11: 境目は、60 秒"
    for value in -60 60; do
        CLOCK_OFFSET="$value" run_entry
        runs_after_clock "$value 秒" "ずれ: 60 秒"
    done
    CLOCK_OFFSET=-61 run_entry
    stops_for_clock "-61 秒" "61 秒" "約 1 分" "遅れています"
    CLOCK_OFFSET=61 run_entry
    stops_for_clock "61 秒" "61 秒" "約 1 分" "進んでいます"

    e_header "IN-11: 時計を読むのに時間がかかっても、ずれと取り違えない"
    for value in 0 300; do
        CLOCK_TOOK=300 CLOCK_OFFSET="$value" run_entry
        runs_after_clock "300 秒かかり、時刻が $value 秒後" "ずれ: 0 秒"
    done
    CLOCK_TOOK=300 CLOCK_OFFSET=360 run_entry
    runs_after_clock "300 秒かかり、終わりより 60 秒進み" "ずれ: 60 秒"
    CLOCK_TOOK=300 CLOCK_OFFSET=361 run_entry
    stops_for_clock "300 秒かかり、終わりより 61 秒進み" "61 秒" "進んでいます"
    CLOCK_TOOK=300 CLOCK_OFFSET=-61 run_entry
    stops_for_clock "300 秒かかり、始まりより 61 秒遅れ" "61 秒" "遅れています"

    e_header "IN-11: 時計を読めなければ、警告して続ける"
    CLOCK_RC=125 run_entry
    runs_after_clock "podman の失敗" "警告: コンテナの時計を読めませんでした"
    for value in "" "not a number" "-5" "08" "1800000000 x" "99999999999999999999" "1800000000
1800000000"; do
        CLOCK_OUT="$value" run_entry
        runs_after_clock "数字でない出力「$(printf '%s' "$value" | tr '\n' ' ')」" "警告: コンテナの時計を読めませんでした"
    done
    CLOCK_RC=125 RUN_RC=7 run_entry
    check "統合テストの終了コードを変えない" [ "$RC" -eq 7 ]
    # 出力した時刻を使うと、ずれていれば止まり、ずれていなければ「確かめた」と伝えてしまう
    for value in before after; do
        for arg in 0 -12120; do
            HOST_CLOCK_FAIL="$value" CLOCK_OFFSET="$arg" run_entry
            runs_after_clock "ホストの date の失敗（${value}、ずれ $arg 秒）" "警告: コンテナの時計を読めませんでした"
        done
    done
}

# --- 統合テストの本体（run.sh）の部品 ------------------------------------------------
#
# run.sh は、実行せずに、サブシェルの中で読み込む。場所の変数を一時ディレクトリに替え、
# make、sudo、mise、zsh、nvim、dpkg-query は、必ずスタブを使う。

RUN="$DOTPATH/etc/test/integration/run.sh"
BOX=""      # 1 つの場面で使うディレクトリ。home、work、bin を置く
BIN=""
WORKDIR=""
FHOME=""

# new_box: 段階の関数を実行する場所を作る。外に出るコマンドは、呼ばれたら失敗するスタブにしておく
new_box() {
    local name
    new_tmp_dir; BOX="$NEW_DIR"; BIN="$BOX/bin"; WORKDIR="$BOX/work"; FHOME="$BOX/ho me"
    mkdir -p "$BIN" "$WORKDIR" "$FHOME/.dotfiles" "$FHOME/.local/bin" "$BOX/etc" "$BOX/tmp"
    mkdir -m 0700 "$BOX/run"
    printf 'ID=ubuntu\nVERSION_ID="24.04"\n' > "$BOX/etc/os-release"
    for name in make sudo apt-get mise zsh nvim npm curl; do stub "$name" 'echo "unexpected: ${0##*/} $*" >&2; exit 99'; done
    printf 'zsh:amd64\t5.9\tinstall ok installed\n' > "$BOX/packages"
    stub dpkg-query 'cat "$BOX/packages"'
}
# stub NAME BODY: BIN にスタブを置く。BODY の中では、BOX を使える
stub() {
    { printf '#!%s\nBOX=%q\n' "$(command -v bash)" "$BOX"; printf '%s\n' "$2"; } > "$BIN/$1"
    chmod 0755 "$BIN/$1"
}
# in_run CMD...: run.sh を読み込み、場所を BOX の中に替えてから CMD を実行する
in_run() {
    RC=0
    OUT="$(
        # shellcheck source=etc/test/integration/run.sh
        . "$RUN"
        INT_USER="$(id -un)" INT_HOME="$FHOME" INT_REPO="$FHOME/.dotfiles" WORK="$WORKDIR"
        MARKER="$BOX/marker" OS_RELEASE="$BOX/etc/os-release" SYSTEM_FILES=("$BOX/etc/os-release")
        POLL=0.05
        # Neovim は、ソケットや一時ファイルをこの 2 つの下に作り、終わっても残すことがある
        export HOME="$FHOME" PATH="$BIN:$PATH" TMPDIR="$BOX/tmp" XDG_RUNTIME_DIR="$BOX/run"
        "$@"
    )" 2>&1 || RC=$?
}
# in_run の OUT には標準エラーを含めたいので、CMD の側で合流させる
merged() { "$@" 2>&1; }
passes() { check "$1" [ "$RC" -eq 0 ]; }
fails() { check "$1" [ "$RC" -ne 0 ]; }

rs01() {
    e_header "RS-01: コンテナの外では、何も実行しない"
    local args
    new_box
    for name in make sudo python3 mkdir timeout; do stub "$name" 'echo "$0" >> "$BOX/called"; exit 1'; done
    for args in "" "--stage 1" "--stage 0"; do
        RC=0
        # shellcheck disable=SC2086
        OUT="$(PATH="$BIN:$PATH" bash "$RUN" $args 2>&1)" || RC=$?
        fails "失敗する（${args:-引数なし}）"
        check "理由が出る" contains "$OUT" "コンテナの外では実行できません"
    done
    check "どのコマンドも呼ばない" is_absent "$BOX/called"
}

# 段階の結果を、FAIL（失敗する段階の番号）だけで決めるスタブ
fake_stage() {
    case " $NO_B " in *" $1 "*) ;; *) [ "$1" -ne 4 ] || : > "$WORK/B.json" ;; esac
    echo "stage $1 output"
    echo "stage $1 error" >&2
    case " $FAIL " in *" $1 "*) return "${FAIL_RC:-1}" ;; esac
    return 0
}
run_with_fake_stages() {
    stage_process() { fake_stage "$@"; }
    run_all
    summarize
}
# results: 段階 0 〜 11 の結果を、1 文字ずつ並べる（o 成功、x 失敗、- 未実行）
results() {
    local n
    for n in 0 1 2 3 4 5 6 7 8 9 10 11; do
        case "$(cat "$WORKDIR/result-$n" 2>/dev/null)" in ok) printf o ;; fail) printf x ;; skip) printf - ;; *) printf '?' ;; esac
    done
}

FAIL="" NO_B="" FAIL_RC=""
rs02() {
    e_header "RS-02: 失敗と未実行を、成功に数えない"
    local expected got
    while IFS='|' read -r FAIL NO_B expected; do
        new_box
        in_run merged run_with_fake_stages
        got="$(results)"
        check "失敗する段階 [$FAIL] 一覧 B なし [$NO_B]: 結果が ${expected}（${got}）" [ "$got" = "$expected" ]
        if [ -z "$FAIL$NO_B" ]; then
            passes "すべて成功なら、終了コード 0"
            check "成功の行が、最後に出る" [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "$PASSED_LINE" ]
            check "数が出る" contains "$OUT" "成功 12、失敗 0、未実行 0"
        else
            fails "終了コードが 0 でない"
            check "成功の行が無い" not contains "$OUT" "$PASSED_LINE"
        fi
    done <<'END'
||oooooooooooo
0||x-----------
1||ox----------
2||ooxooooooooo
3||oooxoooooooo
4||ooooxooooooo
4|4|ooooxoooooo-
|4|ooooooooooo-
5||oooooxoooooo
6||ooooooxooooo
7||ooooooox-ooo
8||ooooooooxooo
9||oooooooooxoo
10||ooooooooooxo
11||ooooooooooox
2 3 4 7 9||ooxxxoox-xoo
END
    FAIL="7" NO_B=""
    new_box
    in_run merged run_with_fake_stages
    check "未実行の理由が出る" contains "$OUT" "段階 7 が成功していないため"
    check "失敗した段階の、標準出力の末尾が出る" contains "${OUT##*要約}" "stage 7 output"
    check "失敗した段階の、標準エラーの末尾が出る" contains "${OUT##*要約}" "stage 7 error"
    check "成功した段階の出力は、要約に出ない" not contains "${OUT##*要約}" "stage 6 output"
    check "成功した段階の出力も、途中の表示には出る" contains "$OUT" "stage 6 output"
    check "標準出力と標準エラーを、別々に保存する" has_content "$WORKDIR/stage-6.out" "stage 6 output"
    check "標準出力と標準エラーを、別々に保存する" has_content "$WORKDIR/stage-6.err" "stage 6 error"
    FAIL=""
}

# 段階 1 の出力を STAGE_OUT、終了コードを STAGE_RC にして、要約まで実行する
STAGE_OUT="" STAGE_RC=1
run_with_output() {
    stage_process() {
        [ "$1" -eq 1 ] || return 0
        printf '%s\n' "$STAGE_OUT"
        return "$STAGE_RC"
    }
    run_all
    summarize
}
rs03() {
    e_header "RS-03: 回数の制限は、明示するメッセージがあるときだけ伝える"
    new_box
    STAGE_OUT="API Rate Limit exceeded for 192.0.2.1" STAGE_RC=1
    in_run merged run_with_output
    check "rate limit があれば伝える" contains "$OUT" "回数の制限（rate limit）を示すメッセージが、段階 1"
    fails "失敗のまま扱う"
    new_box
    STAGE_OUT="HTTP 403 Forbidden"
    in_run merged run_with_output
    check "HTTP 403 だけでは伝えない" not contains "$OUT" "回数の制限"
    new_box
    STAGE_OUT="rate limit: 60 remaining" STAGE_RC=0
    in_run merged run_with_output
    check "成功した段階では伝えない" not contains "$OUT" "回数の制限"
}

rs04() {
    e_header "RS-04: 制限時間を超えたら、失敗にする"
    new_box
    local total=0 n
    in_run eval 'for n in 0 1 2 3 4 5 6 7 8 9 10 11; do stage_limit "$n"; done'
    for n in $OUT; do total=$((total + n)); done
    check "12 段階のすべてに制限時間がある" [ "$(printf '%s\n' "$OUT" | grep -c '^[1-9][0-9]*$')" -eq 12 ]
    check "段階 1 と 6 は、遅い回線に備えて長くする" [ "$(printf '%s\n' "$OUT" | sed -n '2p;7p' | tr '\n' ' ')" = "1500 600 " ]
    # ワークフローの制限時間で止められると、要約が出ない。段階ごとの KILL までの 10 秒と、ビルドの
    # 見込みの 10 分を足しても、収まるようにする
    n="$(sed -n 's/^ *timeout-minutes: *//p' "$DOTPATH/.github/workflows/integration.yml")"
    total=$((total + 12 * 10 + 600))
    check "合計とビルドの見込み（$total 秒）が、CI の制限時間（$n 分）に収まる" [ "$total" -le "$((n * 60))" ]
    if ! has timeout; then
        test_skip "RS-04: 制限時間" "timeout がありません"
        return 0
    fi
    # 段階 1 は終わらず、孫のプロセスも残そうとする
    printf 'echo "$*"; if [ "$2" = 1 ]; then sleep 30 & sleep 30; fi\n' > "$BOX/self"
    in_run merged eval 'SELF="$BOX/self"; stage_limit() { echo 1; }; run_all; summarize'
    fails "全体が失敗する"
    check "段階 1 が失敗になる" [ "$(results)" = "ox----------" ]
    check "制限時間によると伝える" contains "$OUT" "制限時間（1 秒）を超えました"
    check "段階の番号を渡して、自分自身を呼ぶ" contains "$OUT" "--stage 0"
    test_require python3 "RS-04: 疑似端末の時間切れ" || return 0
    # 段階 6 の zsh が、端末で答えを待ったまま止まる
    new_box
    stub zsh 'trap "" TERM HUP; echo "Ignore insecure directories?" > /dev/tty; echo $$ > "$BOX/pids"; sleep 60'
    printf '. %q\nINT_REPO=%q WORK=%q INT_USER=x\n[ "$2" != 6 ] || stage_6\n' "$RUN" "$FHOME/.dotfiles" "$WORKDIR" > "$BOX/self"
    in_run merged eval 'SELF="$BOX/self"; stage_limit() { echo 2; }; run_all; summarize'
    check "段階 6 だけが失敗になる" [ "$(results)" = "ooooooxoooo-" ]
    check "疑似端末の中のプロセスが残らない" gone "$BOX/pids"
    check "何を待っていたかが、要約に出る" contains "${OUT##*要約}" "Ignore insecure directories?"
}

rs05() {
    e_header "RS-05: 要約は、貼り付けられる大きさにする"
    new_box
    {
        echo "差: 5000 件（追加 5000、削除 0、変更 0）"
        awk 'BEGIN { for (i = 1; i <= 5000; i++) print "追加 ~/file" i "（file）" }'
    } > "$WORKDIR/diff-4"
    awk 'BEGIN { for (i = 1; i <= 5000; i++) printf "line %d \033[31mred\033[0m\r", i; for (i = 0; i < 9000; i++) printf "x"; print "" }' \
        > "$BOX/long"
    FAIL="4 5"
    in_run merged eval 'stage_process() { cat "$BOX/long"; fake_stage "$@"; }; run_all; summarize'
    FAIL=""
    local summary="${OUT##*要約}"
    check "差の総数が出る" contains "$summary" "差: 5000 件"
    check "差の先頭が出る" contains "$summary" "追加 ~/file1（"
    check "差の残りは出ない" not contains "$summary" "file4000"
    check "省いたことを伝える" contains "$summary" "省略"
    check "要約が 30 KB より小さい（${#summary}）" [ "${#summary}" -lt 30000 ]
    check "色の制御文字を含まない" not contains "$summary" $'\033'
}

# 段階 0 の前提をすべて満たす BOX を作る
good_prerequisites() {
    new_box
    stub id 'case "$1" in -u) echo 1000 ;; -un) echo tester ;; esac'
    stub sudo '[ "$*" = "-n true" ]'
}
TOKENS="GITHUB_TOKEN GH_TOKEN GITHUB_API_TOKEN MISE_GITHUB_TOKEN HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY NO_PROXY http_proxy https_proxy all_proxy ftp_proxy no_proxy"
stage0() {
    local name
    # テストを動かす環境の値に左右されないよう消してから、EXTRA だけを設定する
    for name in $TOKENS; do unset "$name"; done
    INT_USER=tester
    rm -rf "$BOX/work/original"
    [ -z "${EXTRA:-}" ] || export "$EXTRA=${EXTRA_VALUE-dummy-value}"
    stage_0
}
rs06() {
    e_header "RS-06: 段階 0 が、前提の不足を見つける"
    test_require python3 "RS-06: 段階 0" || return 0
    local EXTRA="" EXTRA_VALUE="dummy-value" name
    good_prerequisites
    in_run merged stage0
    passes "前提がそろっていれば成功する"
    for name in $TOKENS; do
        EXTRA="$name"
        in_run merged stage0
        fails "$name があれば失敗する"
        check "名前が出る" contains "$OUT" "$name"
        check "値が出ない" not contains "$OUT" "dummy-value"
    done
    EXTRA=HTTPS_PROXY EXTRA_VALUE=""
    in_run merged stage0
    fails "空の値でも、設定されていれば失敗する"
    EXTRA=""
    stub id 'case "$1" in -u) echo 0 ;; -un) echo tester ;; esac'
    in_run merged stage0
    fails "root なら失敗する"
    stub id 'case "$1" in -u) echo 1000 ;; -un) echo other ;; esac'
    in_run merged stage0
    fails "別の利用者なら失敗する"
    good_prerequisites
    stub sudo 'exit 1'
    in_run merged stage0
    fails "sudo が使えなければ失敗する"
    good_prerequisites
    printf 'ID=ubuntu\nVERSION_ID="22.04"\n' > "$BOX/etc/os-release"
    in_run merged stage0
    fails "Ubuntu 24.04 でなければ失敗する"
    good_prerequisites
    in_run merged eval 'HOME=/; stage0'
    fails "HOME が違えば失敗する"
    good_prerequisites
    stub python3 'exit 1'
    in_run merged stage0
    fails "疑似端末を使えなければ失敗する"
    check "理由が出る" contains "$OUT" "疑似端末"
    good_prerequisites
    rmdir "$FHOME/.dotfiles"
    in_run merged stage0
    fails "リポジトリが無ければ失敗する"
    good_prerequisites
    echo committed > "$FHOME/.dotfiles/.zshrc"
    in_run merged stage0
    check "変わる前のリポジトリの写しを取る" has_content "$WORKDIR/original/.zshrc" committed
    stub cp 'exit 1'
    in_run merged stage0
    fails "写しを作れなければ失敗する"
    check "理由が出る" contains "$OUT" "写し"
    if [ "$(id -u)" -eq 0 ]; then
        good_prerequisites
        : > "$FHOME/.dotfiles/file"
        chown 12345 "$FHOME/.dotfiles/file"
        in_run merged stage0
        fails "リポジトリの中に、所有者の違うものがあれば失敗する"
    else
        test_skip "RS-06: 所有者の違うファイル" "root でないため、所有者を変えられません"
    fi
}

rs07() {
    e_header "RS-07: 段階 1 と 3 は、同じ環境で make deploy と make init を実行する"
    new_box
    stub make 'echo "$PWD: make $*" >> "$BOX/made"; env | grep -v "^_=" | sort > "$BOX/env.$(($(wc -l < "$BOX/made")))"'
    in_run merged stage_1
    passes "段階 1 が成功する"
    in_run merged stage_3
    passes "段階 3 が成功する"
    check "リポジトリの中で、deploy と init を 2 回ずつ呼ぶ" has_content "$BOX/made" "$FHOME/.dotfiles: make deploy
$FHOME/.dotfiles: make init
$FHOME/.dotfiles: make deploy
$FHOME/.dotfiles: make init"
    check "環境変数が、1 回目と 2 回目で同じ" cmp -s "$BOX/env.2" "$BOX/env.4"
    check "PATH に ~/.local/bin を足さない" not grep -q "^PATH=.*$FHOME/.local/bin" "$BOX/env.2"
    local target
    for target in deploy init; do
        stub make "echo \"\$*\" >> \"\$BOX/last\"; [ \"\$1\" != $target ]"
        rm -f "$BOX/last"
        in_run merged stage_1
        fails "make $target の失敗で、段階が失敗する"
        [ "$target" != deploy ] || check "deploy が失敗したら、init を呼ばない" has_content "$BOX/last" deploy
    done
}

rs08() {
    e_header "RS-08: 状態の一覧の段階（2、4、11）"
    test_require python3 "RS-08: 状態の一覧の段階" || return 0
    new_box
    mkdir "$FHOME/.dotfiles/nvim"
    lock_line() { printf '{\n  "one.nvim": { "branch": "main", "commit": "%040d" }\n}\n' "$1" > "$FHOME/.dotfiles/nvim/lazy-lock.json"; }
    lock_line 1
    cp -R "$FHOME/.dotfiles" "$WORKDIR/original"
    echo x > "$FHOME/conf"
    in_run merged stage_2
    passes "段階 2 が成功する"
    in_run merged stage_4
    fails "段階 3 が成功していなければ、差が無くても段階 4 は失敗する"
    check "診断のための一覧 B は作る" is_real_file "$WORKDIR/B.json"
    echo ok > "$WORKDIR/result-3"
    in_run merged stage_4
    passes "差が無ければ、段階 4 が成功する"
    echo line >> "$FHOME/conf"
    in_run merged stage_4
    fails "HOME のファイルに 1 行増えたら、段階 4 が失敗する"
    check "差の内容が出る" contains "$OUT" "変更 ~/conf"
    check "差が、要約のために保存される" grep -qF "変更 ~/conf" "$WORKDIR/diff-4"
    check "HOME のファイルの差分は出さない" is_absent "$WORKDIR/lock-diff-4"
    in_run merged stage_11
    passes "リポジトリが B と同じなら、段階 11 が成功する"
    lock_line 2
    in_run merged stage_11
    fails "リポジトリが変わったら、段階 11 が失敗する"
    check "差の内容が出る" contains "$OUT" "リポジトリ/nvim/lazy-lock.json"
    check "変わったプラグインの名前と commit が出る" contains "$OUT" "one.nvim: $(printf '%040d -> %040d' 1 2)"
    in_run merged eval 'for n in $STAGES; do echo ok > "$WORK/result-$n"; done; echo fail > "$WORK/result-11"; : > "$WORK/stage-11.out"; : > "$WORK/stage-11.err"; summarize'
    check "差分が、要約に出る" contains "${OUT##*要約}" "one.nvim: 0"
    in_run merged eval 'for n in $STAGES; do echo ok > "$WORK/result-$n"; done; echo fail > "$WORK/result-11"; awk "BEGIN { for (i = 0; i < 500; i++) print \"+row\" i }" > "$WORK/lock-diff-11"; summarize'
    check "要約の差分に、上限がある" not contains "${OUT##*要約}" "+row400"
    check "省いたことを伝える" contains "${OUT##*要約}" "省略"
    rm -r "$WORKDIR/original"
    in_run merged stage_11
    fails "差分を作れなくても、段階 11 の失敗は変わらない"
    check "調べられないと伝える" contains "$OUT" "調べられません"
    rm "$WORKDIR/A.json" "$WORKDIR/B.json"
    in_run merged stage_4
    fails "一覧 A が無ければ、段階 4 が失敗する"
    check "診断のための一覧 B は作る" is_real_file "$WORKDIR/B.json"
    : > "$BOX/packages"
    in_run merged stage_2
    fails "一覧を作れなければ、段階 2 が失敗する"
    in_run merged stage_4
    fails "一覧を作れなければ、段階 4 が失敗する"
    check "一覧 B を残さない" is_absent "$WORKDIR/B.json"
    in_run merged stage_11
    fails "一覧を作れなければ、段階 11 が失敗する"
}

rs09() {
    e_header "RS-09: 段階 5 は、設定にあるツールがすべて導入されていることを確かめる"
    new_box
    local repo="$FHOME/.dotfiles"
    mkdir -p "$repo/.config/mise" "$repo/etc/init/linux"
    cp -R "$DOTPATH/etc/lib" "$repo/etc/lib"
    cp "$DOTPATH/.config/mise/config.toml" "$repo/.config/mise/"
    cp "$DOTPATH/etc/init/linux/mise-tools.toml" "$repo/etc/init/linux/"
    rm "$BIN/mise"
    stub mise '[ "$1" = where ] || exit 1; echo "$2" >> "$BOX/asked"; [ "$2" != "$(cat "$BOX/missing" 2>/dev/null)" ]'
    mv "$BIN/mise" "$FHOME/.local/bin/mise"
    in_run merged stage_5
    passes "すべて導入済みなら成功する（mise は ~/.local/bin にある）"
    local count
    count="$(grep -c . "$BOX/asked")"
    check "2 つの設定の、すべてのツールを確かめる（$count 件）" [ "$count" -eq "$(. "$DOTPATH/etc/lib/mise.sh"; mise_config_tools "$DOTPATH/.config/mise/config.toml" "$DOTPATH/etc/init/linux/mise-tools.toml" | grep -c .)" ]
    check "件数が出る" contains "$OUT" "$count 件"
    check "neovim と go を含む" [ "$(grep -cxE 'neovim|go' "$BOX/asked")" -eq 2 ]
    echo eza > "$BOX/missing"
    echo "HTTP 403 API rate limit exceeded" > "$WORKDIR/stage-1.err"
    in_run merged stage_5
    fails "1 件でも不足があれば失敗する"
    check "不足しているツールの名前が出る" contains "$OUT" "eza"
    check "導入したときの、回数の制限のメッセージが出る" contains "$OUT" "API rate limit exceeded"
    rm "$BOX/missing"
    : > "$repo/.config/mise/config.toml"
    in_run merged stage_5
    fails "片方の設定からツールを読めなければ失敗する"
}

# zsh のスタブの中で、記録にある本体とプラグインを、そのコミットを取り出した状態にする（HEAD だけを使う）
FIRST_ZSH='env > "$BOX/zsh.env"; printf "%s\n" "$@" > "$BOX/zsh.args"
data="$HOME/.local/share/zinit"
grep -v "^#" "$HOME/.dotfiles/.zsh/zinit.lock" | while read -r p commit; do
    dir="$data/plugins/${p%%/*}---${p#*/}"
    [ "$p" != zdharma-continuum/zinit ] || dir="$data/zinit.git"
    mkdir -p "$dir"; git init -q "$dir"; echo "$commit" > "$dir/.git/HEAD"
done
: > "$data/zinit.git/zinit.zsh"
echo "cloning" >&2'
rs10() {
    e_header "RS-10: 段階 6 は、zinit の取得が完全なことを確かめる"
    test_require python3 "RS-10: 段階 6" || return 0
    new_box
    mkdir -p "$FHOME/.dotfiles/etc/doctor" "$FHOME/.dotfiles/.zsh"
    cp -R "$DOTPATH/etc/doctor/checks" "$FHOME/.dotfiles/etc/doctor/checks"
    cp -R "$DOTPATH/etc/lib" "$FHOME/.dotfiles/etc/lib"
    cp "$DOTPATH/.zsh/60_zinit.zsh" "$DOTPATH/.zsh/zinit.lock" "$FHOME/.dotfiles/.zsh/"
    stub zsh "$FIRST_ZSH"
    in_run merged stage_6
    passes "すべてあれば成功する（標準エラーに出力があってもよい）"
    check "対話シェルとして起動する" grep -qx -- '-i' "$BOX/zsh.args"
    check "PATH に、mise のディレクトリを足さない" not grep -qF "$FHOME/.local" "$BOX/zsh.env"
    check "渡す環境変数は、決めたものだけ" [ "$(sed 's/=.*//' "$BOX/zsh.env" | grep -vxE 'PWD|SHLVL|_|OLDPWD' | env LC_ALL=C sort | tr '\n' ' ')" = "HOME LANG PATH TERM USER " ]
    stub zsh "$FIRST_ZSH; rm -r \"\$data/plugins/sindresorhus---pure\""
    in_run merged eval 'rm -r "$HOME/.local/share/zinit"; stage_6'
    fails "プラグインが 1 件足りなければ失敗する"
    check "足りないものの名前が出る" contains "$OUT" "sindresorhus/pure"
    stub zsh "$FIRST_ZSH; echo 1111111111111111111111111111111111111111 > \"\$data/plugins/sindresorhus---pure/.git/HEAD\""
    in_run merged stage_6
    fails "プラグインの版が、記録と違えば失敗する"
    check "違うものの名前が出る" contains "$OUT" "足りません: zinit の固定と違う版が入っています sindresorhus/pure"
    stub zsh "$FIRST_ZSH; rm -r \"\$data/zinit.git/.git\""
    in_run merged eval 'rm -r "$HOME/.local/share/zinit"; stage_6'
    fails "本体の版を確かめられなければ失敗する"
    # すべてを取得したあとで行を消し、記録の不足だけで失敗することを確かめる
    stub zsh "$FIRST_ZSH; sed /^sindresorhus/d \"$DOTPATH/.zsh/zinit.lock\" > \"\$HOME/.dotfiles/.zsh/zinit.lock\""
    in_run merged eval 'rm -r "$HOME/.local/share/zinit"; stage_6'
    fails "記録に行が無ければ失敗する"
    check "正しくない記録と示す" contains "$OUT" "正しくありません: zinit の固定の記録に、行がありません sindresorhus/pure"
    cp "$DOTPATH/.zsh/zinit.lock" "$FHOME/.dotfiles/.zsh/"
    stub zsh "$FIRST_ZSH; rm \"\$data/zinit.git/zinit.zsh\""
    in_run merged stage_6
    fails "zinit の本体が無ければ失敗する"
    stub zsh "$FIRST_ZSH; exit 3"
    in_run merged stage_6
    fails "zsh の終了コードが 0 でなければ失敗する"
    stub zsh "$FIRST_ZSH"
    : > "$FHOME/.dotfiles/.zsh/60_zinit.zsh"
    in_run merged stage_6
    fails "プラグインの一覧を読めなければ失敗する"
}

# judge NAME pass|fail STAGE BODY: zsh のスタブを BODY にして、段階の成否を確かめる
judge() {
    stub zsh "$4"
    in_run merged "stage_$3"
    if [ "$2" = pass ]; then passes "$1"; else fails "$1"; fi
}
rs11() {
    e_header "RS-11: 段階 7 は、終了コード、標準エラー、目印のすべてで判定する"
    test_require python3 "RS-11、RS-12: 段階 7 と 8" || return 0
    new_box
    local mark
    mark="$(. "$RUN"; printf '%s' "$ZSH_MARK")"
    check "目印が決まっている" [ -n "$mark" ]
    check "check_zsh.zsh が、同じ目印を出す" grep -qF "$mark" "$DOTPATH/etc/test/integration/check_zsh.zsh"
    judge "すべて満たせば成功する" pass 7 "echo '$mark'"
    judge "標準エラーに 1 バイトでもあれば失敗する" fail 7 "echo '$mark'; printf x >&2"
    check "標準エラーの内容が出る" contains "$OUT" "x"
    judge "標準エラーが改行だけでも失敗する" fail 7 "echo '$mark'; echo >&2"
    judge "目印が無ければ失敗する" fail 7 "echo other"
    judge "終了コードが 0 でなければ失敗する" fail 7 "echo '$mark'; exit 1"
    # 段階 7 は zsh を 2 回起動する。端末の無い起動では、/dev/tty を開けない
    judge "端末への出力は、判定に使わない" pass 7 "echo '$mark'; { echo 'to the terminal' > /dev/tty; } 2>/dev/null || :"
    check "端末への出力を、捨てずに示す" contains "$OUT" "to the terminal"
    judge "目印を端末にだけ出しても、成功にしない" fail 7 "{ echo '$mark' > /dev/tty; } 2>/dev/null || :"
    check "端末のある起動と無い起動の、両方の失敗を示す" [ "$(grep -c "最後まで実行されていません" <<< "$OUT")" -eq 2 ]

    e_header "RS-12: 段階 8 は、make doctor が最後まで実行されたことを確かめる"
    # zsh の代わりに bash で実行する。print は、同じ引数で動く関数にする
    local shell='print() { shift 2; echo "$*"; }; [ "$1 $2" = "-i -c" ] || exit 9; eval "$3"'
    stub make 'echo "made: $*"'
    judge "成功すれば成功する" pass 8 "$shell"
    check "リポジトリの doctor を呼ぶ" contains "$OUT" "made: -C $FHOME/.dotfiles doctor"
    stub make 'exit 2'
    judge "make doctor の失敗で失敗する" fail 8 "$shell"
    judge "zsh が何もせずに 0 で終わったら失敗する" fail 8 'exit 0'
    stub make 'echo made'
    judge "zsh が、実行のあとの目印の前に終わったら失敗する" fail 8 'echo "doctor-begin"; make; exit 0'
}

# nvim を呼ぶ mise のスタブ。~/.local/bin に置く
stub_nvim() {
    stub mise '[ "$1 $2 $3" = "exec -- nvim" ] || exit 98; shift 3; exec "$BOX/bin/nvim" "$@"'
    mv "$BIN/mise" "$FHOME/.local/bin/mise"
    stub nvim "$1"
}
# git_repo DIR: コミットが 1 つあるリポジトリを DIR に作る
git_repo() {
    mkdir -p "$1/lua/lazy"
    : > "$1/lua/lazy/init.lua"
    git init -q "$1"
    REPO="$1" g add -A
    REPO="$1" g commit -q -m "$1"
}
# new_lazy_home: 段階 9 を実行できる HOME を作る。取得するプラグインは $BOX/plugins に、固定の一覧は $BOX/lock に置く
LOCK=""
new_lazy_home() {
    local name
    mkdir -p "$FHOME/.dotfiles/etc/doctor" "$FHOME/.dotfiles/nvim"
    cp -R "$DOTPATH/etc/lib" "$FHOME/.dotfiles/etc/lib"
    cp -R "$DOTPATH/etc/doctor/checks" "$FHOME/.dotfiles/etc/doctor/checks"
    LOCK="$FHOME/.dotfiles/nvim/lazy-lock.json"
    for name in lazy.nvim one.nvim two; do git_repo "$BOX/plugins/$name"; done
    {
        echo '{'
        for name in lazy.nvim one.nvim two; do
            printf '  "%s": { "branch": "main", "commit": "%s" }' "$name" "$(git -C "$BOX/plugins/$name" rev-parse HEAD)"
            [ "$name" = two ] || printf ','
            echo ""
        done
        echo '}'
    } > "$BOX/lock"
    cp "$BOX/lock" "$LOCK"
}
# 引数から、結果のファイルの場所を取り出す
RESULT_ARG='for a in "$@"; do case "$a" in *integration_result*) r="${a#*\"}"; r="${r%\"*}" ;; esac; done'
FIRST_NVIM="$RESULT_ARG"'; printf "%s\n" "$@" > "$BOX/nvim.args"
lazy="$HOME/.local/share/nvim/lazy"; rm -rf "$lazy"; mkdir -p "$lazy"; cp -R "$BOX/plugins/." "$lazy/"; echo ok > "$r"'
# restore_case NAME pass|fail BODY [EXPECTED]: 取得のあとに BODY を実行する Neovim で、段階 9 を実行する
restore_case() {
    rm -f "$WORKDIR/nvim-restored"
    cp "$BOX/lock" "$LOCK"
    stub nvim "$FIRST_NVIM; $3"
    in_run merged stage_9
    if [ "$2" = pass ]; then passes "$1"; else fails "$1"; fi
    [ -z "${4:-}" ] || check "理由が出る（$4）" contains "$OUT" "$4"
}
rs13() {
    e_header "RS-13: 段階 9 は、プラグインの取得が完全なことを確かめる"
    new_box
    new_lazy_home
    stub_nvim ""
    restore_case "すべてあれば成功する" pass ""
    check "restore_nvim.lua を実行する" grep -q 'restore_nvim.lua' "$BOX/nvim.args"
    in_run merged stage_9
    fails "結果のファイルが、起動の前からあれば失敗する"
    restore_case "restore が最後まで実行されなければ、0 で終わっても失敗する" fail 'rm "$r"' "restore"
    restore_case "足りないプラグインが、起動のあとに一覧から消えても失敗する" fail \
        'rm -r "$lazy/two"; echo "{}" > "$HOME/.dotfiles/nvim/lazy-lock.json"' "two"
    restore_case ".cloning が残っていれば失敗する" fail ': > "$lazy/one.nvim.cloning"' "one.nvim"
    restore_case "lazy.nvim の本体が無ければ失敗する" fail 'rm "$lazy/lazy.nvim/lua/lazy/init.lua"' "本体"
    restore_case "終了コードが 0 でなければ失敗する" fail 'exit 1' "終了コードが 1"
    restore_case "ディレクトリだけなら失敗する" fail 'rm -r "$lazy/two"; mkdir "$lazy/two"' "two"
    restore_case "別の版なら失敗する" fail \
        'git -C "$lazy/two" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m other' "two"
    restore_case "取り出されていないファイルがあれば失敗する" fail 'rm "$lazy/two/lua/lazy/init.lua"' "two"
    restore_case "一度も取り出されていなければ失敗する" fail 'rm -r "$lazy/two/lua" "$lazy/two/.git/index"' "two"
    restore_case "取得のあとに増えたファイルでは失敗しない" pass ': > "$lazy/two/tags"'
    rm -f "$WORKDIR/nvim-restored"
    echo '{}' > "$LOCK"
    in_run merged stage_9
    fails "一覧が空なら失敗する"
    sed '/"two"/s/"commit": "[0-9a-f]*"/"commit": "x"/' "$BOX/lock" > "$LOCK"
    in_run merged stage_9
    fails "commit を読めないプラグインが 1 件でもあれば失敗する"
    check "理由が出る" contains "$OUT" "commit を読めない"

    e_header "RS-14: 段階 10 は、確認が最後まで実行されたことを確かめる"
    new_box
    local result="$RESULT_ARG"
    stub_nvim "$result; echo ok > \"\$r\""
    in_run merged stage_10
    passes "結果のファイルができれば成功する"
    in_run merged stage_10
    fails "結果のファイルが、起動の前からあれば失敗する"
    rm "$WORKDIR/nvim-result"
    stub nvim 'exit 0'
    in_run merged stage_10
    fails "0 で終わっても、結果のファイルが無ければ失敗する"
    stub nvim "$result; echo ok > \"\$r\"; exit 1"
    in_run merged stage_10
    fails "結果のファイルがあっても、終了コードが 0 でなければ失敗する"
}

rs16() {
    e_header "RS-16: 段階 8 が失敗したら、make doctor の FAIL と WARN の行を要約に出す"
    new_box
    cat > "$BOX/doctor" <<'END'
doctor-begin

mise
  ✓ mise: ok-line
  ! ツールの更新: warn-line
      → warn-hint
  ✗ 導入: fail-line
      → fail-hint
END
    in_run merged eval 'stage_process() { [ "$1" -eq 8 ] || return 0; cp "$BOX/doctor" "$WORK/doctor.out"
        cat "$BOX/doctor"; awk "BEGIN { for (i = 0; i < 200; i++) print \"  ✓ filler\" i }"; return 1; }; run_all; summarize'
    local summary="${OUT##*要約}" text
    for text in warn-line warn-hint fail-line fail-hint; do
        check "要約に出る: $text" contains "$summary" "$text"
    done
    check "成功した確認は出さない" not contains "$summary" "ok-line"
    sed 's/  !/  [WARN]/; s/  ✗/  [FAIL]/; s/→/->/' "$BOX/doctor" > "$BOX/ascii"; mv "$BOX/ascii" "$BOX/doctor"
    in_run merged eval 'stage_process() { [ "$1" -eq 8 ] || return 0; cp "$BOX/doctor" "$WORK/doctor.out"; return 1; }; run_all; summarize'
    check "UTF-8 でない形の FAIL も出る" contains "${OUT##*要約}" "fail-hint"
}

rs15() {
    e_header "RS-15: コンテナの定義に、先に入れてはいけないものが無い"
    local file="$DOTPATH/etc/test/integration/Containerfile" text name
    text="$(sed 's/#.*//' "$file")"
    for name in zsh jq tmux build-essential nvim neovim mise gcc; do
        check "$name を入れない" not grep -qw "$name" <<< "$text"
    done
    check "ビルドの中で make を実行しない" not grep -qE '(&&|RUN|;) *make ' <<< "$text"
    check "ビルドの中の apt-get install は、対話しない" [ "$(grep -c 'DEBIAN_FRONTEND=noninteractive apt-get install' <<< "$text")" -eq "$(grep -c 'apt-get install' <<< "$text")" ]
    check "実行のときの環境変数を変えない" not grep -qE '^(ENV|ARG) ' <<< "$text"
    check "Ubuntu 24.04 を使う" grep -qE '^FROM .*ubuntu:24\.04$' <<< "$text"
    check "一般ユーザーで実行する" [ "$(sed -n 's/^USER //p' <<< "$text")" = tester ]
    check "UID を固定しない" not grep -qE 'useradd.* (-u|--uid)' <<< "$text"
}

rs17() {
    e_header "RS-17: 起動するプログラムの一時ファイルを、テスト用のディレクトリの下に作らせる"
    new_box
    in_run eval 'printf "%s\n" "$TMPDIR" "$XDG_RUNTIME_DIR"; [ -d "$TMPDIR" ] && [ -w "$TMPDIR" ]'
    passes "TMPDIR がある"
    check "TMPDIR と XDG_RUNTIME_DIR が、BOX の下を指す" [ "$OUT" = "$BOX/tmp
$BOX/run" ]
    check "XDG_RUNTIME_DIR は、本人だけが使える" [ -n "$(find "$BOX/run" -prune -type d -perm 0700 2>/dev/null)" ]
}

# --- 疑似端末（pty_run.py） ----------------------------------------------------------

PTY="$DOTPATH/etc/test/integration/pty_run.py"
# pty CMD...: 疑似端末の中で CMD を実行する。標準出力は $BOX/out、標準エラーは $BOX/err、端末は $BOX/tty
pty() {
    RC=0
    python3 -I "$PTY" "$BOX/tty" "$@" > "$BOX/out" 2> "$BOX/err" < /dev/null || RC=$?
    OUT="$(cat "$BOX/out" "$BOX/err" "$BOX/tty" 2>/dev/null)"
}
# is_running PID: 実行中のプロセスなら 0。終了して回収を待つだけのもの（ゾンビ）は、実行中とみなさない
is_running() {
    local state
    kill -0 "$1" 2>/dev/null || return 1
    if [ -r "/proc/$1/status" ]; then
        state="$(sed -n 's/^State:[[:space:]]*//p' "/proc/$1/status" 2>/dev/null)"
    else
        state="$(ps -o stat= -p "$1" 2>/dev/null)"
    fi
    case "$state" in Z*) return 1 ;; esac
    return 0
}
# gone FILE: FILE に書いた番号のプロセスが、少し待てば、すべて終わる
gone() {
    local i pid pids alive
    [ -s "$1" ] || return 1
    read -r pids < "$1"
    for i in 1 2 3 4 5 6 7 8 9 10; do
        alive=0
        for pid in $pids; do ! is_running "$pid" || alive=1; done
        [ "$alive" -eq 1 ] || return 0
        sleep 0.5
    done
    echo "残っているプロセスの確認: $i 回" >&2
    return 1
}
pt01() {
    e_header "PT-01: 疑似端末の中で実行し、標準出力と標準エラーを、端末と分けて受け取る"
    test_require python3 "PT-01: 疑似端末" || return 0
    local pid
    new_box
    pty bash -c 'echo out; echo err >&2; echo term > /dev/tty; [ -t 0 ] && [ ! -t 1 ] && [ ! -t 2 ] && exit 7'
    check "コマンドの終了コードを返す（標準入力だけが端末）" [ "$RC" -eq 7 ]
    check "標準出力に、復帰文字などを足さない" cmp -s "$BOX/out" <(echo out)
    check "標準エラーに、復帰文字などを足さない" cmp -s "$BOX/err" <(echo err)
    check "端末への出力は、別のファイルに残る" contains "$(cat "$BOX/tty")" "term"
    pty bash -c 'kill -9 $$'
    check "シグナルで終わったら、128 を足した値を返す" [ "$RC" -eq 137 ]
    pty bash -c 'awk "BEGIN { while (1) print }" | head -n 1 > /dev/null; exit "${PIPESTATUS[0]}"'
    check "SIGPIPE を無視させない" [ "$RC" -eq 141 ]
    pty "$BOX/no-such-command"
    check "コマンドが無ければ 127" [ "$RC" -eq 127 ]
    check "理由が出る" contains "$(cat "$BOX/err")" "no-such-command"
    pty bash -c '(trap "" HUP; sleep 3) & exit 0'
    check "端末を開いたままのプロセスが残っても、コマンドが終われば終わる" [ "$RC" -eq 0 ]

    e_header "PT-02: 止められたら、疑似端末の中のプロセスを残さない"
    # 止まらない場合の歯止めとして、sleep は 60 秒で終わる
    python3 -I "$PTY" "$BOX/tty" bash -c 'trap "" TERM HUP; echo asking > /dev/tty
        (trap "" TERM HUP; exec sleep 60) & echo "$$ $!" > "$1.new"; mv "$1.new" "$1"; wait' - "$BOX/pids" &
    pid=$!
    while [ ! -s "$BOX/pids" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
    kill -TERM "$pid"
    RC=0; wait "$pid" || RC=$?
    check "143 で終わる" [ "$RC" -eq 143 ]
    check "TERM と HUP を無視するプロセスも残らない" gone "$BOX/pids"
    check "それまでの端末への出力が残る" contains "$(cat "$BOX/tty")" "asking"

    e_header "PT-04: --no-terminal では、制御端末の無いセッションで実行する"
    # 端末の中から呼んでも、端末を引き継がないことを確かめる
    pty python3 -I "$PTY" --no-terminal bash -c 'echo out; echo err >&2
        { : < /dev/tty; } 2>/dev/null && exit 8; [ -t 0 ] && exit 9; cat; exit 7'
    check "端末を開けず、標準入力は空で、コマンドの終了コードを返す" [ "$RC" -eq 7 ]
    check "標準出力と標準エラーは、そのまま渡す" [ "$(cat "$BOX/out") $(cat "$BOX/err")" = "out err" ]
    new_box
    python3 -I "$PTY" --no-terminal bash -c 'trap "" TERM HUP
        (trap "" TERM HUP; exec sleep 60) & echo "$$ $!" > "$1.new"; mv "$1.new" "$1"; wait' - "$BOX/pids" &
    pid=$!
    while [ ! -s "$BOX/pids" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
    kill -TERM "$pid"
    RC=0; wait "$pid" || RC=$?
    check "止められたら 143 で終わる" [ "$RC" -eq 143 ]
    check "止められたら、プロセスを残さない" gone "$BOX/pids"

    e_header "PT-03: 終了したプロセスを見分け、直接の子を回収する"
    # 回収しない親の下に、終了した子を作る
    python3 -c 'import os, sys, time
alive, held = os.pipe()
pid = os.fork()
if not pid:
    os._exit(0)
# 子が終わると、パイプの書き込み側がすべて閉じる
os.close(held)
os.read(alive, 1)
time.sleep(0.5)
open(sys.argv[1], "w").write("%d\n" % pid)
time.sleep(20)' "$BOX/zombie" &
    pid=$!
    while [ ! -s "$BOX/zombie" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
    check "動いているプロセスは、実行中とみなす" is_running "$pid"
    check "回収を待つだけのプロセスは、実行中とみなさない" not is_running "$(cat "$BOX/zombie")"
    kill "$pid"; wait "$pid" 2>/dev/null || :
    if [ "$(uname)" != Linux ]; then
        test_skip "PT-03: 直接の子の回収" "孤児のプロセスを受け取る仕組み（PR_SET_CHILD_SUBREAPER）が Linux にしかありません"
        return 0
    fi
    # 疑似端末のスクリプトが回収しなかった子は、孤児になり、この Python が受け取る
    cat > "$BOX/adopt.py" <<'END'
import ctypes, os, signal, subprocess, sys, time
if ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) != 0:
    sys.exit("prctl が失敗しました")
script, box = sys.argv[1:]
pids = box + "/direct"
runner = subprocess.Popen([sys.executable, "-I", script, box + "/tty", "bash", "-c",
    'trap "" TERM HUP; echo $$ > "$1.new"; mv "$1.new" "$1"; while :; do sleep 1; done', "-", pids])
while not os.path.exists(pids):
    time.sleep(0.05)
direct = int(open(pids).read())
runner.send_signal(signal.SIGTERM)
code = runner.wait()
adopted = []
end = time.time() + 1
while time.time() < end:
    try:
        pid = os.waitpid(-1, os.WNOHANG)[0]
    except ChildProcessError:
        break
    adopted.append(pid)
    time.sleep(0 if pid else 0.05)
print("code %d, %s" % (code, "left" if direct in adopted else "reaped"))
END
    OUT="$(python3 -I "$BOX/adopt.py" "$PTY" "$BOX" 2>&1)"
    check "停止のシグナルを受けたときも、直接の子を回収する" [ "$OUT" = "code 143, reaped" ]
}

# --- 起動の確認（check_zsh.zsh と check_nvim.lua） ----------------------------------
#
# 設定を読み込んでいない zsh と Neovim も、エラーを出さずに 0 で終わる。
# 確認のスクリプトが、設定の足りない状態をそれぞれ見分けることを、本物の zsh と Neovim で確かめる。

# zsh の設定を、項目ごとに書いた .zshrc。本物の設定が用意するものだけを、スタブで置く
ZSHRC='function zinit() { : }
export MISE_SHELL=zsh
path=(~/tools $path)'
new_zsh_home() {
    local name
    new_box
    rm "$BIN/zsh"
    ln -s "$(command -v zsh)" "$BIN/zsh"
    mkdir "$FHOME/tools"
    for name in mise nvim fzf zoxide fzf-tmux; do stub "$name" 'exit 0'; mv "$BIN/$name" "$FHOME/tools/$name"; done
    printf '%s\n' "$ZSHRC" > "$FHOME/.zshrc"
    # この環境の /etc/zsh/zshrc を読ませない。Ubuntu のものは compinit を実行し、GitHub のランナーの
    # ように権限の緩いディレクトリがあると、標準エラーに出力する
    echo 'unsetopt GLOBAL_RCS' > "$FHOME/.zshenv"
}
# zsh_case NAME pass|fail [EXPECTED]: 段階 7 を、本物の zsh で実行する
zsh_case() {
    # この環境にある別の nvim や fzf を拾わないよう、PATH を絞る
    in_run merged eval 'PATH="$BIN:/usr/bin:/bin"; stage_7'
    if [ "$2" = pass ]; then passes "$1"; else fails "$1"; fi
    [ -z "${3:-}" ] || check "理由が出る（$3）" contains "$OUT" "$3"
}
zs01() {
    e_header "ZS-01: check_zsh.zsh が、設定を読み込んでいない zsh を見分ける"
    test_require zsh "ZS-01: check_zsh.zsh" || return 0
    test_require python3 "ZS-01: check_zsh.zsh" || return 0
    local name
    new_zsh_home
    zsh_case "必要なものがすべてあれば成功する" pass
    check "check_zsh.zsh が、同じ目印を出す" contains "$OUT" "integration: check_zsh.zsh finished"
    : > "$FHOME/.zshrc"
    zsh_case "設定が空なら失敗する" fail "関数 zinit がありません"
    check "最初の不足で止まらず、最後まで確かめる" contains "$OUT" "MISE_SHELL"
    grep -v zinit <<< "$ZSHRC" > "$FHOME/.zshrc"
    zsh_case "zinit を読み込んでいなければ失敗する" fail "関数 zinit がありません"
    grep -v MISE_SHELL <<< "$ZSHRC" > "$FHOME/.zshrc"
    zsh_case "mise を有効にしていなければ、コマンドが見つかっても失敗する" fail "MISE_SHELL"
    for name in mise nvim fzf zoxide fzf-tmux; do
        new_zsh_home
        rm "$FHOME/tools/$name"
        if [ -x "/usr/bin/$name" ] || [ -x "/bin/$name" ]; then
            test_skip "ZS-01: $name が無い場合" "この環境には、別の $name があります"
            continue
        fi
        zsh_case "$name が見つからなければ失敗する" fail "コマンド $name が見つかりません"
    done
    new_zsh_home
    mkdir -p "$FHOME/.local/share/zinit/plugins/junegunn---fzf"
    cp "$FHOME/tools/fzf" "$FHOME/.local/share/zinit/plugins/junegunn---fzf/fzf"
    echo 'path=(~/.local/share/zinit/plugins/junegunn---fzf $path)' >> "$FHOME/.zshrc"
    zsh_case "fzf が zinit のものなら失敗する" fail "fzf が zinit のディレクトリのものです"
    new_zsh_home
    echo 'echo warning >&2' >> "$FHOME/.zshrc"
    zsh_case "設定が標準エラーに出力したら失敗する" fail "warning"
    new_zsh_home
    echo 'exit 0' >> "$FHOME/.zshrc"
    zsh_case "設定の途中で zsh が終わったら失敗する" fail "最後まで実行されていません"

    e_header "ZS-02: 端末のある起動と、端末の無い起動の両方を確かめる"
    # fzf の統合スクリプトが、最後にオプションを元に戻す書き方
    local restore='zmodload zsh/parameter
saved="options=(${(j: :)${(kv)options[@]}})"
eval $saved'
    new_zsh_home
    printf '%s\n' "$restore" >> "$FHOME/.zshrc"
    zsh_case "端末の無い起動だけがメッセージを出す設定で、失敗する" fail "can't change option: zle"
    check "端末のある起動では、メッセージが出ない" not contains "${OUT%%端末の無い起動:*}" "can't change option"
    new_zsh_home
    printf 'if [[ -n $TTY ]]; then\n%s\nfi\n' "$restore" >> "$FHOME/.zshrc"
    zsh_case "端末があるときだけ読み込む設定なら、成功する" pass
    new_zsh_home
    echo '[[ -z $TTY ]] || echo terminal >&2' >> "$FHOME/.zshrc"
    zsh_case "端末のある起動だけがメッセージを出す設定で、失敗する" fail "terminal"
    new_zsh_home
    echo '[[ -n $TTY ]] || exit 0' >> "$FHOME/.zshrc"
    zsh_case "端末の無い起動だけが途中で終わる設定で、失敗する" fail "最後まで実行されていません"
}

# 起動時に読み込まれるものだけを、空の Lua で置いた Neovim の設定。
# INIT と CORE は、いまの FHOME の中の場所である。呼ぶたびに変わる
INIT="" CORE=""
new_nvim_home() {
    local name
    new_box
    rm "$BIN/nvim"
    stub mise '[ "$1 $2 $3" = "exec -- nvim" ] || exit 98; shift 3; exec nvim "$@"'
    mv "$BIN/mise" "$FHOME/.local/bin/mise"
    INIT="$FHOME/.config/nvim/init.lua"; CORE="$FHOME/.config/nvim/lua/core"
    mkdir -p "$CORE" "$FHOME/.config/nvim/lua/lazy/core"
    for name in options keymaps autocmds lazy; do echo 'return {}' > "$CORE/$name.lua"; done
    echo 'return {}' > "$FHOME/.config/nvim/lua/lazy.lua"
    cat > "$INIT" <<'END'
vim.g.mapleader = " "
require("core.options")
require("core.keymaps")
require("core.autocmds")
require("core.lazy")
require("lazy")
END
}
nvim_case() {
    rm -f "$WORKDIR/nvim-result"
    in_run merged stage_10
    if [ "$2" = pass ]; then passes "$1"; else fails "$1"; fi
    [ -z "${3:-}" ] || check "理由が出る（$3）" contains "$OUT" "$3"
}
nv01() {
    e_header "NV-01: check_nvim.lua が、設定の読み込みの失敗と、遅れて届くエラーを見つける"
    test_require nvim "NV-01、NV-02: check_nvim.lua と restore_nvim.lua" || return 0
    local line
    new_nvim_home
    nvim_case "設定がすべて読み込まれていれば成功する" pass
    for line in 'vim.notify("harmless: Error という文字列を含むだけの通知")' 'print("harmless: no Error here, 0 errors")' \
        'vim.notify("harmless: warned", vim.log.levels.WARN)'; do
        new_nvim_home
        echo "$line" >> "$INIT"
        nvim_case "エラーではない出力では失敗しない: $line" pass
        check "いまの設定に書いた行が、実行されている" contains "$OUT" "harmless: "
    done
    new_nvim_home
    : > "$INIT"
    nvim_case "init.lua が空なら失敗する" fail "mapleader"
    check "読み込まれていないモジュールの名前が出る" contains "$OUT" "core.lazy"
    new_nvim_home
    grep -v 'core.lazy' "$INIT" > "$BOX/init"; cat "$BOX/init" > "$INIT"
    nvim_case "core.lazy を読み込まなければ失敗する" fail "core.lazy"
    new_nvim_home
    echo 'local = (' > "$INIT"
    nvim_case "init.lua の構文の誤りで失敗する" fail "init.lua"
    new_nvim_home
    echo 'error("config error")' >> "$CORE/options.lua.tmp"; cat "$CORE/options.lua.tmp" > "$CORE/options.lua"
    nvim_case "読み込みの途中のエラーで失敗する" fail "config error"
    # lazy.nvim は、設定の関数のエラーを受け止めて、vim.schedule で後から通知する
    for line in 'vim.schedule(function() vim.notify("Failed to run `config` for x", vim.log.levels.ERROR) end)' \
        'vim.schedule(function() vim.schedule(function() vim.notify("late error", vim.log.levels.ERROR) end) end)' \
        'vim.defer_fn(function() vim.api.nvim_echo({ { "Failed to run `config` for x" } }, true, {}) end, 500)' \
        'vim.defer_fn(function() error("late error") end, 500)' \
        'vim.api.nvim_create_autocmd("VimEnter", { callback = function() error("late error") end })'; do
        new_nvim_home
        echo "$line" >> "$INIT"
        nvim_case "遅れて届くエラーで失敗する: $line" fail "エラー"
    done
    new_nvim_home
    echo 'vim.notify = function() end; vim.notify("hidden", vim.log.levels.ERROR)' >> "$INIT"
    nvim_case "vim.notify を置き換えられたら、監視できないので失敗する" fail "vim.notify"
    new_nvim_home
    echo 'vim.defer_fn(function() vim.notify = function() end end, 500)' >> "$INIT"
    nvim_case "vim.notify を後から置き換えられても失敗する" fail "vim.notify"

    e_header "NV-02: restore_nvim.lua が、Lazy! restore の失敗を見つける"
    local command='vim.api.nvim_create_user_command("Lazy", function(o) print("lazy:" .. tostring(o.bang) .. ":" .. o.args) BODY end, { bang = true, nargs = "*" })'
    # lazy_case NAME pass|fail INIT_LINE [EXPECTED]: プラグインがすべてある HOME で、段階 9 を実行する
    lazy_case() {
        new_nvim_home
        new_lazy_home
        mkdir -p "$FHOME/.local/share/nvim/lazy"
        cp -R "$BOX/plugins/." "$FHOME/.local/share/nvim/lazy/"
        echo 'return { plugins = { one = { name = "one", failed = vim.g.test_failed } } }' > "$FHOME/.config/nvim/lua/lazy/core/config.lua"
        echo 'return { has_errors = function(plugin) return plugin.failed == true end }' > "$FHOME/.config/nvim/lua/lazy/core/plugin.lua"
        printf '%s\n' "$3" >> "$INIT"
        in_run merged stage_9
        if [ "$2" = pass ]; then passes "$1"; else fails "$1"; fi
        [ -z "${4:-}" ] || check "理由が出る（$4）" contains "$OUT" "$4"
    }
    lazy_case "restore が成功すれば成功する" pass "${command/BODY/}" "lazy:true:restore"
    lazy_case "Lazy コマンドが無ければ、プラグインがあっても失敗する" fail "" "E492"
    lazy_case "restore がエラーを出したら失敗する" fail "${command/BODY/error([[restore failed]])}" "restore failed"
    lazy_case "取得の処理が失敗したプラグインがあれば失敗する" fail "vim.g.test_failed = true; ${command/BODY/}" "one"
    lazy_case "restore の途中で Neovim が終わったら失敗する" fail "${command/BODY/vim.cmd([[qall!]])}" "最後まで"
}

main() {
    local tool name
    for tool in git tar make; do
        test_require "$tool" "run_integration_test.sh 全体" || return 0
    done
    # 引数があれば、その名前の検査だけを実行する。途中で止めたときの動き、プロセスが残らないこと、
    # 時間切れを確かめる in05、in09、rs04、pt01 は、run_integration_time_test.sh が単独で実行する
    [ "$#" -gt 0 ] || set -- in01 in02 in03 in04 in06 in07 in08 in10 in11 \
        rs01 rs02 rs03 rs05 rs06 rs07 rs08 rs09 rs10 rs11 rs13 rs15 rs16 rs17 zs01 nv01
    for name in "$@"; do
        "$name"
    done
    if [ "$ERR" -eq 0 ]; then
        e_success "すべての統合テストの部品のテストが成功しました"
    else
        e_failure "一部の統合テストの部品のテストが失敗しました"
    fi
}

main "$@"
cleanup_integration_test
exit "$ERR"
