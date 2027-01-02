#!/bin/bash
# リンクの状態を判定する関数（etc/doctor と etc/test で共有）。source して使う。

# link_state SRC DST
# DST が SRC へのリンクとしてどの状態にあるかを 1 語で標準出力に返す。
# ファイルシステムは変更しない。戻り値は常に 0。
#   src_missing  SRC が存在しない
#   ok           DST は SRC へのリンク
#   broken       DST はリンクだが、リンク先が存在しない
#   foreign      DST はリンクだが、別の場所を指している
#   conflict     DST はリンクでない実ファイルまたは実ディレクトリ
#   missing      DST が存在しない
link_state() {
    local src="$1" dst="$2"

    if [ ! -e "$src" ]; then
        echo "src_missing"
    elif [ -L "$dst" ]; then
        # -ef は、DOTPATH がリンク経由のパス（macOS の /tmp など）で文字列が
        # 一致しなくても、実体が同じなら正常とみなすために使う
        if [ "$(readlink "$dst")" = "$src" ] || [ "$dst" -ef "$src" ]; then
            echo "ok"
        elif [ ! -e "$dst" ]; then
            echo "broken"
        else
            echo "foreign"
        fi
    elif [ -e "$dst" ]; then
        echo "conflict"
    else
        echo "missing"
    fi
    return 0
}

# link_src_state SRC DST
# DST（リンクではない実ファイルか実ディレクトリ）を別の名前に移しても、SRC が見えるかどうかを、
# 1 語で標準出力に返す。どちらも絶対パスで渡す。ファイルシステムは変更しない。
#   clear   SRC をたどる途中にも、たどった先にも、DST は無い
#   inside  SRC をたどると、DST そのものか、その中を通る。DST を移すと、SRC は見えなくなる
# 判定できなければ、何も出力せずに 1 を返す。呼び出し側は、clear のときだけ DST を移すこと。
#
# SRC を / から 1 要素ずつたどり、リンクはリンク先に読み替える。そのため dir は、いつもリンクを
# 含まない物理的なパスである。最後の実体だけを比べると、DST の中のリンクを経て外に出る場合を見落とす。
# 同じものかどうかは、文字列ではなく -ef で比べる。~/.zsh と ~/.zshrc のような似た名前を取り違えず、
# 大文字と小文字を区別しないファイルシステム（macOS の既定）で、違う書き方のパスも見落とさない。
link_src_state() {
    if [ ! -e "$2" ] || [ -L "$2" ]; then return 1; fi
    walk_link_src "$1" "$2"
}

# link_dst_state SRC DST
# DST（リンク、実ファイル、実ディレクトリのどれか）を SRC へのリンクに置き換えても、SRC が見えるか
# どうかを返す。語と戻り値は link_src_state と同じで、DST がリンクでなければ、結果も同じである。
# DST がリンクのときに比べるのは、そのリンク自身であり、リンクの先ではない。SRC と DST が同じものを
# 指していても、SRC をたどる途中に DST が無ければ、置き換えたあとも読めるので、clear とする。
link_dst_state() {
    if [ -L "$2" ]; then
        walk_link_src "$1" "$2"
    else
        link_src_state "$1" "$2"
    fi
}

# link_inode PATH: PATH の i ノード番号を標準出力に返す。リンクなら、その先ではなくリンク自身の番号。
# 調べられなければ 1 を返す
link_inode() {
    local out
    out="$(ls -di "$1")" || return 1
    out="${out#"${out%%[0-9]*}"}"
    out="${out%%[!0-9]*}"
    [ -n "$out" ] || return 1
    printf '%s\n' "$out"
}

