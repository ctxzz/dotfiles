#!/bin/bash

# make test のランナー。設計: docs/design/03b-test-runner.md 3.3 節
#
# 環境変数:
#   DOTFILES_TEST_DIR    テストを集める場所（既定は etc/test。ランナー自身のテストで使う）
#   DOTFILES_TEST_JOBS   同時に実行するファイルの数（既定は CPU の数。1 なら、並んだ順に 1 つずつ実行する）
#   DOTFILES_TEST_DEPTH  ランナーの入れ子の深さ（ランナーが設定する）
#   TEST_SKIP_LOG        スキップの記録（ランナーが作り、テストへ渡す）

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが設定されていない場合は、スクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH/etc/lib/vital.sh"
. "$DOTPATH/etc/test/parallel_lib.sh"

ERR=0
export ERR
#
# -- END

# ランナーのテスト（runner_test.sh）がランナーを起動するため、2 段までは認める。
# それより深い実行は、テストが自分自身を呼び続けているとみなして止める。
case "${DOTFILES_TEST_DEPTH:-0}" in
    0) export DOTFILES_TEST_DEPTH=1 ;;
    1) export DOTFILES_TEST_DEPTH=2 ;;
    *)
        e_failure "ランナーの入れ子が深すぎるか、DOTFILES_TEST_DEPTH が不正です: $DOTFILES_TEST_DEPTH"
        exit 1
        ;;
esac

# 「make HOME=<パス> test」の HOME が、テストの中の make にコマンドライン変数として
# 伝わらないようにする（シェルで設定した一時 HOME より優先されてしまうため）
unset MAKEFLAGS MFLAGS MAKEOVERRIDES MAKELEVEL

TEST_DIR="${DOTFILES_TEST_DIR:-$DOTPATH/etc/test}"
N_FILES=0
FAILED=()
TIMES=()  # 1 件ごとに「秒数、タブ、ファイル名」
WORK=""   # 並行に実行するファイルの、出力とスキップの記録を置く場所

# in_session FILE: FILE を、端末から切り離したセッションで実行する。必ず & を付けて呼ぶ（戻らない）。
# 途中で止められたときに、子孫までまとめて止めるためと、対話の zsh を同時に起動すると、端末を取り合って
# 止まるためである。
# 裏のプロセスは INT と QUIT を無視して始まり、テストの trap が効かないので、既定の動作に戻す
in_session() {
    # shellcheck disable=SC2016
    exec perl -MPOSIX=setsid -e '
        $SIG{INT} = $SIG{QUIT} = "DEFAULT";
        setsid() or die "setsid: $!\n";
        exec { $ARGV[0] } @ARGV or die "exec: $!\n"' \
        bash "$1"
}

# skip_log_is_ok: 全体のスキップの記録を読める
skip_log_is_ok() { [ -f "$SKIP_LOG_FILE" ] && [ -r "$SKIP_LOG_FILE" ]; }

# run_test FILE: 実行権限の有無によらず bash で実行する。出力は解釈せずそのまま流す
run_test() {
    local start="$SECONDS" rc=0 log_ok=1

    e_header "テスト実行中: ${1##*/}"
    skip_log_is_ok || log_ok=0
    if has perl; then
        # 裏で実行して待つのは、待っている間もシグナルを受け取れるようにするため。
        # 標準入力は渡す（& だけでは /dev/null になる）。閉じられていれば /dev/null にする
        { : <&0; } 2>/dev/null || exec < /dev/null
        parallel_trap
        in_session "$1" <&0 &
        PARALLEL_PIDS=("$!")
        wait "$!" || rc=$?
        PARALLEL_PIDS=()
        trap - TERM HUP
    else
        bash "$1" || rc=$?
    fi
    # 前のファイルが記録を壊していたときは、このファイルの失敗にはしない
    if [ "$log_ok" -eq 1 ] && ! skip_log_is_ok; then
        e_failure "スキップの記録を読めなくなりました: $SKIP_LOG_FILE"
        rc=1
    fi
    record_result "$1" "$rc" $((SECONDS - start))
}

# record_result FILE RC SEC: 結果の行を表示し、集計のために覚える
record_result() {
    local name="${1##*/}"

    N_FILES=$((N_FILES + 1))
    if [ "$2" -eq 0 ]; then
        e_success "$name: 失敗なし（$3 秒）"
    else
        e_failure "$name: テストが失敗しました（$3 秒）"
        FAILED+=("$name")
        ERR=1
    fi
    TIMES+=("$3"$'\t'"$name")
}

# alone_reason FILE: 単独で実行するファイルなら、その理由を出力する。無ければ 1 を返す。
# テストのファイルに「# 単独で実行する: 理由」という行を書いて指定する
alone_reason() {
    local line
    line="$(grep -m 1 '^# 単独で実行する: ' "$1")" || return 1
    printf '%s\n' "${line#*: }"
}

# start_parallel N: POOL の N 番目のファイルを裏で実行する（parallel_run から呼ぶ）
POOL=()
start_parallel() {
    : > "$WORK/$1.skip"
    TEST_SKIP_LOG="$WORK/$1.skip" in_session "${POOL[$1]}" > "$WORK/$1.out" 2>&1 < /dev/null &
    PARALLEL_PID=$!
}

