#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh
. "$DOTPATH"/etc/test/shellcheck_lib.sh

ERR=0
export ERR
#
# -- END

# ShellCheck の判定（shellcheck_judge）のテスト。
# 番号（C-NN）は docs/design/03b-test-runner.md 4.2 節に対応する。

test_require shellcheck "ShellCheck の判定" || exit "$ERR"

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME

cleanup_judge_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_judge_test EXIT

# expect_judge ID FILE WANT [CODE]
# 標準出力が WANT の 1 語だけで、標準エラーに CODE が出ていることを確かめる
expect_judge() {
    local id="$1" file="$2" want="$3" code="${4:-}" got err="$TEST_HOME/stderr"
    got="$(shellcheck_judge "$file" 2> "$err")" || got="(終了コード $?)"
    if [ "$got" != "$want" ]; then
        e_failure "$id: 判定が「${got}」（期待「${want}」）"
        e_indent < "$err"
        ERR=1
    elif ! contains "$(cat "$err")" "$code"; then
        e_failure "$id: 指摘の内容に $code が無い"
        e_indent < "$err"
        ERR=1
    else
        e_success "$id: $want"
    fi
}

unit1() {
    e_header "C-01 〜 C-05: ShellCheck の判定"
    cat > "$TEST_HOME/ok.sh" <<'SCRIPT'
#!/bin/bash
echo "ok"
SCRIPT
    cat > "$TEST_HOME/warning.sh" <<'SCRIPT'
#!/bin/bash
unused=1
SCRIPT
    cat > "$TEST_HOME/error.sh" <<'SCRIPT'
#!/bin/bash
echo $@
SCRIPT
    cat > "$TEST_HOME/both.sh" <<'SCRIPT'
#!/bin/bash
unused=1
echo $@
SCRIPT
    expect_judge "C-01 指摘なし" "$TEST_HOME/ok.sh" ok
    expect_judge "C-02 warning だけ" "$TEST_HOME/warning.sh" warning SC2034
    expect_judge "C-03 error だけ" "$TEST_HOME/error.sh" error SC2068
    expect_judge "C-04 warning と error" "$TEST_HOME/both.sh" error SC2034
    expect_judge "C-05 存在しないファイル" "$TEST_HOME/none.sh" abnormal none.sh
}

unit1
cleanup_judge_test
exit "$ERR"
