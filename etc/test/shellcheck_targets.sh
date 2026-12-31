#!/bin/bash
# ShellCheck / zsh -n のチェック対象の定義（shellcheck_test.sh と shellcheck_fix.sh で共有）。
# source して使う（DOTPATH が設定済みであること）。

# list_repo_files は git が追跡しているファイルを、リポジトリからの相対パスで、NUL で区切って出力する。
# 改行などを含む名前も、そのまま渡すためである。変数には NUL を入れられないので、ファイルに書いて使う。
# コンテナの中のように .git が無いときは、すべてのファイルを出力する（コミットの内容だけが写されている）。
# そのときの名前は ./ で始まる
list_repo_files() {
    if [ -e "$DOTPATH/.git" ]; then
        git -C "$DOTPATH" ls-files -z
    else
        (unset CDPATH; cd "$DOTPATH" && find . \( -type f -o -type l \) -print0)
    fi
}

# can_list_repo_files LABEL: list_repo_files に必要なコマンドがあれば 0。無ければ、test_require の決まり
# （手元ではスキップ、CI では失敗）に従って 1 を返す。test_lib.sh を読み込んでから、現在のシェルで呼ぶ
can_list_repo_files() {
    [ ! -e "$DOTPATH/.git" ] || test_require git "$1"
}

# is_repo_file FILE: 相対パス FILE が、リポジトリの中の、通常のファイルか調べる。ファイルは開かない。
#   0 開いてよい / 1 FILE か途中のディレクトリがリンク（リポジトリの外を指しうる） /
#   2 通常のファイルではない（消したファイル、submodule など） / 3 途中のディレクトリの中を調べられない
is_repo_file() {
    local path="$DOTPATH" rest="$1"
    case "/$1/" in */../*) return 1 ;; esac
    while :; do
        path="$path/${rest%%/*}"
        if [ -L "$path" ]; then return 1; fi
        case "$rest" in */*) rest="${rest#*/}" ;; *) break ;; esac
        if [ -d "$path" ] && [ ! -x "$path" ]; then return 3; fi
    done
    [ -f "$path" ] || return 2
}

# write_repo_files DIR: list_repo_files のうち、開いてよいものを DIR/files に、リンクのため開かないものを
# DIR/links に、NUL で区切って書く。一覧を作れないか、調べられないものがあれば、理由を出して 1 を返す
write_repo_files() {
    local file rc failed=0
    list_repo_files > "$1/all" || return 1
    : > "$1/files" || return 1
    : > "$1/links" || return 1
    while IFS= read -r -d '' file; do
        file="${file#./}"
        rc=0
        is_repo_file "$file" || rc=$?
        case "$rc" in
            0) printf '%s\0' "$file" >> "$1/files" || return 1 ;;
            1) printf '%s\0' "$file" >> "$1/links" || return 1 ;;
            3) echo "調べられません: $(display_name "$file")"; failed=1 ;;
        esac
    done < "$1/all"
    return "$failed"
}

# display_name FILE: 表示に使う名前。改行などがあれば、1 行で読めるように引用する
display_name() {
    case "$1" in
        *$'\n'*|*$'\r'*|*$'\t'*|*$'\033'*) printf '%q\n' "$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# show_links FILE: リンクのため調べなかったもの（NUL 区切りの FILE）の、件数と名前だけを出力する
show_links() {
    local file count=0 names=""
    while IFS= read -r -d '' file; do
        count=$((count + 1))
        names="$names  - $(display_name "$file")"$'\n'
    done < "$1"
    if [ "$count" -gt 0 ]; then printf 'リンクのため調べない: %s 件\n%s' "$count" "$names"; fi
}

# list_shellcheck_targets は ShellCheck の対象（bash/sh スクリプト）を 1 行ずつ出力する
list_shellcheck_targets() {
    local f
    for f in \
        "$DOTPATH"/etc/install \
        "$DOTPATH"/etc/lib/*.sh \
        "$DOTPATH"/etc/bench/*.sh \
        "$DOTPATH"/etc/doctor/*.sh \
        "$DOTPATH"/etc/doctor/checks/*.sh \
        "$DOTPATH"/etc/init/*.sh \
        "$DOTPATH"/etc/init/osx/*.sh \
        "$DOTPATH"/etc/init/linux/*.sh \
        "$DOTPATH"/etc/test/*.sh \
        "$DOTPATH"/etc/test/osx/*.sh \
        "$DOTPATH"/etc/test/linux/*.sh \
        "$DOTPATH"/etc/test/win/*.sh \
        "$DOTPATH"/etc/test/integration/*.sh \
        "$DOTPATH"/claude/hooks/*.sh \
        "$DOTPATH"/bin/*
    do
        [ -f "$f" ] || continue
        # ShellCheck は zsh 非対応のため、zsh スクリプトは list_zsh_targets 側で扱う
        head -n 1 "$f" | grep -q 'zsh' && continue
        echo "$f"
    done
}

# list_zsh_targets は zsh -n で構文チェックする zsh スクリプトを 1 行ずつ出力する
list_zsh_targets() {
    local f
    for f in \
        "$DOTPATH"/.zshrc \
        "$DOTPATH"/.zshenv \
        "$DOTPATH"/.zsh/*.zsh \
        "$DOTPATH"/etc/bench/*.zsh \
        "$DOTPATH"/bin/*
    do
        [ -f "$f" ] || continue
        case "$f" in
            "$DOTPATH"/bin/*) head -n 1 "$f" | grep -q 'zsh' || continue ;;
        esac
        echo "$f"
    done
}
