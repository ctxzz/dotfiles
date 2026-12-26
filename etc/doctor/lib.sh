#!/bin/bash
# make doctor の共通関数。etc/doctor/doctor.sh が source する。
# 事前に etc/lib/vital.sh を読み込んでおくこと。
#
# 診断関数（etc/doctor/checks/*.sh）は doc_pass などで結果行を標準出力に書く。
# 親（doc_run_section）がそれを読み、整形と集計を行う。
# doctor は読み取り専用である。ここと checks/ では、ファイルの作成・変更・削除を
# しない。ヒアドキュメントとヒアストリングも、bash 3.2 が一時ファイルを作るため
# 使わない。実行してよい外部コマンドは docs/design/01-doctor.md 11 章に従う。

DOC_US=$'\037'
DOC_NL=$'\n'

# ---------------------------------------------------------------------------
# 結果の発行（診断関数から呼ぶ）
# ---------------------------------------------------------------------------

# doc_emit STATUS [LABEL] [DETAIL] [HINT]
doc_emit() {
    local label="${2:-}" detail="${3:-}" hint="${4:-}"
    label="${label//$DOC_NL/ }"
    detail="${detail//$DOC_NL/ }"
    hint="${hint//$DOC_NL/ }"
    printf '%s\037%s\037%s\037%s\n' "$1" "$label" "$detail" "$hint"
}

doc_pass() { doc_emit PASS "$@"; }
doc_warn() { doc_emit WARN "$@"; }
doc_fail() { doc_emit FAIL "$@"; }
doc_skip() { doc_emit SKIP "$@"; }
doc_info() { doc_emit INFO "$@"; }

# ---------------------------------------------------------------------------
# 実行補助
# ---------------------------------------------------------------------------

# doc_timeout SECS CMD...
# 時間制限付きで CMD を実行する（macOS には timeout コマンドが無い）。
# set -m で CMD を独立したプロセスグループにし、時間切れになったらグループ全体に
# TERM、1 秒後に KILL を送る。CMD の子が出力のパイプを持ち続けると $(...) が
# 子の終了まで待つため、直接起動したプロセスだけを止めるのでは足りない。
# 時間切れで戻るときにも KILL を送るのは、親が TERM で終了して監視用サブシェルが
# 止められても、TERM を無視する子を残さないため。
# 監視用サブシェルの出力を捨てるのは、$(...) の中で使ったときに sleep の終了まで
# 待たされるのを防ぐため。
doc_timeout() {
    local secs="$1"; shift
    set -m
    "$@" </dev/null &
    local pid=$!
    set +m
    ( sleep "$secs"; kill -TERM -- "-$pid" 2>/dev/null; sleep 1; kill -KILL -- "-$pid" 2>/dev/null ) >/dev/null 2>&1 &
    local watchdog=$!
    local rc=0
    wait "$pid" 2>/dev/null || rc=$?
    kill "$watchdog" 2>/dev/null
    wait "$watchdog" 2>/dev/null
    if doc_is_timeout "$rc"; then kill -KILL -- "-$pid" 2>/dev/null; fi
    return "$rc"
}

# doc_is_timeout RC: doc_timeout の終了コードが時間切れ（TERM の 143、KILL の 137）なら 0
doc_is_timeout() {
    [ "$1" -eq 143 ] || [ "$1" -eq 137 ]
}

# doc_capture SECS CMD...
# CMD の標準出力を DOC_OUT に入れ、CMD の終了コードを返す。標準エラーは捨てる。
DOC_OUT=""
doc_capture() {
    local rc=0
    DOC_OUT="$(doc_timeout "$@" 2>/dev/null)" || rc=$?
    return "$rc"
}

# doc_first_line: DOC_OUT の 1 行目を出力する
doc_first_line() {
    printf '%s\n' "${DOC_OUT%%"$DOC_NL"*}"
}

# doc_warn_command LABEL RC [SECS]
# 外部コマンドが 0 以外で終わったことを WARN で報告する（時間切れを区別する）。
doc_warn_command() {
    if doc_is_timeout "$2"; then
        doc_warn "$1" "応答がありません（${3:-5} 秒）" "コマンドを直接実行して確認してください"
    else
        doc_warn "$1" "実行に失敗しました（終了コード ${2}）" "コマンドを直接実行して確認してください"
    fi
}

