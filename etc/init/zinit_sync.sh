#!/bin/bash

# 取得済みの zinit の本体とプラグインを、記録（.zsh/zinit.lock）のコミットに切り替える。
# macOS と Linux で共通。make init の zsh の段階（linux/30_zsh.sh と osx/70_zsh.sh）が呼ぶ。
# 新しくは取得しない（取得は、対話シェルの初回の起動が行う）。
# 手を加えた跡があるものは切り替えない。警告があっても、make init を失敗にしない。
# 設計: docs/design/05b-sources.md

trap 'echo Error: $0:$LINENO stopped; exit 1' ERR INT
set -eu

# DOTPATH が未定義の場合、スクリプトの場所から推測する
if [ -z "${DOTPATH:-}" ]; then
    DOTPATH="$(unset CDPATH; cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/zinit.sh

WARNINGS=0
SWITCHED=0
CHECKED=0
LINKED_COMPLETIONS=0   # 補完のディレクトリがリンクだと、警告したか

warn() {
    e_warning "$1"
    WARNINGS=$((WARNINGS + 1))
}

# has_plain_parents ROOT PATH: ROOT から PATH の親までの、どの要素もリンクではないか。
# リンクをたどると、プラグインの外のファイルを消してしまう
has_plain_parents() {
    local dir="$1" rest="$2"
    while :; do
        if [ -L "$dir" ] || [ ! -d "$dir" ]; then return 1; fi
        case "$rest" in */*) ;; *) return 0 ;; esac
        dir="$dir/${rest%%/*}"
        rest="${rest#*/}"
    done
}

# remove_compiled REPO DIR OLD NEW: 切り替えで変わるファイルの .zwc を、切り替える前に消す。
# zsh は、元のファイルが無いか、時刻が同じ秒なら、古い .zwc を使う。切り替えたあとに消すと、
# その間で中断したときに、次の実行では HEAD が一致して、古い .zwc が残り続ける。
# 1 を返したら、切り替えてはいけない（古い .zwc が残るため）
remove_compiled() {
    local repo="$1" dir="$2" old="$3" new="$4" path tracked files=()
    # 終わりに git の成否を足す。差分を途中までしか読めなければ、何も消さない
    while IFS= read -r -d '' path; do
        path="$path.zwc"
        if [ ! -e "$dir/$path" ] && [ ! -L "$dir/$path" ]; then continue; fi
        # 途中がリンクなら、切り替えでリンクのほうが無くなるので、その先は使われない
        if ! has_plain_parents "$dir" "$path"; then
            warn "$repo: リンクの先にあるため、消さずに残します: $dir/$path"
            continue
        fi
        if ! tracked="$(cd "$dir" && zinit_repo_git "$dir" --literal-pathspecs ls-files -- "$path" 2>/dev/null)"; then
            warn "$repo: 追跡されているかを調べられないため、切り替えません: $dir/$path"
            return 1
        fi
        [ -z "$tracked" ] || continue
        if [ -L "$dir/$path" ] || [ ! -f "$dir/$path" ]; then
            warn "$repo: 通常のファイルではない .zwc があるため、切り替えません: $dir/$path"
            return 1
        fi
        files+=("$dir/$path")
    done < <(if zinit_repo_git "$dir" diff --no-renames --name-only -z "$old" "$new" 2>/dev/null; then
        printf ok; else printf failed; fi)
    if [ "$path" != ok ]; then
        warn "$repo: 変わるファイルを調べられないため、切り替えません: $dir"
        return 1
    fi
    [ "${#files[@]}" -gt 0 ] || return 0
    if ! rm -f -- "${files[@]}"; then
        warn "$repo: 古い .zwc を消せないため、切り替えません: $dir"
        return 1
    fi
}

