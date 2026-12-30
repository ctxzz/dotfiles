#!/bin/bash

# make test のランナー。設計: docs/design/03b-test-runner.md 3.3 節
#
# 環境変数:
#   DOTFILES_TEST_DIR    テストを集める場所（既定は etc/test。ランナー自身のテストで使う）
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

# run_test FILE: 実行権限の有無によらず bash で実行する。出力は解釈せずそのまま流す
run_test() {
    local name="${1##*/}" start="$SECONDS" sec

    e_header "テスト実行中: $name"
    N_FILES=$((N_FILES + 1))
    if bash "$1"; then
        sec=$((SECONDS - start))
        e_success "$name: 失敗なし（${sec} 秒）"
    else
        sec=$((SECONDS - start))
        e_failure "$name: テストが失敗しました（${sec} 秒）"
        FAILED+=("$name")
        ERR=1
    fi
    TIMES+=("${sec}"$'\t'"$name")
}

# 自分が作った記録だけを消す
cleanup_skip_log() {
    rm -f "$SKIP_LOG_FILE"
}

# テスト結果の集計
report() {
    local n_skip=0 skips="" file label reason name sec

    if [ -f "$SKIP_LOG_FILE" ] && [ -r "$SKIP_LOG_FILE" ]; then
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
    done < <(printf '%s\n' "${TIMES[@]}" | LC_ALL=C sort -k1,1nr -k2 | awk 'NR <= 5')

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
    for file in "${files[@]}"; do
        run_test "$file"
    done
    report
}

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
trap cleanup_skip_log EXIT
export TEST_SKIP_LOG="$SKIP_LOG_FILE"

main
cleanup_skip_log
exit "$ERR"
