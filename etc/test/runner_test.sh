#!/bin/bash
# 単独で実行する: 所要時間の順を確かめるためと、中でランナーを並行に動かすため（N-17 〜 N-22）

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

# ランナー（test.sh）と test_lib.sh のテスト。
# 番号（N-NN）は docs/design/03b-test-runner.md 4.1 節に対応する。
# 一時ディレクトリに小さなテストを置き、DOTFILES_TEST_DIR をそこへ向けて起動する。
# DOTFILES_TEST_DIR を渡し忘れると、ランナーがこのファイル自身を実行してしまう。

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME

cleanup_runner_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_runner_test EXIT

DIR=""      # 小さなテストを置く場所
LOG_DIR=""  # ランナーが記録を作る場所（TMPDIR）
OUT=""      # ランナーの出力の全体
SUMMARY=""  # そのうち集計の部分
RC=0

ok() {
    e_success "$1"
}

ng() {
    e_failure "$1"
    printf '%s\n' "$OUT" | e_indent
    ERR=1
}

# check DESCRIPTION CMD...: CMD が成功すれば合格
check() {
    local desc="$1"; shift
    if "$@"; then
        ok "$desc"
    else
        ng "$desc: 満たされていない"
    fi
}

setup_dirs() {
    new_tmp_dir; DIR="$NEW_DIR"
    new_tmp_dir; LOG_DIR="$NEW_DIR"
}

# put NAME: 標準入力の内容で、実行権限の無いファイルを DIR に作る。
# 先頭に、既存のテストと同じ準備と、実行された目印（NAME.ran）を残す処理を加える。
put() {
    {
        cat <<'HEAD'
trap 'echo Error: $0: stopped; exit 1' ERR INT
. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
ERR=0
export ERR
: > "$0.ran"
HEAD
        cat
    } > "$DIR/$1"
    chmod 644 "$DIR/$1"
}

put_pass() { put "$1" < /dev/null; }
put_fail() { echo "exit 1" | put "$1"; }
put_skip() {
    put "$1" <<'BODY'
printf '%s\n' "$TEST_SKIP_LOG" > "$0.log"
test_skip "ラベル" "理由"
exit "$ERR"
BODY
}
# 既存のテストと同じく、main から呼ぶ unit の最後で、前提のコマンドが無い
put_require() {
    put "$1" <<'BODY'
unit1() { e_success "unit1"; }
unit2() {
    test_require no-such-command-for-test "検査" || return 0
    e_success "unit2"
}
main() {
    unit1
    unit2
}
main
exit "$ERR"
BODY
}

# run_runner [NAME=VALUE...]: DIR のテストを、入れ子のランナーで実行する。
# 深さは、親のランナーがあればその値を引き継ぐ。固定すると、DOTFILES_TEST_DIR を
# 渡し忘れたときに深さが毎回戻り、繰り返しが止まらない。
run_runner() {
    RC=0
    OUT="$(env -u TEST_SKIP_LOG -u CI DOTFILES_TEST_DEPTH="${DOTFILES_TEST_DEPTH:-1}" DOTFILES_TEST_DIR="$DIR" \
        TMPDIR="$LOG_DIR" "$@" bash "$DOTPATH/etc/test/test.sh" 2>&1)" || RC=$?
    case "$OUT" in
        *テスト結果の集計*) SUMMARY="${OUT#*テスト結果の集計}" ;;
        *) SUMMARY="" ;;
    esac
}

unit1() {
    e_header "N-01, N-02: 成功と失敗の集計"
    setup_dirs
    put_pass a_test.sh
    put_pass b_test.sh
    run_runner
    check "N-01: 終了コード 0" [ "$RC" -eq 0 ]
    check "N-01: 実行したファイルは 2" contains "$SUMMARY" "実行したファイル: 2"
    check "N-01: 失敗したファイルは 0" contains "$SUMMARY" "失敗したファイル: 0"
    check "N-01: 成功と表示する" contains "$SUMMARY" "すべてのテストが成功しました"
    check "N-10: 成功のあと、記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]

    put_fail b_test.sh
    run_runner
    check "N-02: 終了コード 1" [ "$RC" -eq 1 ]
    check "N-02: 実行したファイルは 2" contains "$SUMMARY" "実行したファイル: 2"
    check "N-02: 失敗したファイルは 1" contains "$SUMMARY" "失敗したファイル: 1"
    check "N-02: 失敗したファイルの名前が出る" contains "$SUMMARY" "- b_test.sh"
    check "N-10: 失敗のあと、記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]
}