# remove_broken_links REPO DIR: 無くなったファイルを指す、補完のリンクを消す。残すと compinit がエラーを出す。
# 前の実行が途中で止まっていても片付くよう、HEAD がすでに記録と同じ場合にも行う
remove_broken_links() {
    local repo="$1" dir="$2" links link target
    [ "$repo" != "$ZINIT_REPO" ] || return 0
    links="${dir%/plugins/*}/completions"
    # リンクなら、その先は zinit の外で、利用者のものかもしれない。警告は 1 度だけ出す
    if [ -L "$links" ]; then
        [ "$LINKED_COMPLETIONS" -eq 1 ] || warn "補完のディレクトリがリンクのため、壊れた補完のリンクを片付けません: $links"
        LINKED_COMPLETIONS=1
        return 0
    fi
    [ -d "$links" ] || return 0
    for link in "$links"/*; do
        if [ ! -L "$link" ] || [ -e "$link" ]; then continue; fi
        target="$(readlink "$link")" || continue
        case "$target" in
            */../*) ;;
            "$dir"/*) rm -f -- "$link" || warn "$repo: 壊れたリンクを消せません: $link" ;;
        esac
    done
}

# show_new_completions REPO DIR OLD NEW: 増えた補完の使い方を示す。リンクは作らない。
# zinit の決まりをここに写さず、zinit のコマンドを案内する
show_new_completions() {
    local path added=0
    while IFS= read -r -d '' path; do
        case "${path##*/}" in _[!_.]*) added=1 ;; esac
    done < <(zinit_repo_git "$2" diff --no-renames --diff-filter=A --name-only -z "$3" "$4")
    if [ "$added" -eq 1 ]; then
        echo "  補完のファイルが増えています。使うには、zsh で zinit creinstall $1 を実行してください"
    fi
}

# in_progress DIR: 途中で止まっている操作の名前を出力する。無ければ何も出力しない。調べられなければ 1 を返す。
# rebase の途中などは、作業ツリーに変更が無く、HEAD が取得元にあることもある
in_progress() {
    local name path
    for name in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG sequencer; do
        path="$(zinit_repo_git "$1" rev-parse --git-path "$name" 2>/dev/null)" || return 1
        if [ -e "$path" ] || [ -L "$path" ]; then printf '%s\n' "$name"; return 0; fi
    done
}

# foreign_git DIR: DIR の git が、DIR の外の管理ディレクトリを使うなら、その理由を出力する。
# zinit は、DIR と .git を実際のディレクトリとして作る。違えば、利用者が自分で管理している可能性がある。
# そのまま切り替えると、別のリポジトリや worktree の HEAD や index、参照、reflog を変えてしまう。
# .git の中の全体を調べ切れて、リンクが 1 つも無い場合だけ、何も出力しない。git は実行しない
foreign_git() {
    local links
    if [ -L "$1" ]; then echo "ディレクトリがリンク"; return 0; fi
    if [ -L "$1/.git" ]; then echo ".git がリンク"; return 0; fi
    [ -e "$1/.git" ] || return 0   # リポジトリではない。zinit_head が見つける
    # git worktree と git init --separate-git-dir は、.git を、場所を書いたファイルにする
    if [ ! -d "$1/.git" ]; then echo ".git がディレクトリではない"; return 0; fi
    # commondir と、.git の中のリンク（git new-workdir が作る）も、別のリポジトリを指す。
    # git は名前を知っているファイルを使うので、一覧を読めなくても動く。調べ切れなければ見送る
    if [ -e "$1/.git/commondir" ]; then echo ".git の中の commondir が別の場所を指す"; return 0; fi
    if ! links="$(find "$1/.git" -type l -print 2>/dev/null)"; then echo ".git の中を確かめられない"; return 0; fi
    [ -n "$links" ] || return 0
    # find の順は決まっていないので、並べ替えて、最初の 1 件を示す
    links="$(printf '%s\n' "$links" | env LC_ALL=C sort)" || :
    links="${links#"$1/.git/"}"
    echo ".git の中の ${links%%$'\n'*} がリンク"
}

