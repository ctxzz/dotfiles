#!/bin/bash

# zinit の固定の記録（.zsh/zinit.lock）を、各リポジトリの既定の枝の先頭に書き換える（make zinit-lock）。
# 使い方: zinit_lock.sh [<owner>/<repo>]    指定すると、その 1 件だけを上げる
# コミットはしない。1 件でも調べられなければ、ファイルを書き換えずに失敗する。
# 取得済みの本体とプラグインは変えない（make init が切り替える）。
# 設計: docs/design/05b-sources.md

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

if [ -z "${DOTPATH:-}" ]; then
    DOTPATH="$(unset CDPATH; cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/zinit.sh

DATE_PREFIX="# 最後に取得した日付: "
TMP_FILE=""
trap 'if [ -n "$TMP_FILE" ]; then rm -f "$TMP_FILE"; fi' EXIT

fail() {
    e_failure "$1" >&2
    exit 1
}

# remote_head REPO: 取得元の既定の枝の先頭のコミットを出力する
remote_head() {
    local out
    out="$(zinit_git ls-remote "https://github.com/$1" HEAD)" || return 1
    out="${out%%[[:space:]]*}"
    zinit_is_commit "$out" || return 1
    printf '%s\n' "$out"
}

main() {
    local file rows repo old new line name want only="${1:-}" found=0 failed=0 changed="" out="" nl=$'\n'
    [ "$#" -le 1 ] || fail "使い方: zinit_lock.sh [<owner>/<repo>]"
    has git || fail "git がありません"
    file="$(zinit_lock_file)"
    zinit_lock_readable "$file" || fail "固定の記録を読めません: $file"
    [ -z "$(zinit_lock_errors "$file")" ] || fail "固定の記録に、形式の違う行があります。先に直してください: $file"

    rows="$(zinit_lock_rows "$file")"
    [ -n "$rows" ] || fail "固定の記録に、行がありません: $file"
    while read -r repo old; do
        if [ -n "$only" ] && [ "$repo" != "$only" ]; then continue; fi
        found=1
        if ! new="$(remote_head "$repo")"; then
            e_failure "$repo: 取得元の先頭を調べられません" >&2
            failed=1
        elif [ "$new" = "$old" ]; then
            e_success "$repo: 変わりません"
        else
            changed="$changed$repo $old $new$nl"
        fi
    done <<< "$rows"
    [ "$found" -eq 1 ] || fail "固定の記録にありません: $only"
    [ "$failed" -eq 0 ] || fail "調べられないものがあるため、ファイルを書き換えません"
    if [ -z "$changed" ]; then
        e_success "上げるものはありません"
        return 0
    fi

    # 書き換える行のほかは、コメントも並びも変えない
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in "$DATE_PREFIX"*) line="$DATE_PREFIX$(date +%Y-%m-%d)" ;; esac
        # 名前は、zinit_lock_rows と同じく read で取り出す（行頭の空白を取り除く）
        read -r name _ <<< "$line" || :
        while read -r repo old new; do
            if [ -n "$repo" ] && [ "$name" = "$repo" ]; then line="$repo $new"; fi
        done <<< "$changed"
        out="$out$line$nl"
    done < "$file"
    # 途中で失敗しても元のファイルが残るよう、同じディレクトリに作ってから、名前を変える
    TMP_FILE="$(mktemp "$file.XXXXXX")"
    printf '%s' "$out" > "$TMP_FILE"
    chmod 644 "$TMP_FILE"
    # 読み直して、対象の行が新しいコミットになり、ほかの行が変わっていないことを確かめる
    want=""
    while read -r repo old; do
        while read -r name _ new; do
            if [ "$name" = "$repo" ]; then old="$new"; fi
        done <<< "$changed"
        want="${want:+$want$'\n'}$repo $old"
    done <<< "$rows"
    if [ -n "$(zinit_lock_errors "$TMP_FILE")" ] || [ "$(zinit_lock_rows "$TMP_FILE")" != "$want" ]; then
        fail "書き換えた内容が、期待したものと違うため、ファイルを置き換えません: $file"
    fi
    mv -f "$TMP_FILE" "$file"
    TMP_FILE=""

    e_header "書き換えた行"
    while read -r repo old new; do
        [ -n "$repo" ] || continue
        echo "$repo $old -> $new"
        echo "  https://github.com/$repo/compare/$old...$new"
    done <<< "$changed"
    e_header "このあとの手順"
    echo "1. 上の URL で、取得元の差分を読む"
    echo "2. .zsh/zinit.lock の変更をコミットする"
    echo "3. make init を実行して、シェルを開き直す"
}

main "$@"