unit2() {
    e_header "N-03, N-04: 実行権限の無いファイル"
    setup_dirs
    put_pass a_test.sh
    check "N-03: 前提: 実行権限が無い" [ ! -x "$DIR/a_test.sh" ]
    run_runner
    check "N-03: 終了コード 0" [ "$RC" -eq 0 ]
    check "N-03: 実行される" [ -f "$DIR/a_test.sh.ran" ]
    put_fail a_test.sh
    run_runner
    check "N-04: 終了コード 1" [ "$RC" -eq 1 ]
}

unit3() {
    e_header "N-05: スキップの記録"
    local log
    setup_dirs
    put_skip a_test.sh
    run_runner
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "1 件と数える" contains "$SUMMARY" "スキップした検査: 1 件"
    check "ファイル名、ラベル、理由が出る" contains "$SUMMARY" "- a_test.sh: ラベル: 理由"
    check "失敗なしと、スキップの件数を表示する" \
        contains "$SUMMARY" "失敗したテストはありません（スキップ: 1 件）"
    check "すべて成功とは表示しない" [ "${SUMMARY#*すべてのテストが成功}" = "$SUMMARY" ]
    log="$(cat "$DIR/a_test.sh.log")"
    check "N-10: 記録は TMPDIR に作られていた" contains "$log" "$LOG_DIR/"
    check "N-10: 記録が残らない" is_absent "$log"

    put a_test.sh <<'BODY'
test_skip $'ラ\tベ\nル' $'理\t由\nあり'
exit "$ERR"
BODY
    run_runner
    check "タブと改行があっても 1 件と数える" contains "$SUMMARY" "スキップした検査: 1 件"
    check "タブと改行は空白になる" contains "$SUMMARY" "- a_test.sh: ラ ベ ル: 理 由 あり"
}

unit4() {
    e_header "N-06, N-07: test_require"
    setup_dirs
    put_require a_test.sh
    run_runner
    check "N-06: 手元では終了コード 0" [ "$RC" -eq 0 ]
    check "N-06: スキップと数える" contains "$SUMMARY" "スキップした検査: 1 件"
    run_runner CI=true
    check "N-07: CI では終了コード 1" [ "$RC" -eq 1 ]
    check "N-07: 失敗したファイルは 1" contains "$SUMMARY" "失敗したファイル: 1"
    check "N-07: スキップと数えない" contains "$SUMMARY" "スキップした検査: 0 件"

    put a_test.sh <<'BODY'
test_require no-such-command-for-test "全体" || exit "$ERR"
: > "$0.after"
BODY
    run_runner
    check "ファイル全体: 手元では終了コード 0" [ "$RC" -eq 0 ]
    run_runner CI=true
    check "ファイル全体: CI では終了コード 1" [ "$RC" -eq 1 ]
    check "ファイル全体: 以降を実行しない" is_absent "$DIR/a_test.sh.after"
}

unit5() {
    e_header "N-08: MAKEFLAGS を引き継がない"
    setup_dirs
    put a_test.sh <<'BODY'
echo "MAKEFLAGS=[${MAKEFLAGS:-}]"
BODY
    run_runner MAKEFLAGS="HOME=/nonexistent"
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "値が空" contains "$OUT" "MAKEFLAGS=[]"
}

