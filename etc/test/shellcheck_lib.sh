#!/bin/bash
# ShellCheck の除外ルールと判定。source して使う。
# 設計: docs/design/03b-test-runner.md 3.5 節

SHELLCHECK_RULES=(
    -e SC1090  # Can't follow non-constant source
    -e SC1091  # Not following
    -e SC2006  # Use $(..) instead of legacy `..`
    -e SC2086  # Double quote to prevent globbing and word splitting
    -e SC2088  # Tilde does not expand in quotes (intentional in display messages)
    -e SC2155  # Declare and assign separately to avoid masking return values
)

# 判定: shellcheck_judge FILE
# （コメントを関数名で始めると、ShellCheck への指示と解釈されて構文エラーになる）
# 判定を 1 語（ok、warning、error、abnormal）で標準出力に返す。指摘の内容は標準エラーに
# 出す。出力の文字列ではなく終了コード（0: 指摘なし、1: 指摘あり、2 以上: 異常）で決める。
shellcheck_judge() {
    local output rc=0
    output="$(shellcheck "${SHELLCHECK_RULES[@]}" "$1" 2>&1)" || rc=$?
    if [ "$rc" -eq 0 ]; then
        echo ok
        return 0
    fi
    printf '%s\n' "$output" >&2
    if [ "$rc" -ne 1 ]; then
        echo abnormal
        return 0
    fi

    rc=0
    output="$(shellcheck "${SHELLCHECK_RULES[@]}" --severity=error "$1" 2>&1)" || rc=$?
    case "$rc" in
        0) echo warning ;;
        1) echo error ;;
        *)
            printf '%s\n' "$output" >&2
            echo abnormal
            ;;
    esac
}
