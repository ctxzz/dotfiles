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

# uninstall_guard HOME_DIR REPO
# REPO を削除してよければ 0 を返す。Claude Code の状態を失うおそれがあれば、
# 理由を標準エラーに出して 1 を返す。ファイルシステムは変更しない。
# 確かめられなかったことを、「無い」とはみなさない。検索の権限が無いディレクトリでは、
# 中にあるものについて [ -e ] も [ -L ] も偽になるので、先に検索できることを確かめる。
uninstall_guard() {
    local home_dir="$1" repo="$2" state entries
    if [ ! -d "$home_dir" ] || [ ! -x "$home_dir" ]; then
        {
            echo "error: HOME（${home_dir}）を確認できないため、削除を中止します。"
            echo "       ディレクトリがあることと、検索の権限（x）があることを確認してください。"
        } >&2
        return 1
    fi
    if [ ! -d "$repo" ] || [ ! -x "$repo" ]; then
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
                echo "       README の「~/.claude の移行」を参照してください。"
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