unit6() {
    e_header "N-09: 対象の確認"
    local os
    os="$(get_os)"
    setup_dirs
    put_pass a_test.sh
    run_runner
    check "N-09a: OS 別のディレクトリが無くても終了コード 0" [ "$RC" -eq 0 ]
    check "N-09a: 展開されないパターンを表示しない" [ "${OUT#*\*_test.sh}" = "$OUT" ]
    mkdir "$DIR/$os" "$DIR/other"
    put_pass "$os/b_test.sh"
    put_fail "other/c_test.sh"
    run_runner
    check "OS 別のテストも実行する" contains "$SUMMARY" "実行したファイル: 2"
    check "ほかの OS のテストは実行しない" is_absent "$DIR/other/c_test.sh.ran"

    setup_dirs
    run_runner
    check "N-09c: テストが 1 つも無ければ終了コード 1" [ "$RC" -eq 1 ]
    check "N-09c: 理由が出る" contains "$OUT" "テストファイルが 1 つもありません"
    DIR="$DIR/none"
    run_runner
    check "N-09b: 置き場所が無ければ終了コード 1" [ "$RC" -eq 1 ]
    check "N-09b: 理由が出る" contains "$OUT" "テストの置き場所がありません"
    check "N-10: 記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]
}

unit7() {
    e_header "記録を扱えない場合"
    setup_dirs
    put_pass a_test.sh
    run_runner TMPDIR="$LOG_DIR/none"
    check "記録を作れなければ終了コード 1" [ "$RC" -eq 1 ]
    check "記録を作れなければ、テストを実行しない" is_absent "$DIR/a_test.sh.ran"

    put a_test.sh <<'BODY'
rm -f "$TEST_SKIP_LOG"
BODY
    run_runner
    check "記録を読めなければ終了コード 1" [ "$RC" -eq 1 ]
    check "記録を読めなければ理由が出る" contains "$OUT" "スキップの記録を読めません"
}

unit8() {
    e_header "N-11: 記録から切り離した再実行"
    setup_dirs
    # ランナーに集められないよう、*_test.sh ではない名前にする
    put again.sh <<'BODY'
test_skip "再実行" "子の理由"
BODY
    put a_test.sh <<'BODY'
env -u TEST_SKIP_LOG bash "${0%/*}/again.sh"
BODY
    run_runner
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "前提: 再実行した側がスキップを表示した" contains "$OUT" "SKIP: 再実行: 子の理由"
    check "集計に入らない" contains "$SUMMARY" "スキップした検査: 0 件"
}

unit9() {
    e_header "N-12: 入れ子のランナーの記録"
    local parent child tab=$'\t'
    setup_dirs
    # 使用中の本物の記録は使わず、検証用の親の記録を用意する
    parent="$TEST_HOME/parent.log"
    : > "$parent"
    put parent.sh <<'BODY'
test_skip "親" "親の理由"
BODY
    put_skip a_test.sh
    OUT="$(TEST_SKIP_LOG="$parent" bash "$DIR/parent.sh" 2>&1)" || ng "親の記録を作れない"
    run_runner TEST_SKIP_LOG="$parent"
    child="$(cat "$DIR/a_test.sh.log")"
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "子は別の記録を使う" [ "$child" != "$parent" ]
    check "子の集計には子のスキップだけが出る" contains "$SUMMARY" "スキップした検査: 1 件"
    check "子の集計に子のスキップが出る" contains "$SUMMARY" "- a_test.sh: ラベル: 理由"
    check "親の記録は残り、親のスキップだけがある" \
        has_content "$parent" "parent.sh${tab}親${tab}親の理由"
    check "子の記録は残らない" is_absent "$child"
}

unit10() {
    e_header "N-13: 入れ子の深さの制限"
    local depth parent="$TEST_HOME/depth.log"
    setup_dirs
    put_skip a_test.sh
    echo "keep" > "$parent"
    for depth in 2 3 -1 1x; do
        run_runner DOTFILES_TEST_DEPTH="$depth" TEST_SKIP_LOG="$parent"
        check "$depth: 終了コード 1" [ "$RC" -eq 1 ]
        check "$depth: 理由が出る" contains "$OUT" "DOTFILES_TEST_DEPTH"
        check "$depth: テストを実行しない" is_absent "$DIR/a_test.sh.ran"
        check "$depth: 親の記録が変わらない" has_content "$parent" "keep"
        check "$depth: 記録を作らない" [ "$(list_tree "$LOG_DIR")" = "." ]
    done
    run_runner DOTFILES_TEST_DEPTH=0
    check "0: 終了コード 0" [ "$RC" -eq 0 ]
}