# walk_link_src SRC DST: link_src_state と link_dst_state の本体
walk_link_src() {
    local dst="$2" rest="${1#/}" dir="" path name target depth=0 inode dst_inode=""
    case "$1" in /*) ;; *) return 1 ;; esac
    case "$dst" in /*) ;; *) return 1 ;; esac
    if [ -L "$dst" ]; then dst_inode="$(link_inode "$dst")" || return 1; fi
    while [ -n "$rest" ]; do
        name="${rest%%/*}"
        case "$rest" in
            */*) rest="${rest#*/}" ;;
            *) rest="" ;;
        esac
        case "$name" in
            ""|.) continue ;;
            ..) dir="${dir%/*}"; continue ;;
        esac
        path="$dir/$name"
        if [ -L "$path" ]; then
            # -ef はリンクをたどった先を比べるので、リンク自身は i ノード番号で比べる。名前の文字列では、
            # 大文字と小文字だけが違う書き方を見落とす。親も比べるのは、下のファイルの場合と同じ理由である
            if [ -n "$dst_inode" ] && [ "$dir/." -ef "${dst%/*}/." ]; then
                inode="$(link_inode "$path")" || return 1
                if [ "$inode" = "$dst_inode" ]; then echo inside; return 0; fi
            fi
            depth=$((depth + 1))
            [ "$depth" -le 40 ] || return 1
            # 末尾の改行を失わないよう、目印を付けて読み取る（walk_parents と同じ）
            target="$(readlink -n "$path" && printf x)" || return 1
            target="${target%x}"
            [ -n "$target" ] || return 1
            case "$target" in /*) dir="" ;; esac
            rest="$target/$rest"
            continue
        fi
        [ -e "$path" ] || return 1
        # ファイルは、親のディレクトリも同じときだけ、同じものとみなす。ほかのディレクトリにある
        # ハードリンクは、DST を移しても残るためである
        if [ -z "$dst_inode" ] && [ "$path" -ef "$dst" ] && { [ -d "$path" ] || [ "$dir/." -ef "${dst%/*}/." ]; }; then
            echo inside
            return 0
        fi
        dir="$path"
    done
    echo clear
}

# claude_home_state PATH REPO
# PATH（通常は $HOME/.claude）の状態を 1 語で標準出力に返す。
# ファイルシステムは変更しない。戻り値は常に 0。
#   dir      リンクではない実ディレクトリ
#   broken   ディレクトリではない。または、リンクをたどった先がディレクトリでない
#   absent   存在しない
#   inside   リンクで、たどった先が REPO と同じか、その配下
#   outside  リンクで、たどった先が REPO の外
# 相対リンクや多段のリンクも正しく扱うため、readlink の文字列ではなく物理パスで比べる。
claude_home_state() {
    local path="$1" repo="$2" phys repo_phys
    if [ ! -L "$path" ]; then
        if [ -d "$path" ]; then echo dir
        elif [ -e "$path" ]; then echo broken
        else echo absent
        fi
        return 0
    fi
    if [ ! -d "$path" ]; then echo broken; return 0; fi
    phys="$(unset CDPATH; cd -P "$path" 2>/dev/null && pwd -P)" || { echo broken; return 0; }
    repo_phys="$(unset CDPATH; cd -P "$repo" 2>/dev/null && pwd -P)" || { echo broken; return 0; }
    # 末尾に / を付けて、REPO-backup のような類似名を配下と誤判定しないようにする
    case "$phys/" in
        "$repo_phys"/*) echo inside ;;
        *) echo outside ;;
    esac
}

# claude_hooks_state PATH
# PATH（通常は $HOME/.claude/hooks）の状態を 1 語で標準出力に返す。
# ファイルシステムは変更しない。戻り値は常に 0。
#   absent  存在しない
#   dir     リンクではない実ディレクトリ
#   link    リンク（リンク先が何であっても。壊れたリンクを含む）
#   other   それ以外（通常のファイルなど）
# リンクの場合は、リンク先によらず書き込まない。リポジトリの claude/hooks を指していると、
# 中のファイルは追跡しているファイルそのものだからである。
claude_hooks_state() {
    if [ -L "$1" ]; then echo link
    elif [ -d "$1" ]; then echo dir
    elif [ -e "$1" ]; then echo other
    else echo absent
    fi
    return 0
}

# is_searchable_dir DIR
# DIR がディレクトリで（リンクはたどる）、検索の権限（x）があれば 0 を返す。
# 検索の権限が無いディレクトリでは、中にあるものについて [ -e ] も [ -L ] も偽になる。
# 中に「無い」ことを確かめたといえるのは、これが 0 を返すときだけである。
is_searchable_dir() {
    [ -d "$1" ] && [ -x "$1" ]
}

# can_confirm_absence PATH
# PATH（絶対パス）が見えないとき、本当に無いといえるなら 0 を返す。確かめられなければ、
# 原因のディレクトリかリンクを標準出力に返し、1 を返す。ファイルシステムは変更しない。
#   0  親までのディレクトリをすべて検索できる。または、途中のディレクトリが本当に無い
#   1  途中のディレクトリを検索できない。または、途中のリンクをたどれず、その先が
#      本当に無いことも確かめられない（輪になっている、たどる回数が多すぎるなど）
can_confirm_absence() {
    local rc=0
    walk_parents "$1" 0 || rc=$?
    case "$rc" in
        0|3) return 0 ;;
        *) return 1 ;;
    esac
}

# walk_parents PATH DEPTH
# can_confirm_absence の本体。PATH の親までのディレクトリを / から順に調べる。
# DEPTH は、これまでにたどったリンクの数。輪になったリンクで止まるために数える。
#   0  すべて検索できる
#   1  確かめられない（原因を標準出力に返す）
#   3  途中のディレクトリが本当に無いか、ディレクトリではない
walk_parents() {
    local rest="${1#/}" depth="$2" dir="/" target rc
    while :; do
        if [ -d "$dir" ]; then
            is_searchable_dir "$dir" || { printf '%s\n' "$dir"; return 1; }
        elif [ -e "$dir" ] || [ ! -L "$dir" ]; then
            return 3
        else
            # たどれないリンク。その先が本当に無いのか、確かめられないだけなのかを調べる
            [ "$depth" -lt 40 ] || { printf '%s\n' "$dir"; return 1; }
            # コマンド置換は末尾の改行をすべて取り除くので、目印を付けて読み取る。
            # readlink が改行を加えるかどうかは、リンク先が改行で終わるときに OS によって違うので、
            # -n で加えさせない
            target="$(readlink -n "$dir" && printf x)" || { printf '%s\n' "$dir"; return 1; }
            target="${target%x}"
            case "$target" in
                /*) ;;
                *) target="${dir%/*}/$target" ;;
            esac
            # リンク先そのものも調べるよう、その中のものとして渡す
            rc=0
            walk_parents "$target/." "$((depth + 1))" || rc=$?
            # 1 段ずつならたどれても、OS は dir をたどれなかったので、確かめられたとはみなさない
            [ "$rc" -ne 0 ] || { printf '%s\n' "$dir"; return 1; }
            return "$rc"
        fi
        # 最後の要素は PATH そのものなので、調べない
        case "$rest" in
            */*) dir="${dir%/}/${rest%%/*}"; rest="${rest#*/}" ;;
            *) return 0 ;;
        esac
    done
}

