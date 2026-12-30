#!/bin/bash
# zinit の固定の記録（.zsh/zinit.lock）と、取得済みの本体とプラグインを読む関数。source して使う。
# make init（etc/init/zinit_sync.sh）、make zinit-lock（etc/init/zinit_lock.sh）、make doctor、
# 統合テストが使う。対話シェル（.zsh/60_zinit.zsh）は、同じ形式を zsh で読む。
# 設計: docs/design/05b-sources.md
#
# make doctor も使うので、ここではファイルを作らず、変えない。ヒアドキュメントも使わない
# （bash 3.2 は一時ファイルを作る）。

# zinit の本体の名前。記録の中では、プラグインと同じ形の行になる
ZINIT_REPO="zdharma-continuum/zinit"

# zinit_lock_file: 記録のファイルの場所を出力する
zinit_lock_file() {
    printf '%s\n' "$DOTPATH/.zsh/zinit.lock"
}

# zinit_lock_readable FILE: 記録のファイルを読めるか
zinit_lock_readable() {
    [ -f "$1" ] && [ -r "$1" ]
}

# zinit_is_commit TEXT: 40 桁の 16 進数（小文字）か。
# 範囲（a-f）は、ロケールによって大文字にも一致するので、文字を並べて書く
zinit_is_commit() {
    [ "${#1}" -eq 40 ] || return 1
    case "$1" in
        *[!0123456789abcdef]*) return 1 ;;
    esac
}

# zinit_is_repo TEXT: <owner>/<repo> の形か。パスの一部に使うので、使える文字を限る
zinit_is_repo() {
    case "$1" in
        */*/*|/*|*/|.*|*/.*|*[!0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ._/-]*) return 1 ;;
        */*) return 0 ;;
    esac
    return 1
}

# zinit_lock_rows FILE: 正しい行を「<owner>/<repo> <コミット>」の形で出力する。
# 同じ名前の行が 2 つあれば、はじめの行だけを出す
zinit_lock_rows() {
    local repo commit rest seen=" "
    while read -r repo commit rest || [ -n "$repo" ]; do
        case "$repo" in ""|"#"*) continue ;; esac
        if [ -n "$rest" ] || ! zinit_is_repo "$repo" || ! zinit_is_commit "$commit"; then continue; fi
        case "$seen" in *" $repo "*) continue ;; esac
        seen="$seen$repo "
        printf '%s %s\n' "$repo" "$commit"
    done < "$1"
}

# zinit_lock_errors FILE: 形式の違う行と、名前の重なる行を「<行番号> 行目」の形で出力する
zinit_lock_errors() {
    local repo commit rest seen=" " n=0
    while read -r repo commit rest || [ -n "$repo" ]; do
        n=$((n + 1))
        case "$repo" in ""|"#"*) continue ;; esac
        if [ -n "$rest" ] || ! zinit_is_repo "$repo" || ! zinit_is_commit "$commit"; then
            printf '%s 行目\n' "$n"
            continue
        fi
        case "$seen" in
            *" $repo "*) printf '%s 行目（%s が重なっています）\n' "$n" "$repo" ;;
        esac
        seen="$seen$repo "
    done < "$1"
}

# zinit_plugins FILE: FILE（.zsh/60_zinit.zsh）の zinit light "<owner>/<repo>" の名前を 1 行ずつ出力する
zinit_plugins() {
    sed -n 's/^[[:space:]]*zinit light "\([^"]*\)".*/\1/p' "$1" | sort -u
}

# zinit_lock_missing FILE: 記録に行が要るのに、正しい行が無い名前（本体と、設定にあるプラグイン）を
# 1 行ずつ出力する。make init と make doctor（ZSH-09）が使う
zinit_lock_missing() {
    local repo rows nl=$'\n'
    rows="$nl$(zinit_lock_rows "$1")"
    while IFS= read -r repo; do
        case "$rows" in *"$nl$repo "*) ;; *) printf '%s\n' "$repo" ;; esac
    done < <(printf '%s\n' "$ZINIT_REPO"; zinit_plugins "$DOTPATH/.zsh/60_zinit.zsh")
}

# zinit_dir REPO: REPO を取得する場所を出力する（.zshenv の ZINIT_HOME と、zinit の決まり）
zinit_dir() {
    local base="${XDG_DATA_HOME:-$HOME/.local/share}/zinit"
    if [ "$1" = "$ZINIT_REPO" ]; then
        printf '%s\n' "$base/zinit.git"
    else
        printf '%s\n' "$base/plugins/${1%%/*}---${1#*/}"
    fi
}

# zinit_git ARGS...: 利用者の Git の設定と環境変数の影響を受けずに、git を実行する。
# GIT_DIR などがあると、別のリポジトリを変えてしまう。core.hooksPath と submodule.recurse は、
# 取り出しの動作を変える。通信に使う証明書の指定（GIT_SSL_*）だけは残す。
# GIT_CONFIG_GLOBAL は Git 2.32 からなので、動作を変える設定は -c でも打ち消す
zinit_git() {
    (
        unset CDPATH
        for name in "${!GIT_@}"; do
            case "$name" in
                GIT_SSL_CAINFO|GIT_SSL_CAPATH) ;;
                *) unset "$name" ;;
            esac
        done
        export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0
        exec git -c core.hooksPath=/dev/null -c core.fsmonitor=false -c submodule.recurse=false \
            -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 "$@" < /dev/null
    )
}

# zinit_repo_git DIR ARGS...: DIR そのもののリポジトリに対して git を実行する。
# DIR がリポジトリでないときに、親のディレクトリのリポジトリを使わない
zinit_repo_git() {
    local dir="$1"; shift
    zinit_git --git-dir="$dir/.git" --work-tree="$dir" "$@"
}

# zinit_head DIR: DIR のリポジトリの HEAD のコミットを出力する。リポジトリでなければ 1 を返す
zinit_head() {
    [ -e "$1/.git" ] || return 1
    zinit_repo_git "$1" rev-parse --verify --quiet HEAD 2>/dev/null
}
