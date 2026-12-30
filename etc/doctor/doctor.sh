#!/bin/bash
# 実マシンが dotfiles の期待どおりに構成されているかを診断する（make doctor）。
# 読み取り専用で、ネットワークには接続しない。設計は docs/design/01-doctor.md。
#
# 終了コード: 0 = FAIL なし / 1 = FAIL あり / 2 = 使い方の誤り、DOTPATH が不正
#
# set -e と ERR の trap は使わない。外部コマンドの成否は明示的に受け取る。
set -u
unset CDPATH    # 設定されていると $(cd ... && pwd) の出力が変わる
trap 'exit 130' INT

# nvim や python3 などが mise の shims 経由で起動されても、未導入のバージョンを
# 自動で取得させない。Homebrew の自動更新も止める。
export MISE_OFFLINE=1
export MISE_AUTO_INSTALL=0
export HOMEBREW_NO_AUTO_UPDATE=1

# セクションの一覧（名前:見出し）。診断は checks/NN_<名前>.sh の check_<名前>。
DOC_SECTIONS=(
    "system:System"
    "dotfiles:Dotfiles"
    "git:Git"
    "zsh:Zsh"
    "tmux:Tmux"
    "mise:Mise"
    "nvim:Neovim"
    "claude:Claude Code"
    "platform:Platform"
)

usage() {
    printf '%s\n' \
        "usage: doctor.sh [options]" \
        "" \
        "  -v, --verbose        詳細を表示する" \
        "  -q, --quiet          WARN と FAIL と集計だけを表示する" \
        "      --deep           時間のかかる診断も実行する" \
        "                       （Homebrew を実行し、ネットワークに接続する場合があります）" \
        "      --only LIST      指定したセクションだけを実行する（カンマ区切り）" \
        "      --list           セクション名の一覧を表示して終了する" \
        "      --color          常に色を付ける" \
        "      --no-color       色を付けない" \
        "  -h, --help           この説明を表示して終了する"
}

usage_error() {
    printf 'doctor.sh: %s\n\n' "$1" >&2
    usage >&2
    exit 2
}

list_sections() {
    local entry
    for entry in "${DOC_SECTIONS[@]}"; do
        printf '%s\n' "${entry%%:*}"
    done
}

# check_only LIST: カンマ区切りの各名前が DOC_SECTIONS にあることを確認する
check_only() {
    local rest="$1," name entry found
    while [ -n "$rest" ]; do
        name="${rest%%,*}"
        rest="${rest#*,}"
        found=0
        for entry in "${DOC_SECTIONS[@]}"; do
            [ "${entry%%:*}" = "$name" ] && found=1
        done
        [ "$found" -eq 1 ] || usage_error "未知のセクションです: '$name'（--list で一覧を表示）"
    done
}

main() {
    local verbose=0 quiet=0 deep=0 color="auto" only="" mode="default"

    while [ "$#" -gt 0 ]; do
        case "$1" in
            -v|--verbose) verbose=1 ;;
            -q|--quiet)   quiet=1 ;;
            --deep)       deep=1 ;;
            --only)
                [ "$#" -ge 2 ] || usage_error "--only にはセクション名が必要です"
                check_only "$2"
                only="$2"
                shift
                ;;
            --list)       list_sections; exit 0 ;;
            --color)      color="always" ;;
            --no-color)   [ "$color" = "always" ] || color="never" ;;
            -h|--help)    usage; exit 0 ;;
            *)            usage_error "未知のオプションです: $1" ;;
        esac
        shift
    done
    if [ "$verbose" -eq 1 ] && [ "$quiet" -eq 1 ]; then
        usage_error "--verbose と --quiet は同時に指定できません"
    fi
    [ "$verbose" -eq 1 ] && mode="verbose"
    [ "$quiet" -eq 1 ] && mode="quiet"

    # doctor 自身のコードはこのスクリプトの位置から、診断対象は DOTPATH から読む
    local self_dir root
    case "$0" in
        */*) self_dir="${0%/*}" ;;
        *)   self_dir="." ;;
    esac
    root="$(cd "$self_dir/../.." && pwd)"
    DOTPATH="${DOTPATH:-$root}"
    if [ ! -d "$DOTPATH" ] || [ ! -f "$DOTPATH/Makefile" ] || [ ! -f "$DOTPATH/etc/lib/vital.sh" ]; then
        printf 'doctor.sh: DOTPATH が dotfiles のリポジトリではありません: %s\n' "$DOTPATH" >&2
        exit 2
    fi
    DOTPATH="$(cd "$DOTPATH" && pwd)"
    export DOTPATH

    . "$root/etc/lib/vital.sh"
    . "$root/etc/lib/link.sh"
    . "$root/etc/lib/mise.sh"
    . "$root/etc/lib/verify_source.sh"
    . "$root/etc/lib/zinit.sh"
    . "$root/etc/test/shellcheck_targets.sh"
    . "$root/etc/doctor/lib.sh"
    # DOCTOR_CHECKS_DIR はテスト専用（異常終了の分離を試すため）
    export DOC_CHECKS_DIR="${DOCTOR_CHECKS_DIR:-$root/etc/doctor/checks}"
    doc_configure "$mode" "$deep" "$color"

    if [ "$mode" != "quiet" ]; then
        local hash=""
        if [ -e "$DOTPATH/.git" ]; then
            hash="$(GIT_OPTIONAL_LOCKS=0 git -C "$DOTPATH" rev-parse --short HEAD 2>/dev/null)" || hash=""
        fi
        printf 'Dotfiles Doctor  (%s%s %s)\n' "${hash:+$hash, }" "$(doc_os_name)" "$(uname -m)"
    fi

    local entry name title
    for entry in "${DOC_SECTIONS[@]}"; do
        name="${entry%%:*}"
        title="${entry#*:}"
        if [ -n "$only" ]; then
            case ",$only," in
                *",$name,"*) ;;
                *) continue ;;
            esac
        fi
        if [ "$name" = "platform" ]; then
            case "$(get_os)" in
                osx|linux|win) title="Platform ($(doc_os_name))" ;;
            esac
        fi
        doc_run_section "$name" "$title"
    done

    doc_summary "$SECONDS"
}

main "$@"
exit "$?"