# uninstall_guard HOME_DIR REPO
# REPO を削除してよければ 0 を返す。Claude Code の状態を失うおそれがあれば、
# 理由を標準エラーに出して 1 を返す。ファイルシステムは変更しない。
# 確かめられなかったことを、「無い」とはみなさない。先に、検索できることを確かめる。
uninstall_guard() {
    local home_dir="$1" repo="$2" state entries
    if ! is_searchable_dir "$home_dir"; then
        {
            echo "error: HOME（${home_dir}）を確認できないため、削除を中止します。"
            echo "       ディレクトリがあることと、検索の権限（x）があることを確認してください。"
        } >&2
        return 1
    fi
    if ! is_searchable_dir "$repo"; then
        {
            echo "error: リポジトリ（${repo}）を確認できないため、削除を中止します。"
            echo "       ディレクトリがあることと、検索の権限（x）があることを確認してください。"
        } >&2
        return 1
    fi
    # 失敗した場合は、出力が何であっても使わない（下の「*」で中止する）
    state="$(claude_home_state "$home_dir/.claude" "$repo")" || state=""
    case "$state" in
        dir|absent|outside) ;;
        inside)
            {
                echo "error: ~/.claude がリポジトリ内（${repo}）を指しています。"
                echo "       削除すると Claude Code の状態が失われます。"
                echo "       docs/migration-claude-dir.md の「~/.claude の移行」を参照してください。"
            } >&2
            return 1
            ;;
        broken)
            {
                echo "error: ~/.claude が壊れたリンク、またはディレクトリではありません。"
                echo "       安全に削除できるかどうかを確認できません。~/.claude のリンク先を確認してください。"
            } >&2
            return 1
            ;;
        *)
            echo "error: ~/.claude の状態を確認できません。安全のため、削除を中止します。" >&2
            return 1
            ;;
    esac

    # ~/.claude の状態によらず、リポジトリ側に残っている状態を守る
    if [ ! -e "$repo/.claude" ] && [ ! -L "$repo/.claude" ]; then
        return 0
    fi
    # -A はドットで始まる名前と壊れたリンクも出力する。末尾の . は、
    # 「空」と「改行だけの名前がある」を区別するための目印
    if ! entries="$(ls -A "$repo/.claude/" 2>/dev/null && echo .)"; then
        {
            echo "error: $repo/.claude の中身を確認できません。"
            echo "       Claude Code の状態がある可能性があるため、中止します。"
        } >&2
        return 1
    fi
    if [ "$entries" != "." ]; then
        {
            echo "error: $repo/.claude にデータがあります。"
            echo "       Claude Code の状態である可能性があります。"
            echo "       必要なら ~/.claude へ移動し、不要なら削除してから、もう一度実行してください。"
        } >&2
        return 1
    fi
    return 0
}
