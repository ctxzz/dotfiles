#!/bin/bash
# 設定ファイルを $HOME にコピーする関数（etc/init/osx/ の各スクリプトで共有）。
# source して使う。事前に etc/lib/vital.sh を読み込んでおくこと。
# 設計: docs/design/05a-init-upgrade.md 3.5 節
#
# 方針: 既にあるファイルは利用者のものとして扱う。内容が違っても上書きせず、
# FORCE=1 のときだけ、バックアップを取ってから上書きする。リンクはたどらない。
# 「if place_config ...」のように呼ばれると関数の中で set -e が効かないため、
# 各操作の終了コードを明示的に確認する。

# is_inside_repo DIR REPO
# DIR の物理的な場所（リンクをすべてたどった結果）が REPO と同じか、その配下なら 0 を返す。
# DIR がまだ無ければ、存在する最も近い親で判定する。場所を確かめられないときも、
# 書き込まない側に倒して 0 を返す。比べ方は etc/lib/link.sh の claude_home_state と同じ。
is_inside_repo() {
    local dir="$1" repo="$2" phys repo_phys
    while [ ! -d "$dir" ]; do
        # リンク切れや、ディレクトリでないものが途中にある
        if [ -L "$dir" ] || [ -e "$dir" ]; then return 0; fi
        case "$dir" in
            /*/*) dir="${dir%/*}" ;;
            /*)   dir="/" ;;
            *)    return 0 ;;
        esac
    done
    phys="$(unset CDPATH; cd -P "$dir" 2>/dev/null && pwd -P)" || return 0
    repo_phys="$(unset CDPATH; cd -P "$repo" 2>/dev/null && pwd -P)" || return 0
    case "$phys/" in
        "$repo_phys"/*) return 0 ;;
    esac
    return 1
}

# prepare_config_dir DIR REPO
# DIR に書き込んでよいかを確かめ、よければ作る。確認は mkdir -p より前に行う
# （先に作ると、リンクの先に作ってしまうため）。
# 戻り値: 0 = 書き込んでよい / 1 = 保護のため飛ばす（警告を出す） / 2 = 作れなかった
prepare_config_dir() {
    local dir="$1" repo="$2"
    if [ -L "$dir" ]; then
        e_warning "$dir はシンボリックリンクのため、中のファイルを変更しません"
        return 1
    fi
    if [ -e "$dir" ] && [ ! -d "$dir" ]; then
        e_warning "$dir はディレクトリではないため、変更しません"
        return 1
    fi
    if is_inside_repo "$dir" "$repo"; then
        e_warning "$dir はリポジトリの中を指しているか、場所を確認できないため、何も配置しません"
        return 1
    fi
    if ! mkdir -p "$dir"; then
        e_failure "ディレクトリを作成できませんでした: $dir"
        return 2
    fi
    return 0
}

# place_config SRC DST
# SRC を DST にコピーする。DST の状態を次の順に判定する。
#   シンボリックリンク（リンク切れを含む） -> 警告して維持する（FORCE=1 でも同じ）
#   無い                                   -> コピーする
#   通常のファイルで内容が同じ             -> 何もしない
#   通常のファイルで内容が違う             -> 警告して維持する。FORCE=1 ならバックアップして上書きする
#   それ以外（ディレクトリなど）           -> 警告して維持する（FORCE=1 でも同じ）
# リンクを最初に確かめるのは、リンク切れを「無い」と判定して、リンク先に書き込まないためである。
# 戻り値: 0 = 書いた / 1 = 書かなかった / 2 = 失敗した
place_config() {
    local src="$1" dst="$2" backup tmp
    if [ ! -f "$src" ]; then
        e_failure "コピー元がありません: $src"
        return 2
    fi

    if [ -L "$dst" ]; then
        e_warning "$dst はシンボリックリンクのため変更しません"
        return 1
    elif [ ! -e "$dst" ]; then
        if ! cp "$src" "$dst"; then
            e_failure "コピーできませんでした: $dst"
            return 2
        fi
        e_success "コピーしました: $dst"
        return 0
    elif [ ! -f "$dst" ]; then
        e_warning "$dst は通常のファイルではないため変更しません"
        return 1
    elif cmp -s "$src" "$dst"; then
        e_success "変更はありません: $dst"
        return 1
    fi

    if [ "${FORCE:-}" != "1" ]; then
        e_warning "$dst はリポジトリと内容が違いますが、変更しません（FORCE=1 で上書き）"
        return 1
    fi

    # 既にある名前（リンクを含む）には書かない。利用者のファイルやリンク先を壊さないためである
    backup="$dst.bak.$(date +%Y%m%d%H%M%S)"
    if [ -e "$backup" ] || [ -L "$backup" ]; then
        e_failure "バックアップの名前が既に使われているため、上書きしません: $backup"
        return 2
    fi
    if ! cp -p "$dst" "$backup"; then
        e_failure "バックアップを作成できないため、上書きしません: $dst"
        return 2
    fi
    # 配置先に直接書くと、同じ実体を共有するファイル（ハードリンク）の内容まで変わる。
    # 同じディレクトリの一時ファイルに用意し、名前だけを置き換える。先に配置先を写すのは、
    # 権限を引き継ぐためである（既にあるファイルへの cp は、内容だけを変える）
    if ! tmp="$(mktemp "$dst.tmp.XXXXXXXX")"; then
        e_failure "一時ファイルを作成できないため、上書きしません: $dst"
        return 2
    fi
    if ! cp -p "$dst" "$tmp" || ! cp "$src" "$tmp" || ! mv -f "$tmp" "$dst"; then
        rm -f "$tmp"
        e_failure "上書きに失敗しました: ${dst}（元の内容は ${backup}）"
        return 2
    fi
    e_success "上書きしました: ${dst}（元の内容は ${backup}）"
    return 0
}