unit11() {
    e_header "N-14: スキップを記録できない場合"
    setup_dirs
    put_skip a_test.sh
    RC=0
    OUT="$(TEST_SKIP_LOG="$DIR/none/skip.log" bash "$DIR/a_test.sh" 2>&1)" || RC=$?
    check "終了コード 1" [ "$RC" -eq 1 ]
    check "理由が出る" contains "$OUT" "スキップを記録できません"
    RC=0
    OUT="$(env -u TEST_SKIP_LOG bash "$DIR/a_test.sh" 2>&1)" || RC=$?
    check "記録が未設定なら、表示だけして終了コード 0" [ "$RC" -eq 0 ]
    check "記録が未設定でも表示する" contains "$OUT" "SKIP: ラベル: 理由"
}

unit12() {
    e_header "N-15: 記録が途中で削除された場合"
    local log
    setup_dirs
    log="$LOG_DIR/skip.log"
    put a_test.sh <<'BODY'
test_skip A first
rm -f "$TEST_SKIP_LOG"
test_skip B second
exit "$ERR"
BODY
    : > "$log"
    RC=0
    OUT="$(TEST_SKIP_LOG="$log" bash "$DIR/a_test.sh" 2>&1)" || RC=$?
    check "終了コード 1" [ "$RC" -eq 1 ]
    check "理由が出る" contains "$OUT" "スキップを記録できません（記録のファイルがありません）: $log"
    check "記録が作り直されない" is_absent "$log"
    run_runner
    check "ランナーの終了コードも 1" [ "$RC" -eq 1 ]
}

unit13() {
    e_header "N-16: 呼び出し元の Git の変数、CDPATH、ZDOTDIR を、テストで使わない"
    local outer file line found=0
    setup_dirs
    put a_test.sh <<'BODY'
echo "GIT=[${!GIT_@}] CDPATH=[${CDPATH-なし}] ZDOTDIR=[${ZDOTDIR-なし}]"
BODY
    run_runner GIT_DIR=/nonexistent GIT_WORK_TREE=/nonexistent GIT_INDEX_FILE=/nonexistent CDPATH=/nonexistent ZDOTDIR=/nonexistent
    check "ランナーから: 終了コード 0" [ "$RC" -eq 0 ]
    check "ランナーから: 渡らない" contains "$OUT" "GIT=[] CDPATH=[なし] ZDOTDIR=[なし]"
    OUT="$(GIT_DIR=/nonexistent GIT_CONFIG_COUNT=0 CDPATH=/nonexistent ZDOTDIR=/nonexistent bash "$DIR/a_test.sh" 2>&1)" || :
    check "直接実行: 渡らない" contains "$OUT" "GIT=[] CDPATH=[なし] ZDOTDIR=[なし]"

    # DOTPATH が無いときは、相対パスの $0 から求める。CDPATH の先にも同じ名前の場所を置く
    new_tmp_dir; outer="$NEW_DIR"
    mkdir -p "$outer/etc/test"
    RC=0
    OUT="$(unset CDPATH; cd "$DOTPATH" && env -u DOTPATH -u TEST_SKIP_LOG CDPATH="$outer" TMPDIR="$LOG_DIR" \
        DOTFILES_TEST_DEPTH="${DOTFILES_TEST_DEPTH:-1}" DOTFILES_TEST_DIR="$DIR" bash etc/test/test.sh 2>&1)" || RC=$?
    check "CDPATH があっても、ランナーを相対パスで起動できる" [ "$RC" -eq 0 ]

    # 同じ書き方をするほかのファイル。podman や zsh が要るものもあるので、書き方を調べる
    while IFS= read -r file; do
        while IFS= read -r line; do
            found=$((found + 1))
            check "${file#"$DOTPATH"/}: 自分の場所を求めるときに CDPATH を使わない" contains "$line" "(unset CDPATH; cd "
        done < <(grep -F '$(dirname ' "$file" | grep -E '(^|[^[:alnum:]_])cd ' | grep -v "grep -F")
    done < <(find "$DOTPATH/etc/test" -type f -name '*.sh' | env LC_ALL=C sort)
    check "調べる行がある" [ "$found" -gt 0 ]
}

