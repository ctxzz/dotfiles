#!/bin/bash
# テストを並行に実行する共通関数。source して使う。etc/lib/vital.sh を先に読み込むこと。
# ランナー（test.sh）はファイルを、deploy_test.sh は検査のまとまりを、並行に実行する。
# 設計: docs/design/03b-test-runner.md 3.9 節

# parallel_jobs: 同時に実行する数を PARALLEL_JOBS に入れる。
# DOTFILES_TEST_JOBS があればその値、無ければ CPU の数。CPU の数が分からなければ 1。
# DOTFILES_TEST_JOBS が 1 以上の整数でなければ、理由を出して 1 を返す
PARALLEL_JOBS=1
parallel_jobs() {
    PARALLEL_JOBS="${DOTFILES_TEST_JOBS:-}"
    if [ -z "$PARALLEL_JOBS" ]; then
        PARALLEL_JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null)" || PARALLEL_JOBS=1
        case "$PARALLEL_JOBS" in ""|0*|*[!0123456789]*) PARALLEL_JOBS=1 ;; esac
        return 0
    fi
    case "$PARALLEL_JOBS" in
        0*|????*|*[!0123456789]*)
            e_failure "DOTFILES_TEST_JOBS は、1 から 999 の整数で指定してください: $PARALLEL_JOBS"
            return 1 ;;
    esac
}

# parallel_run COUNT START SHOW: 0 から COUNT-1 までの仕事を、PARALLEL_JOBS 個まで同時に実行する。
#   START 番号               仕事を裏で起動し、プロセスの番号を PARALLEL_PID に入れる
#   SHOW 番号 終了コード 秒  終わった仕事の結果を表示する。終わった順ではなく、番号の順に呼ぶ
# bash 3.2 には wait -n が無いので、動いているものの一覧を 0.2 秒ごとに見る
PARALLEL_PID=""
PARALLEL_PIDS=()  # 動いているもの。番号を添え字にする
parallel_run() {
    local count="$1" start="$2" show="$3" next=0 shown=0 active=0 i rc running
    local started=() codes=() secs=()
    PARALLEL_PIDS=()
    parallel_trap
    while [ "$shown" -lt "$count" ]; do
        while [ "$active" -lt "$PARALLEL_JOBS" ] && [ "$next" -lt "$count" ]; do
            started[next]="$SECONDS"
            "$start" "$next"
            PARALLEL_PIDS[next]="$PARALLEL_PID"
            next=$((next + 1))
            active=$((active + 1))
        done
        running=$'\n'"$(jobs -rp)"$'\n'
        for i in "${!PARALLEL_PIDS[@]}"; do
            case "$running" in *$'\n'"${PARALLEL_PIDS[i]}"$'\n'*) continue ;; esac
            rc=0
            wait "${PARALLEL_PIDS[i]}" || rc=$?
            codes[i]="$rc"
            secs[i]=$((SECONDS - started[i]))
            unset "PARALLEL_PIDS[i]"
            active=$((active - 1))
        done
        while [ "$shown" -lt "$count" ] && [ -n "${codes[shown]:-}" ]; do
            "$show" "$shown" "${codes[shown]}" "${secs[shown]}"
            shown=$((shown + 1))
        done
        [ "$shown" -ge "$count" ] || sleep 0.2
    done
    trap - TERM HUP
}

# parallel_trap: 仕事が動いている間、TERM と HUP を受けたら exit し、EXIT の trap で後片付けをする。
# 既定の動作で終わると、EXIT の trap の間、bash が子の終わりを受け取らず、終わった子がゾンビのまま残る。
# make や timeout は、同じシグナルを続けて送ることがあるので、2 度目からは無視する
parallel_trap() {
    trap 'trap "" TERM HUP; exit 143' TERM
    trap 'trap "" TERM HUP; exit 129' HUP
}

# group_is_alive PGID: プロセスグループに、動いているものがあれば 0。親が引き取らないゾンビは数えない。
# グループを分ける前のプロセスも、番号が PGID なら数える
group_is_alive() {
    kill -0 -- "-$1" 2>/dev/null || kill -0 "$1" 2>/dev/null || return 1
    # ps が使えなければ、動いているとみなす
    ps -A -o pid= -o pgid= -o stat= 2>/dev/null | awk -v id="$1" '
        ($1 == id || $2 == id) && $3 !~ /^Z/ { alive = 1 }
        END { exit !(alive || NR == 0) }'
}

# signal_group SIGNAL PGID: 起動した直後で、まだグループが分かれていなければ、そのプロセスだけに送る
signal_group() {
    kill "-$1" -- "-$2" 2>/dev/null || kill "-$1" "$2" 2>/dev/null || :
}

# parallel_stop [SEC]: 動いている仕事を、子孫まで止めて、終わるのを待つ。何も動いていなければ何もしない。
# SEC 秒（既定は 10）を過ぎても残っているものは、強制終了する。直接の子が先に終わっても、グループに
# 子孫が残っていることがあるので、はじめに覚えたグループの番号で確かめる。
# START は、仕事ごとにプロセスグループを分けること。途中で止められたときに、EXIT の trap から呼ぶ
parallel_stop() {
    local pid end left
    [ "${#PARALLEL_PIDS[@]}" -gt 0 ] || return 0
    trap '' TERM HUP INT
    for pid in "${PARALLEL_PIDS[@]}"; do signal_group TERM "$pid"; done
    end=$((SECONDS + ${1:-10}))
    while :; do
        left=()
        for pid in "${PARALLEL_PIDS[@]}"; do
            if group_is_alive "$pid"; then left+=("$pid"); fi
        done
        [ "${#left[@]}" -gt 0 ] || break
        PARALLEL_PIDS=("${left[@]}")
        if [ "$SECONDS" -ge "$end" ]; then
            for pid in "${left[@]}"; do signal_group KILL "$pid"; done
            break
        fi
        sleep 0.2
    done
    PARALLEL_PIDS=()
}
