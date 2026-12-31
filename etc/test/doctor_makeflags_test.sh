#!/bin/bash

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

# X-05（docs/design/03b-test-runner.md 4.3 節）。引数は、doctor_test.sh にそのまま渡す。
# 時間の上限を確かめる検査については、doctor_time_test.sh が、unit20 を渡して実行する

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
export HOME="$TEST_HOME"

cleanup_doctor_makeflags_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "${TEST_HOME:?}"
    fi
}
trap cleanup_doctor_makeflags_test EXIT

OUT=""
ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }
# check DESCRIPTION CMD...: CMD が成功すれば合格
check() {
    local desc="$1"; shift
    if "$@"; then
        ok "$desc"
    else
        ng "$desc: 満たされていない"
        printf '%s\n' "$OUT" | e_indent
    fi
}

x05() {
    e_header "X-05: doctor_test.sh が MAKEFLAGS で指定された HOME に触れない"
    local other rc=0 before after
    new_tmp_dir; other="$NEW_DIR"
    echo "keep" > "$other/.zshrc"
    mkdir "$other/bin"
    echo "keep" > "$other/bin/mark"
    makeflags_for_home "$other" || return 0
    before="$(list_tree "$other")"
    remember_repo
    OUT="$(env -u TEST_SKIP_LOG MAKEFLAGS="$MAKEFLAGS_HOME" \
        bash "$DOTPATH/etc/test/doctor_test.sh" "$@" 2>&1)" || rc=$?
    after="$(list_tree "$other")"
    check "終了コード 0" [ "$rc" -eq 0 ]
    check "指定したディレクトリの一覧が変わらない" [ "$before" = "$after" ]
    check "~/.zshrc の目印が変わらない" has_content "$other/.zshrc" "keep"
    check "~/bin の目印が変わらない" has_content "$other/bin/mark" "keep"
    check "リポジトリが変わらない" repo_is_unchanged
}

x05 "$@"

if [ "$ERR" -eq 0 ]; then
    e_success "すべての検査が成功しました"
else
    e_failure "一部の検査が失敗しました"
fi
cleanup_doctor_makeflags_test
exit "$ERR"