# listed_times: 集計の「時間のかかったファイル」に並ぶ名前を、順に空白で区切って出力する
listed_times() {
    printf '%s\n' "$SUMMARY" | sed -n '/時間のかかったファイル/,$s/^    - \([a-z]*_test\.sh\): [0-9][0-9]* 秒$/\1/p' | tr '\n' ' '
}

unit14() {
    e_header "N-17: ファイルごとの所要時間"
    local name
    setup_dirs
    for name in a b c d f; do put_pass "${name}_test.sh"; done
    # ほかより確実に長くなるように、2 秒待つ
    echo "sleep 2" | put e_test.sh
    printf '%s\n' 'sleep 4' 'exit 1' | put g_test.sh
    run_runner
    check "成功したファイルの結果の行に、秒数が出る" [ "$(printf '%s\n' "$OUT" | grep -c '_test\.sh: 失敗なし（[0-9][0-9]* 秒）')" -eq 6 ]
    check "失敗したファイルの結果の行に、秒数が出る" \
        [ "$(printf '%s\n' "$OUT" | grep -c 'g_test\.sh: テストが失敗しました（[1-9][0-9]* 秒）')" -eq 1 ]
    name="$(listed_times)"
    check "集計に 5 件だけ出る" [ "$(printf '%s' "$name" | wc -w)" -eq 5 ]
    check "長い順に並び、失敗したファイルも入る" [ "${name#g_test.sh e_test.sh }" != "$name" ]
}

# put_meet NAME OTHER COMMAND: OTHER が始まるまで待ってから、COMMAND を挟んで 3 行を出すテスト。
# 1 つずつ実行すると、相手が現れないので失敗する
put_meet() {
    put "$1" <<BODY
echo "$1 の 1 行目"
for ((n = 0; n < 100; n++)); do [ ! -f "\${0%/*}/$2.ran" ] || break; sleep 0.1; done
[ -f "\${0%/*}/$2.ran" ] || exit 1
$3
echo "$1 の 2 行目" >&2
echo "$1 の 3 行目"
BODY
}
# plain_out: 色の制御文字を除いた OUT
plain_out() { printf '%s\n' "$OUT" | sed $'s/\033\\[[0-9;]*m//g'; }

unit15() {
    e_header "N-18: 同時に実行しても、出力が混ざらず、順が変わらない"
    local want
    setup_dirs
    # a のほうが遅く終わる
    put_meet a_test.sh b_test.sh "sleep 1"
    put_meet b_test.sh a_test.sh ""
    run_runner DOTFILES_TEST_JOBS=2
    check "終了コード 0（2 つが同時に動いた）" [ "$RC" -eq 0 ]
    want="$(printf '==> テスト実行中: %s\n%s の 1 行目\n%s の 2 行目\n%s の 3 行目\n' \
        a_test.sh a_test.sh a_test.sh a_test.sh b_test.sh b_test.sh b_test.sh b_test.sh)"
    check "ファイルごとにまとまり、並んだ順に出る" [ "$(plain_out | grep -E '実行中|行目')" = "$want" ]

    put_skip a_test.sh
    put b_test.sh <<'BODY'
test_skip "b のラベル" "b の理由"
BODY
    run_runner DOTFILES_TEST_JOBS=2
    check "スキップは、並んだ順に集まる" contains "$SUMMARY" \
        $'2 件\n    - a_test.sh: ラベル: 理由\n    - b_test.sh: b のラベル: b の理由\n'
    check "記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]
}

unit16() {
    e_header "N-19: 同時に実行したときの失敗"
    setup_dirs
    put_pass a_test.sh
    put_fail b_test.sh
    echo 'kill -KILL $$' | put c_test.sh
    put_pass d_test.sh
    run_runner DOTFILES_TEST_JOBS=3
    check "終了コード 1" [ "$RC" -eq 1 ]
    check "すべて実行する" contains "$SUMMARY" "実行したファイル: 4"
    check "失敗したファイルが、強制終了したものも含めて、一覧に出る" \
        contains "$SUMMARY" "失敗したファイル: 2"$'\n'"    - b_test.sh"$'\n'"    - c_test.sh"$'\n'"  スキップ"
}

