#!/bin/bash

# make init の入口。OS ごとのディレクトリにあるスクリプトを名前順に実行する。
#
# macOS と Linux で実行するのは、番号で始まるもの（NN_<name>.sh）だけである。
# 番号の無いスクリプト（osx/macos_defaults.sh など）は make init では実行されない。
# 何度実行しても安全であること（docs/design/05a-init-upgrade.md 2.1 節）を保つため、
# 更新、OS の設定の変更、アプリの再起動を行うものには番号を付けない。

# Stop script if errors occur
trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# Load vital library that is most important and
# constructed with many minimal functions
# For more information, see etc/README.md
. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/brew.sh

if [ -z "$DOTPATH" ]; then
    # shellcheck disable=SC2016
    echo '$DOTPATH not set' >&2
    exit 1
fi

# Get OS type
OS="$(get_os)"
if [ "$OS" = "unknown" ]; then
    e_failure "Unknown OS type: $(uname)"
    exit 1
fi
e_header "Detected OS: $OS"

# macOS: Homebrew を PATH に通す。見つからなければ 1、設定の誤りや失敗なら 2 を返す
use_brew() {
    local rc=0
    find_brew_prefix || rc=$?
    [ "$rc" -ne 2 ] || return 2
    if has "brew"; then return 0; fi
    [ "$rc" -eq 0 ] || return 1
    activate_brew || return 2
}

# Define script execution function
run_script() {
    local script="$1"
    if [ -f "$script" ]; then
        e_header "$(basename "$script")"
        if [ "${DEBUG:-}" != 1 ]; then
            bash "$script" || {
                e_failure "Failed to execute: $script"
                return 1
            }
        fi
    fi
}

# run_numbered_scripts DIR BASE: DIR の番号付きスクリプトを名前順に実行する。
# 土台の BASE が失敗したら、そこで止める。それ以外は、失敗しても残りを実行し、
# 最後に失敗の一覧を出して終了コード 1 で終わる。
run_numbered_scripts() {
    local dir="$1" base="$2" i name failed=""
    for i in "$dir"/[0-9][0-9]_*.sh; do
        [ -f "$i" ] || continue
        name="$(basename "$i")"
        if run_script "$i"; then
            # 10_brew.sh が入れた直後の Homebrew は、このプロセスの PATH にまだ無い
            # （各スクリプトは別プロセス）。後続の 20_bundle.sh / 40_mise.sh などが
            # brew とそのパッケージを使えるよう、PATH に通す。使えなければ止める。
            # DEBUG=1 では 10_brew.sh を実行していないため、無くても続ける。
            if [ "$name" = "10_brew.sh" ] && [ "${DEBUG:-}" != 1 ]; then
                if ! use_brew || ! has "brew"; then
                    e_failure "Homebrew を使えるようにできないため、残りのスクリプトを実行せずに中止します"
                    exit 1
                fi
            fi
            continue
        fi
        # 土台が使えないまま続けると、後続が中途半端な設定を行うため、ここで止める
        if [ "$name" = "$base" ]; then
            e_failure "$name が失敗したため、残りのスクリプトを実行せずに中止します"
            exit 1
        fi
        failed="$failed $name"
    done
    if [ -n "$failed" ]; then
        e_header "失敗したスクリプトがあります"
        for name in $failed; do
            e_failure "$name"
        done
        exit 1
    fi
}

# Define PowerShell script execution function (for Windows)
run_ps1_script() {
    local script="$1"
    if [ -f "$script" ]; then
        e_header "$(basename "$script")"
        if [ "${DEBUG:-}" != 1 ]; then
            local pwsh
            if has "pwsh"; then
                pwsh="pwsh"
            elif has "powershell.exe"; then
                pwsh="powershell.exe"
            else
                e_failure "PowerShell not found (pwsh or powershell.exe required)"
                return 1
            fi
            "$pwsh" -ExecutionPolicy Bypass -File "$script" || {
                e_failure "Failed to execute: $script"
                return 1
            }
        fi
    fi
}

# Run OS-specific scripts
case "$OS" in
    "osx")
        # macOS scripts
        # 管理者権限が要るのは、Homebrew を導入するときだけである。どこにも無いと
        # 分かってから求め、得られなければ何も実行せずに止まる
        brew_rc=0
        use_brew || brew_rc=$?
        if [ "$brew_rc" -eq 1 ]; then
            e_header "Homebrew の導入に管理者権限が必要です"
            if ! sudo -v; then
                e_failure "管理者権限を確認できないため、中止します"
                exit 1
            fi
        elif [ "$brew_rc" -ne 0 ]; then
            exit 1
        fi

        run_numbered_scripts "$DOTPATH/etc/init/osx" 10_brew.sh
        ;;
    "linux")
        # Linux scripts
        run_numbered_scripts "$DOTPATH/etc/init/linux" 10_install.sh
        ;;
    "win")
        # Windows scripts (executed via PowerShell)
        for i in "$DOTPATH"/etc/init/win/*.ps1; do
            if [ -f "$i" ]; then
                run_ps1_script "$i"
            fi
        done
        ;;
    *)
        e_failure "Unsupported OS: $OS"
        exit 1
        ;;
esac

e_success "$0: Finish!!"
