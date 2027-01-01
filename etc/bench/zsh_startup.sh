#!/bin/bash
# zsh の起動時間を計測する（make bench-zsh）。使い方は --help、設計は docs/design/04-startup.md
#
# 計測であって、合否ではない。目標を超えていても、終了コードは 0 である。
# 利用者の本物の HOME の設定を、書き換えずに、そのまま起動する。
#
# 終了コード: 0 計測できた / 1 計測できなかった / 2 引数か環境変数が正しくない / 128 + 番号 シグナルで止められた

set -u

BENCH_DIR="$(unset CDPATH; cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
DOTPATH="$(unset CDPATH; cd "$BENCH_DIR/../.." && pwd)" || exit 1
. "$DOTPATH/etc/lib/zinit.sh" || exit 1

LOOP="$BENCH_DIR/zsh_startup_loop.zsh"
PROFILE_AWK="$BENCH_DIR/zsh_startup_profile.awk"
PTY="$DOTPATH/etc/test/integration/pty_run.py"

RUNS=10
WARMUP=2
TARGET="${ZSH_BENCH_TARGET_MS:-300}"
TIMEOUT="${ZSH_BENCH_TIMEOUT:-10}"
PROFILE=0

ZSH_PATH=""
WORK=""        # 一時ディレクトリ
SESSION=""     # 計測中の子プロセス
WATCH=""       # 制限時間を計る子プロセス
TIMED_OUT=0
CHILD_ENV=()   # 計測する zsh に渡す環境変数
RC_DIR=""      # .zshenv のほかの設定ファイルと .zcompdump の場所（ZDOTDIR。無ければ HOME）
LOGIN=0        # 1 なら、目標と比べる条件と内訳を、ログインシェルにする
DETACH=()      # 端末を切り離してコマンドを実行する方法。空なら、切り離せない
PYTHON=""      # 疑似端末を作れる python3。空なら、使えない

usage() {
    cat <<'END'
使い方: etc/bench/zsh_startup.sh [オプション]
        make bench-zsh [BENCH_ARGS="オプション"]

zsh の起動時間を 4 つの条件で計測し、中央値、最小、最大を表示する。

  --runs N       計測の回数（1 〜 9999。既定は 10）
  --warmup N     計測の前に行う、準備の実行の回数（1 〜 9999。既定は 2）
  --target MS    中央値と比べる目標（ミリ秒、1 〜 999999。既定は 300）。
                 比べる条件は、macOS では「対話、ログイン、端末あり」、ほかの OS では「対話、端末あり」
  --profile      どのファイルと処理に時間がかかっているかも、割合で表示する
  --help         この説明を表示する

環境変数:
  ZSH_BENCH_TARGET_MS  目標（--target が優先）
  ZSH_BENCH_TIMEOUT    制限時間の、起動 1 回あたりの秒数（1 〜 999。既定は 10）。条件ごとに、
                       この値に準備と計測の回数を掛けた時間を過ぎたら、計測をやめる
  ZDOTDIR              設定ファイルの場所。設定するなら、空でない絶対パスに限る
END
}

die() { printf 'error: %s\n' "$1" >&2; exit 1; }
bad_usage() { printf 'error: %s\n\n' "$1" >&2; usage >&2; exit 2; }