# put_order NAME [HEAD]: 始まりと終わりを DIR/order に書く。HEAD はファイルの初めに足す行
put_order() {
    put "$1" <<BODY
${2:-}
echo "$1 始" >> "\${0%/*}/order"
sleep 0.3
echo "$1 終" >> "\${0%/*}/order"
BODY
}
in_turn() { printf '%s 始\n%s 終\n' "$1" "$1" "$2" "$2" "$3" "$3"; }

unit17() {
    e_header "N-20: 1 つずつ実行する場合"
    local alone="# 単独で実行する: 時間を計るため" value
    setup_dirs
    put_order a_test.sh "$alone"
    put_order b_test.sh
    put_order c_test.sh
    run_runner DOTFILES_TEST_JOBS=1
    check "1 にすると、並んだ順に 1 つずつ実行する" [ "$(cat "$DIR/order")" = "$(in_turn a_test.sh b_test.sh c_test.sh)" ]
    check "1 にすると、並行に実行するときの表示が出ない" [ "${OUT#*同時に実行する数}" = "$OUT" ]

    rm "$DIR/order"
    run_runner DOTFILES_TEST_JOBS=3
    check "単独で実行するファイルは、ほかが終わってから実行する" \
        [ "$(tail -n 2 "$DIR/order")" = $'a_test.sh 始\na_test.sh 終' ]
    check "理由が出る" contains "$OUT" "  - a_test.sh: 時間を計るため"
    check "すべて実行する" contains "$SUMMARY" "実行したファイル: 3"

    put a_test.sh <<'BODY'
rm -f "$TEST_SKIP_LOG"
BODY
    run_runner DOTFILES_TEST_JOBS=1
    check "1 のときも、記録を読めなければ終了コード 1" [ "$RC" -eq 1 ]

    rm "$DIR/a_test.sh.ran"
    for value in 0 -1 01 2x 1000 " "; do
        run_runner DOTFILES_TEST_JOBS="$value"
        check "「${value}」: 理由を出して、終了コード 1" [ "$RC:${OUT#*DOTFILES_TEST_JOBS は}" != "1:$OUT" ]
        check "「${value}」: テストを実行しない" is_absent "$DIR/a_test.sh.ran"
    done
}

# is_gone PID: 10 秒以内にいなくなれば 0
is_gone() {
    local n
    for ((n = 0; n < 100; n++)); do
        case "$(ps -o stat= -p "$1" 2>/dev/null)" in ""|Z*) return 0 ;; esac
        sleep 0.1
    done
    return 1
}

# put_child NAME [TRAP]: 自分と子の番号を NAME.pid と NAME.child に書いて、待ち続けるテスト。
# TRAP は、子が初めに実行するコマンド
put_child() {
    put "$1" <<BODY
trap 'echo x > "\$0.cleaned"' EXIT
echo \$\$ > "\$0.pid"
sh -c '${2:-:}; echo \$\$ > "\$1.new"; mv "\$1.new" "\$1.child"; exec sleep 60' - "\$0"
BODY
}