# doc_tilde PATH: $HOME を ~ に置き換えて出力する
doc_tilde() {
    case "$1" in
        "$HOME")   printf '%s\n' "~" ;;
        "$HOME"/*) printf '%s\n' "~${1#"$HOME"}" ;;
        *)         printf '%s\n' "$1" ;;
    esac
}

# doc_version_number TEXT: 最初に現れる数字とドットの並びを出力する（"tmux 3.4a" -> 3.4）
doc_version_number() {
    local v="$1"
    v="${v#"${v%%[0-9]*}"}"
    printf '%s\n' "${v%%[!0-9.]*}"
}

# doc_version_ge A B: バージョン A が B 以上なら 0（数字とドットだけを比較する）
doc_version_ge() {
    local a b x y
    a="$(doc_version_number "$1")"
    b="$(doc_version_number "$2")"
    [ -n "$a" ] || return 1
    while [ -n "$a" ] || [ -n "$b" ]; do
        x="${a%%.*}"
        y="${b%%.*}"
        case "$a" in *.*) a="${a#*.}" ;; *) a="" ;; esac
        case "$b" in *.*) b="${b#*.}" ;; *) b="" ;; esac
        x=$((10#${x:-0}))
        y=$((10#${y:-0}))
        [ "$x" -gt "$y" ] && return 0
        [ "$x" -lt "$y" ] && return 1
    done
    return 0
}

# doc_path_entries: PATH の各要素を 1 行ずつ出力する
doc_path_entries() {
    printf '%s\n' "${PATH//:/$DOC_NL}"
}

# doc_in_path DIR: PATH に DIR が含まれていれば 0
doc_in_path() {
    case ":$PATH:" in
        *":$1:"*) return 0 ;;
    esac
    return 1
}

# doc_data_home: XDG のデータディレクトリを出力する
doc_data_home() {
    printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}"
}

# doc_install_hint CMD...
# コマンドの導入方法を 1 行で出力する（macOS は Homebrew、Linux は make init を優先）。
doc_install_hint() {
    local cmd pkgs="" init=0 manual="" out=""
    if is_osx; then
        for cmd in "$@"; do
            case "$cmd" in
                nvim)        pkgs="$pkgs neovim" ;;
                rg)          pkgs="$pkgs ripgrep" ;;
                delta)       pkgs="$pkgs git-delta" ;;
                tree-sitter) pkgs="$pkgs tree-sitter-cli" ;;
                *)           pkgs="$pkgs $cmd" ;;
            esac
        done
        printf '%s\n' "brew install$pkgs"
        return 0
    fi
    for cmd in "$@"; do
        if ! is_linux; then
            manual="$manual $cmd"
            continue
        fi
        case "$cmd" in
            # make 自体が無いと make init は実行できない。ほかは etc/init/linux/ が導入しない
            git|make|ghq|socat) manual="$manual $cmd" ;;
            bwrap) manual="$manual bubblewrap" ;;
            *) init=1 ;;
        esac
    done
    [ "$init" -eq 1 ] && out="make init"
    if [ -n "$manual" ]; then
        out="${out:+$out / }手動で導入してください:$manual"
    fi
    printf '%s\n' "$out"
}

# doc_os_name: get_os の値を表示名にする
doc_os_name() {
    case "$(get_os)" in
        osx)   echo "macOS" ;;
        linux) echo "Linux" ;;
        win)   echo "Windows" ;;
        bsd)   echo "BSD" ;;
        *)     echo "unknown" ;;
    esac
}

# ---------------------------------------------------------------------------
# 表示と集計（親側）
# ---------------------------------------------------------------------------

DOC_MODE="default"   # default / verbose / quiet
DOC_DEEP=0
DOC_N_PASS=0
DOC_N_WARN=0
DOC_N_FAIL=0
DOC_N_SKIP=0
DOC_HEADING=""       # まだ表示していないセクション見出し

doc_is_deep()    { [ "$DOC_DEEP" -eq 1 ]; }
doc_is_verbose() { [ "$DOC_MODE" = "verbose" ]; }
doc_is_quiet()   { [ "$DOC_MODE" = "quiet" ]; }

# doc_configure MODE DEEP COLOR
# COLOR は auto / always / never。色と記号を決める。
doc_configure() {
    local color=0
    DOC_MODE="$1"
    DOC_DEEP="$2"
    case "$3" in
        always) color=1 ;;
        never)  color=0 ;;
        *)
            if [ -t 1 ] && [ -z "${NO_COLOR+set}" ] && [ "${TERM:-dumb}" != "dumb" ]; then
                color=1
            fi
            ;;
    esac

    DOC_C_PASS="" DOC_C_WARN="" DOC_C_FAIL="" DOC_C_BOLD="" DOC_C_RESET=""
    if [ "$color" -eq 1 ]; then
        DOC_C_PASS=$'\033[0;32m'
        DOC_C_WARN=$'\033[0;33m'
        DOC_C_FAIL=$'\033[0;31m'
        DOC_C_BOLD=$'\033[1m'
        DOC_C_RESET=$'\033[0m'
    fi

    case "${LC_ALL:-} ${LC_CTYPE:-} ${LANG:-}" in
        *UTF-8*|*utf8*|*utf-8*|*UTF8*)
            DOC_S_PASS="✓" DOC_S_WARN="!" DOC_S_FAIL="✗" DOC_S_SKIP="-" DOC_S_HINT="→"
            ;;
        *)
            DOC_S_PASS="[OK]" DOC_S_WARN="[WARN]" DOC_S_FAIL="[FAIL]" DOC_S_SKIP="[SKIP]"
            DOC_S_HINT="->"
            ;;
    esac
}

# doc_flush_heading: 見出しをまだ出していなければ出す
doc_flush_heading() {
    [ -n "$DOC_HEADING" ] || return 0
    printf '\n%s%s%s\n' "$DOC_C_BOLD" "$DOC_HEADING" "$DOC_C_RESET"
    DOC_HEADING=""
}

# doc_render STATUS LABEL DETAIL HINT
# 表示モードに従って 1 件を表示する（8.2 節の表）。
doc_render() {
    local color="" symbol=""
    case "$1" in
        PASS) doc_is_quiet && return 0; color="$DOC_C_PASS" symbol="$DOC_S_PASS" ;;
        WARN) color="$DOC_C_WARN" symbol="$DOC_S_WARN" ;;
        FAIL) color="$DOC_C_FAIL" symbol="$DOC_S_FAIL" ;;
        SKIP) doc_is_quiet && return 0; symbol="$DOC_S_SKIP" ;;
        INFO) doc_is_verbose || return 0; symbol=" " ;;
    esac
    doc_flush_heading
    printf '  %s%s%s %s%s\n' "$color" "$symbol" "${color:+$DOC_C_RESET}" "$2" "${3:+: $3}"
    if [ -n "$4" ]; then
        printf '      %s %s\n' "$DOC_S_HINT" "$4"
    fi
}

# doc_section_body NAME
# サブシェルの中で実行する。診断ファイルを読み込み、check_NAME を呼ぶ。
# 途中で異常終了すると __END__ が出力されず、親がそれを検出する。
doc_section_body() {
    local file found=""
    for file in "$DOC_CHECKS_DIR"/[0-9][0-9]_"$1".sh; do
        [ -f "$file" ] && found="$file"
    done
    # 続けて読み込めないファイルの関数を呼ばないよう、定義まで確認する
    # shellcheck source=/dev/null
    if [ -n "$found" ] && . "$found" 2>/dev/null && declare -F "check_$1" >/dev/null; then
        "check_$1"
    else
        doc_fail "診断ファイルを読み込めません" "$1" "etc/doctor/checks/ を確認してください"
    fi
    doc_emit __END__
}

# doc_run_section NAME TITLE
# 1 つのセクションを実行し、整形と集計を行う。パイプではなくプロセス置換を使うのは、
# bash 3.2 ではパイプの右側がサブシェルになり、集計の変数が失われるため。
doc_run_section() {
    local ended=0 status label detail hint
    DOC_HEADING="$2"
    doc_is_quiet || doc_flush_heading

    while IFS="$DOC_US" read -r status label detail hint; do
        case "$status" in
            PASS) DOC_N_PASS=$((DOC_N_PASS + 1)) ;;
            WARN) DOC_N_WARN=$((DOC_N_WARN + 1)) ;;
            FAIL) DOC_N_FAIL=$((DOC_N_FAIL + 1)) ;;
            SKIP) DOC_N_SKIP=$((DOC_N_SKIP + 1)) ;;
            INFO) ;;
            __END__) ended=1; continue ;;
            *)
                # 結果行でない出力（外部コマンドの漏れなど）は集計しない
                if doc_is_verbose; then
                    printf '      %s\n' "$status"
                fi
                continue
                ;;
        esac
        doc_render "$status" "$label" "$detail" "$hint"
    done < <( ( doc_section_body "$1" ) 2>&1 )

    if [ "$ended" -eq 0 ]; then
        DOC_N_FAIL=$((DOC_N_FAIL + 1))
        doc_render FAIL "診断が異常終了しました" "$1" "doctor の不具合の可能性があります。--verbose で確認してください"
    fi
    DOC_HEADING=""
}

# doc_summary SECONDS: 集計を表示し、FAIL があれば 1 を返す
doc_summary() {
    local warnings="warnings"
    [ "$DOC_N_WARN" -ne 1 ] || warnings="warning"
    printf '\n%sSummary%s\n' "$DOC_C_BOLD" "$DOC_C_RESET"
    printf '  %d passed, %d %s, %d failed, %d skipped  (%ds)\n' \
        "$DOC_N_PASS" "$DOC_N_WARN" "$warnings" "$DOC_N_FAIL" "$DOC_N_SKIP" "$1"
    [ "$DOC_N_FAIL" -eq 0 ]
}