# switch_repo REPO DIR COMMIT: 手を加えた跡が無ければ、DIR を COMMIT に切り替える。
# 切り替えたか、すでに COMMIT なら 0 を、切り替えを見送ったら 1 を返す
switch_repo() {
    local repo="$1" dir="$2" commit="$3" head changes own state message foreign
    foreign="$(foreign_git "$dir")"
    if [ -n "$foreign" ]; then
        warn "$repo: 自分で管理している可能性があるため（${foreign}）、切り替えません。docs/troubleshooting.md の「zinit の固定」を見てください: $dir"
        return 1
    fi
    if ! head="$(zinit_head "$dir")"; then
        warn "$repo: git のリポジトリではないか、読めないため、切り替えません: $dir"
        return 1
    fi
    CHECKED=$((CHECKED + 1))
    [ "$head" != "$commit" ] || return 0

    if ! state="$(in_progress "$dir")"; then
        warn "$repo: 途中の操作の有無を調べられないため、切り替えません: $dir"
        return 1
    fi
    if [ -n "$state" ]; then
        warn "$repo: git の操作が途中のため（${state}）、切り替えません: $dir"
        return 1
    fi
    # zinit は .zwc などを作るので、追跡されていないファイルは見ない
    if ! changes="$(zinit_repo_git "$dir" status --porcelain --untracked-files=no 2>/dev/null)"; then
        warn "$repo: 変更の有無を調べられないため、切り替えません: $dir"
        return 1
    fi
    if [ -n "$changes" ]; then
        warn "$repo: ファイルに変更があるため、切り替えません: $dir"
        return 1
    fi
    # コミット済みの変更も、手を加えた跡である。取得元のどの枝にもタグにも無いコミットがあれば、切り替えない
    if ! own="$(zinit_repo_git "$dir" rev-list --max-count=1 HEAD --not --remotes --tags 2>/dev/null)"; then
        warn "$repo: 手元のコミットの有無を調べられないため、切り替えません: $dir"
        return 1
    fi
    if [ -n "$own" ]; then
        warn "$repo: 取得元に無いコミットがあるため、切り替えません: $dir"
        return 1
    fi

    if ! zinit_repo_git "$dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
        if ! zinit_repo_git "$dir" fetch --quiet origin; then
            warn "$repo: 取得元から取得できないため、切り替えません"
            return 1
        fi
        if ! zinit_repo_git "$dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
            warn "$repo: 記録のコミットが取得元にありません: $commit"
            return 1
        fi
    fi
    remove_compiled "$repo" "$dir" "$head" "$commit" || return 1
    # git checkout は、無視対象のファイルを、既定では黙って上書きする。
    # Ctrl-C でファイルの書き換えの途中に止まると、変更がある状態になり、次の実行で切り替えられない。
    # git は自分でシグナルを受け取るので、無視するだけでは足りない。別のプロセスグループで動かす（set -m）
    if ! message="$(trap '' INT TERM HUP; set -m
        zinit_repo_git "$dir" checkout --quiet --no-overwrite-ignore --detach "$commit" 2>&1 &
        wait "$!")"; then
        warn "$repo: 切り替えに失敗しました。妨げになっているものは、次の git のメッセージにあります: $dir"
        printf '%s\n' "$message" | e_indent
        return 1
    fi
    e_success "$repo: 切り替えました（${head:0:12} -> ${commit:0:12}）"
    SWITCHED=$((SWITCHED + 1))
    [ "$repo" = "$ZINIT_REPO" ] || show_new_completions "$repo" "$dir" "$head" "$commit"
    return 0
}

# sync_repo REPO COMMIT: REPO が取得済みなら、COMMIT にそろえて、壊れた補完のリンクを片付ける。
# 切り替えを見送ったら、利用者が手を加えている途中かもしれないので、補完のリンクにも触れない
sync_repo() {
    local dir
    dir="$(zinit_dir "$1")"
    if [ ! -e "$dir" ] && [ ! -L "$dir" ]; then return 0; fi
    if switch_repo "$1" "$dir" "$2"; then remove_broken_links "$1" "$dir"; fi
}

main() {
    local file rows repo commit
    if [ ! -f "$(zinit_dir "$ZINIT_REPO")/zinit.zsh" ]; then
        e_success "zinit: 未導入（対話シェルの初回の起動で取得します）"
        return 0
    fi
    e_header "zinit の本体とプラグインを、固定したコミットにそろえます"
    file="$(zinit_lock_file)"
    if ! has git; then
        warn "git が無いため、確かめられません"
    elif ! zinit_lock_readable "$file"; then
        warn "固定の記録を読めません: $file"
    else
        [ -z "$(zinit_lock_errors "$file")" ] || warn "固定の記録に、形式の違う行があります: $file"
        rows="$(zinit_lock_rows "$file")"
        if [ -z "$rows" ]; then
            warn "固定の記録に、正しい行が 1 つもありません: $file"
        else
            while IFS= read -r repo; do
                [ -z "$repo" ] || warn "$repo: 固定の記録に行が無いため、確かめられません"
            done <<< "$(zinit_lock_missing "$file")"
        fi
        while read -r repo commit; do
            [ -z "$repo" ] || sync_repo "$repo" "$commit"
        done <<< "$rows"
    fi

    if [ "$WARNINGS" -gt 0 ]; then
        e_warning "zinit: 警告 $WARNINGS 件（切り替え $SWITCHED 件）。対処は docs/troubleshooting.md の「zinit の固定」にあります"
    elif [ "$SWITCHED" -gt 0 ]; then
        e_success "zinit: $SWITCHED 件を切り替えました。開いているシェルには、開き直すと反映されます"
    else
        e_success "zinit: 導入済みの $CHECKED 件は、すべて記録と同じです"
    fi
}

main
