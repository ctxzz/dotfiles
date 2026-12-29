#!/bin/bash

# etc/test/run_integration.sh（統合テストの入口）と、etc/test/integration/ の中のスクリプトのテスト。
# 本物の podman と、make init は実行しない。統合テストの本体（run.sh）は、関数を読み込んで、
# スタブと一時ディレクトリで確かめる。ネットワークは使わない。
# 設計: docs/design/03c-integration-tests.md 3.4、3.7 〜 3.9 節
#
# 関数の多くは、check の引数として呼ばれる。ShellCheck には呼び出しが見えない
# shellcheck disable=SC2329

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

# new_repo: 入口を実行できる、小さなリポジトリを作って REPO に入れる
new_repo() {
    local dir
    new_tmp_dir; REPO="$NEW_DIR/re po"
    mkdir "$REPO" || exit 1
    make_fixture "$REPO" || exit 1
    while IFS= read -r dir; do : > "$dir/keep"; done < <(find "$REPO" -type d -empty)
    mkdir -p "$REPO/etc/test/integration" || exit 1
    cp "$DOTPATH/etc/test/container_context.sh" "$ENTRY" "$REPO/etc/test/" || exit 1
    echo 'FROM scratch' > "$REPO/etc/test/integration/Containerfile"
    printf '*.env\n.gitconfig\n' > "$REPO/.dockerignore"
    git init -q "$REPO" || exit 1
    g add -A || exit 1
    g commit -q -m 'first commit' || exit 1
}

# run_entry [ARGS...]: podman をスタブに替えて、REPO の入口を実行する。
# スタブは、引数を 1 行 1 件で PODMAN_LOG に、build の対象の一覧を PODMAN_LOG.tree に書く。
# INFO_RC、BUILD_RC、RUN_RC は終了コード、RUN_OUT は podman run の出力、KILL は途中で TERM を送る
export PODMAN_LOG="" PID_FILE=""
PASSED_LINE="統合テストの結果: 成功"
run_entry() {
    local stub
    rm -rf "$ENTRY_TMP"; mkdir "$ENTRY_TMP"
    new_tmp_dir; PODMAN_LOG="$NEW_DIR/log"; PID_FILE="$NEW_DIR/pid"; stub="$NEW_DIR/bin"
    : > "$PODMAN_LOG"
    mkdir "$stub"
    cat > "$stub/podman" <<'END'
#!/bin/bash
printf '%s\n' "== $1" "$@" >> "$PODMAN_LOG"
case "$1" in
    info) exit "${INFO_RC:-0}" ;;
    build)
        for dir in "$@"; do :; done
        find "$dir" > "$PODMAN_LOG.tree"
        echo "build output"
        if [ -n "${KILL:-}" ]; then
            kill -TERM "$(cat "$PID_FILE")"
            sleep 1
            [ ! -d "$dir/etc" ] || echo '== context kept' >> "$PODMAN_LOG"
        fi
        exit "${BUILD_RC:-0}"
        ;;
    run)
        printf '%s\n' "$RUN_OUT"
        echo "container stderr" >&2
        exit "${RUN_RC:-0}"
        ;;
esac
END
    chmod 0755 "$stub/podman"
    RC=0
    # shellcheck disable=SC2016
    OUT="$(PATH="$stub:$PATH" TMPDIR="$ENTRY_TMP" RUN_OUT="${RUN_OUT-$PASSED_LINE}" \
        INFO_RC="${INFO_RC:-}" BUILD_RC="${BUILD_RC:-}" RUN_RC="${RUN_RC:-}" KILL="${KILL:-}" \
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
    for name in dummy-token-value dummy-proxy-value GITHUB_TOKEN; do
        check "引数に、ホストの環境変数が無い（$name）" not grep -qF "$name" "$PODMAN_LOG"
        check "出力に、ホストの環境変数が無い（$name）" not contains "$OUT" "$name"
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
    echo 'exit 3' > "$REPO/etc/test/run_integration.sh"
    RC=0
    OUT="$(run_make "$REPO" "$HOME" test-integration 2>&1)" || RC=$?
    check "失敗が、make の失敗になる" [ "$RC" -ne 0 ]
    OUT="$(run_make "$REPO" "$HOME" help 2>&1)"
    check "help に出る" contains "$OUT" "make test-integration"
}

main() {
    local tool name
    for tool in git tar make; do
        test_require "$tool" "run_integration_test.sh 全体" || return 0
    done
    # 引数があれば、その名前の検査だけを実行する
    [ "$#" -gt 0 ] || set -- in01 in02 in03 in04 in05 in06 in07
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
