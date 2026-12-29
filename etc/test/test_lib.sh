#!/bin/bash
# テストのスキップを記録する共通関数。source して使う。
# etc/lib/vital.sh を先に読み込み、ERR=0 を設定してから呼ぶこと。
# 設計: docs/design/03b-test-runner.md 3.1 節
#
# どちらの関数も、失敗を呼び出し元の変数 ERR=1 で伝える。コマンド置換やサブシェルの
# 中で呼ぶと ERR が失われるため、必ず現在のシェルで呼ぶ。

# 呼び出し元の値で、別のリポジトリを調べたり、別の場所へ移動したりしないよう、読み込んだ時点で消す。
# Git の変数は、Git の hook から make test を実行したときなどに設定されている。必要なテストは、このあとで設定する。
# ZDOTDIR があると、HOME を替えても、利用者の zsh の設定を読む
unset CDPATH ZDOTDIR "${!GIT_@}"

# test_skip LABEL REASON
# 前提が満たされず実行しなかった検査を表示し、TEST_SKIP_LOG（ランナーが用意する）が
# あれば 1 行（テストファイル名、LABEL、REASON のタブ区切り）で記録する。
# 記録できなければ（途中で削除された場合を含む）、漏れたまま「失敗なし」と報告しないよう ERR=1 にする。戻り値は 0。
# ファイル全体を飛ばすときも、記録の失敗を伝えるため、続けて exit "$ERR" と書く。
test_skip() {
    local label="$1" reason="$2" tab=$'\t' nl=$'\n'
    label="${label//$tab/ }"
    label="${label//$nl/ }"
    reason="${reason//$tab/ }"
    reason="${reason//$nl/ }"
    e_warning "SKIP: $label: $reason"
    if [ -n "${TEST_SKIP_LOG:-}" ]; then
        # >> は無いファイルを作り直し、それまでの記録が失われたことを隠すため、先に確かめる
        if [ ! -f "$TEST_SKIP_LOG" ]; then
            e_failure "スキップを記録できません（記録のファイルがありません）: $TEST_SKIP_LOG"
            export ERR=1
        elif ! { printf '%s\t%s\t%s\n' "${0##*/}" "$label" "$reason" >> "$TEST_SKIP_LOG"; } 2>/dev/null; then
            e_failure "スキップを記録できません: $TEST_SKIP_LOG"
            export ERR=1
        fi
    fi
    return 0
}

# test_require CMD LABEL
# CMD があれば 0 を返す。無ければ 1 を返し、CI=true では失敗（ERR=1）、
# それ以外ではスキップとする。CI で必ず実行されるべき検査に使う。
#   関数の中:       test_require CMD LABEL || return 0
#   ファイル全体:   test_require CMD LABEL || exit "$ERR"
# 「|| return」と書くと戻り値が 1 になり、ERR の trap が手元のスキップを失敗に変える。
test_require() {
    has "$1" && return 0
    if [ "${CI:-}" = "true" ]; then
        e_failure "$2: $1 がありません（CI では必須）"
        export ERR=1
    else
        test_skip "$2" "$1 がありません"
    fi
    return 1
}

# lock_dir MODE DIR: DIR の権限を MODE に変え、unlock_dir で戻せるように覚える。1 度に 1 つだけ。
# 戻さないと一時ディレクトリを片付けられないので、使うテストは、終了時の trap でも unlock_dir を呼ぶ
LOCKED_DIR=""
lock_dir() {
    LOCKED_DIR="$2"
    chmod "$1" "$2"
}
unlock_dir() {
    [ -z "$LOCKED_DIR" ] || chmod 0700 "$LOCKED_DIR"
    LOCKED_DIR=""
}