# interrupt JOBS CMD...: CMD でランナーを始め、すべてのテストの子が動いたら、CMD のプロセスにだけ TERM を送る。
# 終わるまでの秒数を SEC に入れる
SEC=0
interrupt() {
    local jobs="$1" pid n file ready; shift
    env -u TEST_SKIP_LOG DOTFILES_TEST_DEPTH="${DOTFILES_TEST_DEPTH:-1}" DOTFILES_TEST_DIR="$DIR" \
        DOTFILES_TEST_JOBS="$jobs" TMPDIR="$LOG_DIR" "$@" > "$DIR/out" 2>&1 &
    pid=$!
    for ((n = 0; n < 100; n++)); do
        ready=1
        for file in "$DIR"/*_test.sh; do [ -f "$file.child" ] || ready=0; done
        [ "$ready" -eq 0 ] || break
        sleep 0.1
    done
    SEC="$SECONDS"
    kill -TERM "$pid"
    RC=0
    wait "$pid" || RC=$?
    SEC=$((SECONDS - SEC))
    OUT="$(cat "$DIR/out")"
    check "終了コードが 0 でない" [ "$RC" -ne 0 ]
}

unit18() {
    e_header "N-21: 途中で止めたら、同時に実行しているテストを、子孫まで止める"
    local name jobs
    setup_dirs
    put_child a_test.sh
    # deploy_test.sh と同じく、テストの中でも並行に実行していて、それを止めてから後片付けをする
    put b_test.sh <<'BODY'
. "$DOTPATH/etc/test/parallel_lib.sh"
trap 'parallel_stop; echo x > "$0.cleaned"' EXIT
start() {
    set -m
    sh -c 'echo $$ > "$1.new"; mv "$1.new" "$1.child"; exec sleep 60' - "$0" &
    PARALLEL_PID=$!
    set +m
}
parallel_run 1 start :
BODY
    interrupt 2 bash "$DOTPATH/etc/test/test.sh"
    for name in a b; do
        check "$name: 孫のプロセスが残らない" is_gone "$(cat "$DIR/${name}_test.sh.child")"
        check "$name: 自分の後片付けをしている" [ -f "$DIR/${name}_test.sh.cleaned" ]
    done
    check "記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]

    for jobs in 2 1; do
        e_header "N-21: make にだけ TERM を送る（同時に実行する数: ${jobs}）"
        setup_dirs
        put_child a_test.sh
        interrupt "$jobs" make -C "$DOTPATH" test
        # ランナーが make より長く残れば、記録も残る
        check "記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]
        check "テストのプロセスが残らない" is_gone "$(cat "$DIR/a_test.sh.pid")"
        check "孫のプロセスが残らない" is_gone "$(cat "$DIR/a_test.sh.child")"
        check "10 秒を待たずに終わる（${SEC} 秒）" [ "$SEC" -lt 8 ]
    done

    e_header "N-21: TERM を無視する孫を、強制終了する"
    setup_dirs
    put_child a_test.sh 'trap "" TERM'
    interrupt 2 bash "$DOTPATH/etc/test/test.sh"
    check "テストは、自分の後片付けをして先に終わる" [ -f "$DIR/a_test.sh.cleaned" ]
    check "孫のプロセスが残らない" is_gone "$(cat "$DIR/a_test.sh.child")"
    check "記録が残らない" [ "$(list_tree "$LOG_DIR")" = "." ]
}

# broken_case LABEL JOBS BODY: BODY が出力や記録を壊したら、そのファイルが失敗になる
broken_case() {
    setup_dirs
    printf '%s\n' "$3" | put a_test.sh
    run_runner DOTFILES_TEST_JOBS="$2"
    check "$1: 終了コード 1" [ "$RC" -eq 1 ]
    check "$1: 失敗したファイルの一覧に出る" contains "$SUMMARY" "失敗したファイル: 1"$'\n'"    - a_test.sh"
}

unit19() {
    e_header "N-22: 出力やスキップの記録を読み書きできなければ、そのファイルを失敗にする"
    if [ "$(id -u)" -eq 0 ]; then
        test_skip "N-22: 読み書きできない記録" "root は、権限に関係なく読み書きできます"
        return 0
    fi
    broken_case "全体の記録に足せない" 2 'echo skip >> "$TEST_SKIP_LOG"; chmod 400 "${TEST_SKIP_LOG%.d.*}"'
    broken_case "出力を読めない" 2 'chmod 000 "${TEST_SKIP_LOG%.skip}.out"'
    broken_case "個別の記録を読めない" 2 'chmod 000 "$TEST_SKIP_LOG"'
    broken_case "1 つずつ実行して、記録を読めない" 1 'chmod 000 "$TEST_SKIP_LOG"'
}

# テストの実行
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
    unit17
    unit18
    unit19

    if [ "$ERR" -eq 0 ]; then
        e_success "すべてのランナーのテストが成功しました"
    else
        e_failure "一部のランナーのテストが失敗しました"
    fi
}

main
cleanup_runner_test
exit "$ERR"
