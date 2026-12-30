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

warn() {
    e_warning "$1"
    WARNINGS=$((WARNINGS + 1))
}

# clean_generated REPO DIR OLD NEW: 切り替えで古くなった、zinit の生成物を片付ける。
# - 変わったファイルの .zwc。zsh は、元のファイルが無いか、時刻が同じ秒なら、古い .zwc を使う
# - 無くなったファイルを指す、補完のリンク。残すと compinit がエラーを出す
# 増えた補完のリンクは作らない。zinit の決まりをここに写さず、zinit のコマンドを案内する
clean_generated() {
    local repo="$1" dir="$2" old="$3" new="$4" path link target added=0
    while IFS= read -r -d '' path; do
        if [ -f "$dir/$path.zwc" ] && [ -z "$(zinit_repo_git "$dir" ls-files -- "$path.zwc")" ]; then
            rm -f -- "$dir/$path.zwc" || warn "$repo: 古いファイルを消せません: $dir/$path.zwc"
        fi
    done < <(zinit_repo_git "$dir" diff --no-renames --name-only -z "$old" "$new")
    [ "$repo" != "$ZINIT_REPO" ] || return 0

    for link in "${dir%/plugins/*}"/completions/*; do
        if [ ! -L "$link" ] || [ -e "$link" ]; then continue; fi
        target="$(readlink "$link")" || continue
        case "$target" in
            "$dir"/*) rm -f -- "$link" || warn "$repo: 壊れたリンクを消せません: $link" ;;
        esac
    done
    while IFS= read -r -d '' path; do
        case "${path##*/}" in _[!_.]*) added=1 ;; esac
    done < <(zinit_repo_git "$dir" diff --no-renames --diff-filter=A --name-only -z "$old" "$new")
    if [ "$added" -eq 1 ]; then
        echo "  補完のファイルが増えています。使うには、zsh で zinit creinstall $repo を実行してください"
    fi
}

# sync_repo REPO COMMIT: REPO が取得済みで、COMMIT と違えば切り替える
sync_repo() {
    local repo="$1" commit="$2" dir head changes own
    dir="$(zinit_dir "$repo")"
    [ -e "$dir" ] || return 0
    if ! head="$(zinit_head "$dir")"; then
        warn "$repo: git のリポジトリではないか、読めないため、切り替えません: $dir"
        return 0
    fi
    [ "$head" != "$commit" ] || return 0

    # zinit は .zwc などを作るので、追跡されていないファイルは見ない
    if ! changes="$(zinit_repo_git "$dir" status --porcelain --untracked-files=no 2>/dev/null)"; then
        warn "$repo: 変更の有無を調べられないため、切り替えません: $dir"
        return 0
    fi
    if [ -n "$changes" ]; then
        warn "$repo: ファイルに変更があるため、切り替えません: $dir"
        return 0
    fi
    # コミット済みの変更も、手を加えた跡である。取得元のどの枝にもタグにも無いコミットがあれば、切り替えない
    if ! own="$(zinit_repo_git "$dir" rev-list --max-count=1 HEAD --not --remotes --tags 2>/dev/null)"; then
        warn "$repo: 手元のコミットの有無を調べられないため、切り替えません: $dir"
        return 0
    fi
    if [ -n "$own" ]; then
        warn "$repo: 取得元に無いコミットがあるため、切り替えません: $dir"
        return 0
    fi

    if ! zinit_repo_git "$dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
        if ! zinit_repo_git "$dir" fetch --quiet origin; then
            warn "$repo: 取得元から取得できないため、切り替えません"
            return 0
        fi
        if ! zinit_repo_git "$dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
            warn "$repo: 記録のコミットが取得元にありません: $commit"
            return 0
        fi
    fi
    if ! zinit_repo_git "$dir" checkout --quiet --detach "$commit"; then
        warn "$repo: 切り替えに失敗しました: $dir"
        return 0
    fi
    e_success "$repo: 切り替えました（${head:0:12} -> ${commit:0:12}）"
    SWITCHED=$((SWITCHED + 1))
    clean_generated "$repo" "$dir" "$head" "$commit"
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
        while read -r repo commit; do
            [ -z "$repo" ] || sync_repo "$repo" "$commit"
        done <<< "$rows"
    fi

    if [ "$WARNINGS" -gt 0 ]; then
        e_warning "zinit: 警告 $WARNINGS 件（切り替え $SWITCHED 件）。対処は README の「zinit の固定」にあります"
    elif [ "$SWITCHED" -gt 0 ]; then
        e_success "zinit: $SWITCHED 件を切り替えました。開いているシェルには、開き直すと反映されます"
    else
        e_success "zinit: 導入済みのものは、すべて記録と同じです"
    fi
}

main