# is_count TEXT DIGITS: 1 以上で、DIGITS 桁以下の整数か。0 で始まるものは、8 進数と読まれるので認めない
is_count() {
    case "$1" in ""|0*|*[!0123456789]*) return 1 ;; esac
    [ "${#1}" -le "$2" ]
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --runs|--warmup|--target)
                [ "$#" -ge 2 ] || bad_usage "$1 に値がありません"
                case "$1" in
                    --runs) RUNS="$2" ;;
                    --warmup) WARMUP="$2" ;;
                    --target) TARGET="$2" ;;
                esac
                shift ;;
            --profile) PROFILE=1 ;;
            --help|-h) usage; exit 0 ;;
            *) bad_usage "分からない引数です: $1" ;;
        esac
        shift
    done
    is_count "$RUNS" 4 || bad_usage "計測の回数が正しくありません: $RUNS"
    is_count "$WARMUP" 4 || bad_usage "準備の回数が正しくありません: $WARMUP"
    is_count "$TARGET" 6 || bad_usage "目標が正しくありません: $TARGET"
    is_count "$TIMEOUT" 3 || bad_usage "制限時間が正しくありません: $TIMEOUT"
    # 空や相対パスだと、確かめた設定とは別の設定を、起動した zsh が読む
    if [ -n "${ZDOTDIR+set}" ]; then
        case "$ZDOTDIR" in /*) ;; *) bad_usage "ZDOTDIR が、空でない絶対パスではありません: $ZDOTDIR" ;; esac
    fi
}

# ---- 後始末 ----

# alive_tree PID...: PID と、その子孫のうち、動いているものを出力する。
# 対話の zsh は自分のプロセスグループを作るので、グループへのシグナルでは足りない
alive_tree() {
    local list
    list="$(ps -A -o pid= -o ppid= -o stat=)" || return 1
    printf '%s\n' "$list" | awk -v roots="$*" '
        BEGIN { n = split(roots, r, " "); for (i = 1; i <= n; i++) want[r[i]] = 1 }
        { parent[$1] = $2; state[$1] = $3 }
        END {
            do {
                grown = 0
                for (p in parent) if (!(p in want) && (parent[p] in want)) { want[p] = 1; grown = 1 }
            } while (grown)
            for (p in want) if ((p in state) && state[p] !~ /^Z/) print p
        }'
}

# stop_children: 計測中の子プロセスを、子孫まで終わらせる。対話の zsh は TERM を無視するので、HUP を使う
stop_children() {
    local pids="$SESSION $WATCH" tries=0
    SESSION="" WATCH=""
    case "$pids" in *[0-9]*) ;; *) return 0 ;; esac
    # pids は番号の並びなので、わざと分割する
    # shellcheck disable=SC2086
    {
        pids="$(alive_tree $pids) $pids"
        kill -HUP $pids
        while [ "$tries" -lt 15 ]; do
            sleep 0.1
            pids="$(alive_tree $pids)" || break
            [ -n "$pids" ] || return 0
            tries=$((tries + 1))
        done
        kill -KILL $pids
    } 2>/dev/null
}

cleanup() {
    trap '' INT TERM HUP
    stop_children
    [ -z "$WORK" ] || rm -rf "$WORK" || echo "一時ディレクトリを消せませんでした: $WORK" >&2
    WORK=""
}

on_signal() {
    cleanup
    echo "中断しました" >&2
    exit $((128 + $1))
}

# ---- 計測の前の確認 ----

# readable_file PATH: 読める、ふつうのファイルか
readable_file() { [ -f "$1" ] && [ -r "$1" ]; }

check_setup() {
    local zinit_file="${HOME:-}/.zsh/60_zinit.zsh" repo plugins missing=""
    case "${HOME:-}" in /*) ;; *) die "HOME が絶対パスではありません: ${HOME:-}" ;; esac
    RC_DIR="${ZDOTDIR-$HOME}"
    ZSH_PATH="$(command -v zsh)" || die "zsh がありません"
    # 制限時間を計るのに使う。無いと、起動が止まったときに、計測も終わらない
    "$ZSH_PATH" -f -c 'zmodload zsh/zselect' < /dev/null > /dev/null 2>&1 || die "zsh/zselect を読み込めません"
    # .zshrc が無いと、zsh は初期設定の質問を始める
    readable_file "$RC_DIR/.zshrc" || die "$RC_DIR/.zshrc を読めません。先に make deploy を実行してください"

    readable_file "$(zinit_dir "$ZINIT_REPO")/zinit.zsh" || missing="$ZINIT_REPO"
    if [ -e "$zinit_file" ]; then
        readable_file "$zinit_file" || die "$zinit_file を読めません"
        plugins="$(set -o pipefail; zinit_plugins "$zinit_file")" || die "$zinit_file のプラグインを調べられません"
        while IFS= read -r repo; do
            [ -z "$repo" ] || [ -d "$(zinit_dir "$repo")" ] || missing="${missing:+$missing }$repo"
        done < <(printf '%s\n' "$plugins")
    fi
    [ -z "$missing" ] || die "zinit かプラグインが未導入のため、計測しません（${missing}）。
       いま起動すると、取得が始まり、時間もネットワークも使います。
       先に、新しいターミナルを 1 度開いてください。導入が終わったら、やり直してください。"
}

# prepare_env: 新しいターミナルを開いたときに近づけるため、呼び出し元のシェルの環境変数は、下のものだけを渡す。
# 渡すと結果が変わるものがある（TMUX、VIMRUNTIME、mise の __MISE_*、export された FPATH、make の変数など）
prepare_env() {
    local name
    for name in HOME USER LOGNAME SHELL PATH TMPDIR ZDOTDIR COLORTERM TERM_PROGRAM TERM_PROGRAM_VERSION \
        SSH_AUTH_SOCK __CF_USER_TEXT_ENCODING LANG "${!LC_@}" "${!XDG_@}"; do
        [ -z "${!name+set}" ] || CHILD_ENV+=("$name=${!name}")
    done
    case "${TERM:-}" in ""|dumb) name=xterm-256color ;; *) name="$TERM" ;; esac
    CHILD_ENV+=("TERM=$name")
}

# find_tools: 疑似端末を作る方法と、端末を切り離す方法を決める。
# macOS の /usr/bin/python3 は、開発者ツールが無いと、名前だけがあって動かない。そこで、実際に動かす。
# 標準入力を /dev/null にしても、zsh は /dev/tty を開くので、端末を切り離さないと「端末なし」にならない
find_tools() {
    if (cd "$HOME" && env -i "${CHILD_ENV[@]}" python3 -I -c 'import pty, termios') < /dev/null > /dev/null 2>&1; then
        PYTHON=python3
        DETACH=(python3 -I "$PTY" --no-terminal)
    elif command -v setsid > /dev/null 2>&1; then
        DETACH=(setsid)
    elif command -v perl > /dev/null 2>&1; then
        DETACH=(perl -MPOSIX -e 'POSIX::setsid() > 0 or die "setsid: $!\n"; exec { $ARGV[0] } @ARGV or die "$ARGV[0]: $!\n"')
    fi
}

show_environment() {
    local os machine version
    case "$(uname -s)" in
        Darwin)
            os="macOS $(sw_vers -productVersion 2>/dev/null)（$(uname -sr)）"
            machine="$(sysctl -n hw.model 2>/dev/null)、$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
            ;;
        *)
            os="$( (. /etc/os-release && printf '%s' "$PRETTY_NAME") 2>/dev/null)（$(uname -sr)）"
            machine="$(awk -F ': *' '/^model name/ { print $2; exit }' /proc/cpuinfo 2>/dev/null)"
            ;;
    esac
    version="$("$ZSH_PATH" -f -c 'print -r -- $ZSH_VERSION' < /dev/null)" || die "zsh を実行できません: $ZSH_PATH"
    echo "計測した環境"
    echo "  OS:     $os"
    echo "  zsh:    ${version}（${ZSH_PATH}）"
    echo "  マシン: $(uname -m)、CPU $(getconf _NPROCESSORS_ONLN 2>/dev/null || echo '?') 個、${machine:-機種は不明}"
    echo "  日時:   $(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "  補完:   $(dump_state)"
}

# dump_state: 計測を始める前の .zcompdump の状態を表示する。
# .zshrc は、更新から約 24 時間（実際には、25 時間を過ぎてから）たっていると、compinit の全体を実行し、更新の
# 時刻を新しくする。そのあとの起動は compinit -C になるので、全体を実行するのは、ふつうは、はじめの 1 回だけである
dump_state() {
    # 値は zsh が展開する。古さの条件は .zshrc と同じ
    # shellcheck disable=SC2016
    "$ZSH_PATH" -f -c 'setopt extended_glob
        if [[ ! -e $1 ]]; then print -r -- ".zcompdump が無い（はじめの起動で作られる）"
        elif [[ -n $1(#qN.mh+24) ]]; then print -r -- ".zcompdump が 24 時間より古い（はじめの起動で compinit の全体を実行する）"
        else print -r -- ".zcompdump が新しい（compinit -C で読む）"; fi' \
        - "$RC_DIR/.zcompdump" < /dev/null
}

# ---- 計測 ----

# run_loop MODE WARMUP RUNS: 計測の繰り返しを、1 つの新しいセッションの中で実行する。
# 結果は WORK の中のファイルになる。計測できなければ、理由を表示して 1 を返す
run_loop() {
    local mode="$1" rc=0 limit=$((TIMEOUT * ($2 + $3))) cmd log="$WORK/output"
    cmd=(env -i "${CHILD_ENV[@]}")
    case "$mode" in
        terminal|login|profile|profile-login) cmd+=("$PYTHON" -I "$PTY" "$WORK/tty") ;;
        *) [ "${#DETACH[@]}" -eq 0 ] || cmd+=("${DETACH[@]}") ;;
    esac
    cmd+=("$ZSH_PATH" -f "$LOOP" "$mode" "$ZSH_PATH" "$2" "$3" "$WORK")
    : > "$WORK/tty"
    rm -f "$WORK/error" "$WORK/done"

    TIMED_OUT=0
    "${cmd[@]}" < /dev/null > "$log" 2>&1 &
    SESSION=$!
    # sleep は子プロセスとして残りうるので、zsh の中で待つ。値は zsh が展開する
    # shellcheck disable=SC2016
    "$ZSH_PATH" -f -c 'zmodload zsh/zselect || exit; zselect -t $(( $2 * 100 )); kill -USR1 $1' - "$$" "$limit" \
        < /dev/null > /dev/null 2>&1 &
    WATCH=$!
    wait "$SESSION" || rc=$?
    # 終わる直前に制限時間になっても、最後まで進んでいれば、結果を使う
    if [ -e "$WORK/done" ] && [ "$TIMED_OUT" -eq 0 ]; then
        SESSION=""
    fi
    stop_children
    wait 2>/dev/null
    [ "$rc" -ne 0 ] || [ ! -e "$WORK/done" ] || return 0

    if [ "$TIMED_OUT" -eq 1 ]; then
        echo "error: ${limit} 秒たっても終わらないため、計測をやめました。起動の途中で、入力を待っている場合があります" >&2
    elif [ -s "$WORK/error" ]; then
        echo "error: $(cat "$WORK/error")" >&2
    else
        echo "error: 計測の繰り返しが、終了コード $rc で終わりました" >&2
    fi
    # 内訳の計測では、設定が標準エラーの向きを変えると、実行の記録（コマンドの内容と変数の値）が、端末に出る
    case "$mode" in
        profile*)
            echo "       内訳の計測なので、起動したときの出力は表示しません（秘密の値を含むことがあるため）" >&2
            return 1 ;;
    esac
    [ -s "$log" ] || log="$WORK/tty"
    if [ -s "$log" ]; then
        echo "       起動したときの出力の末尾:" >&2
        tail -n 10 "$log" | env LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/         /' >&2
    fi
    return 1
}

# summarize MODE: MODE の計測の値（マイクロ秒）から「中央値 最小 最大」を出力する。数が合わなければ失敗する
summarize() {
    env LC_ALL=C sort -n "$WORK/$1.us" | env LC_ALL=C awk -v runs="$RUNS" '
        !/^[0-9]+$/ { bad = 1 }
        { v[NR] = $1 }
        END {
            if (bad || NR != runs) exit 1
            m = NR % 2 ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2
            printf "%d %d %d\n", m, v[1], v[NR]
        }'
}

# measure MODE LABEL: 計測して、1 行で表示する。中央値を MEDIAN に入れる
MEDIAN=""
measure() {
    local values min max
    run_loop "$1" "$WARMUP" "$RUNS" || exit 1
    values="$(summarize "$1")" || die "計測の結果を読めません（$1）"
    read -r MEDIAN min max < <(printf '%s\n' "$values")
    env LC_ALL=C awk -v label="$2" -v a="$MEDIAN" -v b="$min" -v c="$max" \
        'BEGIN { printf "  %s  %8.1f  %8.1f  %8.1f\n", label, a / 1000, b / 1000, c / 1000 }'
}

# target_label: 目標と比べる条件の名前。macOS のターミナルは、zsh をログインシェルとして起動する
target_label() { [ "$LOGIN" -eq 1 ] && echo "対話、ログイン、端末あり" || echo "対話、端末あり"; }

compare_target() {
    env LC_ALL=C awk -v median="$MEDIAN" -v target="$TARGET" -v label="$(target_label)" 'BEGIN {
        word = median > target * 1000 ? "超えています" : "超えていません"
        printf "目標: %d ms を%s（%sの中央値 %.1f ms）\n", target, word, label, median / 1000
    }'
}

# show_rows KIND LIMIT: 集計の結果のうち KIND の行を、割合の大きい順に表示する
show_rows() {
    env LC_ALL=C sort -t "$(printf '\t')" -k2,2nr -k3,3 "$WORK/profile.tsv" | env LC_ALL=C awk -F '\t' -v kind="$1" -v limit="$2" '
        $1 == kind && n < limit { n++; printf "  %5.1f %%  %s\n", $2 / 100, $3 }'
}

show_profile() {
    local factor mode=profile
    [ "$LOGIN" -eq 0 ] || mode=profile-login
    run_loop "$mode" 0 "$RUNS" || exit 1
    env HOME="$HOME" RC_DIR="$RC_DIR" RUNS="$RUNS" LC_ALL=C awk -f "$PROFILE_AWK" "$WORK/trace" > "$WORK/profile.tsv" \
        || die "内訳を集計できません"
    factor="$(env LC_ALL=C awk -F '\t' -v median="$MEDIAN" '$1 == "mean" { printf "%.1f", $2 / median }' "$WORK/profile.tsv")"
    echo ""
    echo "内訳（$(target_label)。${RUNS} 回の合計に対する割合）"
    echo "  記録を取りながら起動するので、通常の ${factor} 倍の時間がかかっている。割合だけを見ること。"
    echo "  行の多い処理は、実際より大きく出る。合計の時間は、上の通常の計測の値である。"
    echo ""
    echo "ファイルごと（合計が 100 %。読み込んだファイルから呼ばれた処理を含む）"
    show_rows file 99
    echo ""
    echo "処理ごと（上の一部。実行 = 外部のコマンド、eval = その出力の実行）"
    show_rows item 99
    echo ""
    echo "時間のかかった行（上位 10 件。その行から呼ばれた処理を含む）"
    show_rows line 10
}

main() {
    parse_args "$@"
    check_setup
    prepare_env
    find_tools
    [ "$(uname -s)" != Darwin ] || LOGIN=1

    trap 'on_signal 2' INT
    trap 'on_signal 15' TERM
    trap 'on_signal 1' HUP
    trap 'TIMED_OUT=1' USR1
    trap cleanup EXIT
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/zsh_bench.XXXXXX")" || die "一時ディレクトリを作れません"
    WORK="$(unset CDPATH; cd -P "$WORK" && pwd -P)" || die "一時ディレクトリに移動できません"

    show_environment
    echo ""
    echo "zsh の起動時間（ミリ秒。準備 ${WARMUP} 回のあと、${RUNS} 回）"
    echo "  条件                          中央値      最小      最大"
    measure noninteractive "非対話                    "
    if [ "${#DETACH[@]}" -gt 0 ]; then
        measure interactive "対話、端末なし            "
    else
        echo "  対話、端末なし              計測できない（端末を切り離す python3、setsid、perl のどれもありません）"
    fi
    if [ -z "$PYTHON" ]; then
        echo "  対話、端末あり              計測できない（疑似端末を作る python3 がありません）"
        echo "  対話、ログイン、端末あり    計測できない（同じ理由）"
        echo ""
        echo "目標: 端末ありの条件を計測できないため、比べられません"
        [ "$PROFILE" -eq 0 ] || echo "内訳: 端末ありの条件を計測できないため、表示できません"
        return 0
    fi
    # MEDIAN に、目標と比べる条件の値が残る順に計測する
    if [ "$LOGIN" -eq 1 ]; then
        measure terminal "対話、端末あり            "
        measure login "対話、ログイン、端末あり  "
    else
        measure login "対話、ログイン、端末あり  "
        measure terminal "対話、端末あり            "
    fi
    echo ""
    compare_target
    [ "$PROFILE" -eq 0 ] || show_profile
}

main "$@"