# show_parallel N RC SEC: 終わったファイルの出力をまとめて表示し、スキップの記録を全体の記録に足す。
# どちらかができなければ、結果を確かめられないので、そのファイルを失敗にする
show_parallel() {
    local file="${POOL[$1]}" rc="$2"
    e_header "テスト実行中: ${file##*/}"
    if ! cat "$WORK/$1.out"; then
        e_failure "出力を表示できません: $WORK/$1.out"
        rc=1
    fi
    if [ ! -f "$WORK/$1.skip" ] || [ ! -r "$WORK/$1.skip" ]; then
        e_failure "スキップの記録を読めません: $WORK/$1.skip"
        rc=1
    elif ! cat "$WORK/$1.skip" >> "$SKIP_LOG_FILE"; then
        e_failure "スキップの記録を、全体の記録に足せません: $SKIP_LOG_FILE"
        rc=1
    fi
    record_result "$file" "$rc" "$3"
}

# run_files FILE...: 同時に実行してよいファイルを並行に実行し、そのあとで残りを 1 つずつ実行する。
# 表示の順は、どちらの中でも、渡された順である
run_files() {
    local file reason alone=()

    if [ "$PARALLEL_JOBS" -gt 1 ] && ! has perl; then
        e_warning "perl が無いため、テストを 1 つずつ実行します"
        PARALLEL_JOBS=1
    fi
    if [ "$PARALLEL_JOBS" -eq 1 ]; then
        # テストの中で並行に実行するもの（deploy_test.sh）にも伝える
        export DOTFILES_TEST_JOBS=1
        for file in "$@"; do
            run_test "$file"
        done
        return 0
    fi

    echo "同時に実行する数: ${PARALLEL_JOBS}（DOTFILES_TEST_JOBS で変えられます）"
    for file in "$@"; do
        if reason="$(alone_reason "$file")"; then
            [ "${#alone[@]}" -gt 0 ] || echo "あとで 1 つずつ実行するテスト:"
            echo "  - ${file##*/}: $reason"
            alone+=("$file")
        else
            POOL+=("$file")
        fi
    done
    if [ "${#POOL[@]}" -gt 0 ]; then
        parallel_run "${#POOL[@]}" start_parallel show_parallel
    fi
    # bash 3.2 の set -u でも失敗しない書き方にする
    for file in ${alone[@]+"${alone[@]}"}; do
        run_test "$file"
    done
}

# 動いているテストを止め、自分が作ったものだけを消す
cleanup_runner() {
    parallel_stop
    rm -f "$SKIP_LOG_FILE"
    if [ -n "$WORK" ] && [ -d "$WORK" ]; then
        rm -rf "${WORK:?}"
    fi
}

# テスト結果の集計
report() {
    local n_skip=0 skips="" file label reason name sec

    if skip_log_is_ok; then
        while IFS=$'\t' read -r file label reason; do
            n_skip=$((n_skip + 1))
            skips="${skips}    - ${file}: ${label}: ${reason}"$'\n'
        done < "$SKIP_LOG_FILE"
    else
        e_failure "スキップの記録を読めません: $SKIP_LOG_FILE"
        ERR=1
    fi

    e_header "テスト結果の集計"
    echo "  実行したファイル: $N_FILES"
    echo "  失敗したファイル: ${#FAILED[@]}"
    for name in "${FAILED[@]}"; do
        echo "    - $name"
    done
    echo "  スキップした検査: $n_skip 件"
    printf '%s' "$skips"
    echo "  時間のかかったファイル（上位 5 件）:"
    while IFS=$'\t' read -r sec name; do
        echo "    - ${name}: ${sec} 秒"
    done < <(printf '%s\n' "${TIMES[@]}" | env LC_ALL=C sort -k1,1nr -k2 | awk 'NR <= 5')

    if [ "$ERR" -ne 0 ]; then
        e_failure "一部のテストが失敗しました"
    elif [ "$n_skip" -gt 0 ]; then
        e_warning "失敗したテストはありません（スキップ: $n_skip 件）"
    else
        e_success "すべてのテストが成功しました"
    fi
}

main() {
    local os file files=()
    os="$(get_os)"

    if [ ! -d "$TEST_DIR" ]; then
        e_failure "テストの置き場所がありません: $TEST_DIR"
        exit 1
    fi

    # 共通のテストと、OS 固有のテストを集める（OS 固有のものは無くてもよい）
    for file in "$TEST_DIR"/*_test.sh "$TEST_DIR/$os"/*_test.sh; do
        if [ -f "$file" ]; then
            files+=("$file")
        fi
    done
    if [ "${#files[@]}" -eq 0 ]; then
        e_failure "テストファイルが 1 つもありません: $TEST_DIR"
        exit 1
    fi

    echo "実行するテスト（OS: ${os}）:"
    for file in "${files[@]}"; do
        echo "  - ${file#"$TEST_DIR"/}"
    done
    run_files "${files[@]}"
    report
}

parallel_jobs || exit 1

# スキップの記録。親から渡されたものは使わず、必ず自分専用に作る
if ! SKIP_LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/dotfiles-skip.XXXXXXXX")"; then
    e_failure "スキップの記録を作れません"
    exit 1
fi
case "$SKIP_LOG_FILE" in
    /*) ;;
    *) SKIP_LOG_FILE="$PWD/$SKIP_LOG_FILE" ;;
esac
readonly SKIP_LOG_FILE
trap cleanup_runner EXIT
if ! WORK="$(mktemp -d "$SKIP_LOG_FILE.d.XXXXXXXX")"; then
    e_failure "テストの出力を置く場所を作れません"
    exit 1
fi
readonly WORK
export TEST_SKIP_LOG="$SKIP_LOG_FILE"

main
cleanup_runner
exit "$ERR"
