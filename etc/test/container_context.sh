#!/bin/bash
# コンテナのイメージに写すファイルを、コミット済みの内容（HEAD）から用意する。source して使う。
# 設計: docs/design/03c-integration-tests.md 3.2 節
#
# 作業ディレクトリのファイルは写さない。追跡していないファイル（手元のメモや鍵など）や、
# 未コミットの変更が、イメージに入るのを防ぐためである。
#
# 使い方:
#   trap context_cleanup EXIT         # 中断に備えて、先に設定する
#   context_prepare "$DOTPATH" || exit 1    # 対象のコミットも表示する
#   context_check_file "$CONTEXT_DIR" Containerfile || exit 1
#   podman build -f "$CONTEXT_DIR/Containerfile" "$CONTEXT_DIR"
#
# 失敗は 0 でない戻り値で伝え、理由を標準エラーに出す。ファイルの内容は出さない。

CONTEXT_BASE=""     # 作った一時ディレクトリ。context_cleanup が消す
CONTEXT_DIR=""      # その中の、ビルドの対象にするディレクトリ（物理パス）
CONTEXT_COMMIT=""   # 対象のコミットのハッシュ

context_error() {
    printf 'error: %s\n' "$1" >&2
}

# context_env: git が見るリポジトリや、内容の読み方を変える環境変数を取り除く。
# 呼び出し側の環境を変えないよう、サブシェルの中で呼ぶ
context_env() {
    unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_PREFIX GIT_NAMESPACE
    unset GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
    # git replace による置き換えをたどらず、コミットそのものの内容を使う
    export GIT_NO_REPLACE_OBJECTS=1
    # git status に索引を書き直させない
    export GIT_OPTIONAL_LOCKS=0
}

# context_git REPO ARGS...
context_git() {
    local repo="$1"; shift
    (context_env; git -C "$repo" "$@")
}

# context_cleanup: context_prepare が作ったものを消す。作っていなければ何もしない
context_cleanup() {
    [ -n "$CONTEXT_BASE" ] || return 0
    if ! rm -rf -- "$CONTEXT_BASE"; then
        context_error "一時ディレクトリを消せません: $CONTEXT_BASE"
        return 1
    fi
    CONTEXT_BASE="" CONTEXT_DIR=""
}

# context_prepare REPO: 一時ディレクトリに写すものを用意し、CONTEXT_DIR と CONTEXT_COMMIT に入れる。
# 対象のコミットなどを標準出力に表示する。失敗したら、作ったものを消して 1 を返す
context_prepare() {
    local repo="$1" base
    if [ -n "$CONTEXT_BASE" ]; then
        context_error "前に用意したものが残っています: $CONTEXT_BASE"
        return 1
    fi
    # 対象のコミットは、ここで 1 度だけ決める。以後は HEAD を読み直さない
    CONTEXT_COMMIT="$(context_commit "$repo")" || return 1
    if ! CONTEXT_BASE="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-context.XXXXXXXX")"; then
        CONTEXT_BASE=""
        context_error "一時ディレクトリを作れません"
        return 1
    fi
    if base="$(context_physical_dir "$CONTEXT_BASE")"; then
        CONTEXT_BASE="$base"
        CONTEXT_DIR="$base/context"
        # make list-links などが写すものを変えることもあるので、ほかのコマンドの実行がすべて
        # 終わってから、もう一度照合する。そのあとに行うのは、.dockerignore の削除と、保存した
        # 一覧による検査だけである。リンク元は、.dockerignore を消した最後の状態で検査する
        if mkdir "$CONTEXT_DIR" "$base/work" \
            && context_expand "$repo" "$CONTEXT_COMMIT" "$CONTEXT_DIR" "$base/work" \
            && context_verify "$repo" "$CONTEXT_COMMIT" "$CONTEXT_DIR" "$base/work" \
            && context_list_links "$CONTEXT_DIR" "$base/work" \
            && context_describe "$repo" \
            && context_verify "$repo" "$CONTEXT_COMMIT" "$CONTEXT_DIR" "$base/work" \
            && context_drop_ignore "$CONTEXT_DIR" "$base/work" \
            && context_check_links "$CONTEXT_DIR" "$base/work"; then
            return 0
        fi
    fi
    context_error "イメージに写すファイルを用意できませんでした"
    context_cleanup
    return 1
}

# context_commit REPO: 対象のコミットのハッシュを出力する
context_commit() {
    local repo="$1" up commit
    # REPO の直下に .git があり、git がそれを使うことを確かめる。無い場合や壊れている場合に、
    # 親のディレクトリにある別のリポジトリを使わないためである
    if [ ! -e "$repo/.git" ] || ! up="$(context_git "$repo" rev-parse --show-cdup 2>/dev/null)" || [ -n "$up" ]; then
        context_error "Git のリポジトリの直下ではありません: $repo"
        return 1
    fi
    if ! commit="$(context_git "$repo" rev-parse --verify --quiet 'HEAD^{commit}')" || [ -z "$commit" ]; then
        context_error "HEAD のコミットがありません: $repo"
        return 1
    fi
    printf '%s\n' "$commit"
}

# context_expand REPO COMMIT DIR WORK: コミットの内容を DIR に展開する。
# WORK は、作業用のファイルを置く、DIR の外のディレクトリ（ほかの関数も同じ）
context_expand() {
    local repo="$1" commit="$2" dir="$3" work="$4"
    # パイプでつながず、git archive と tar の終了コードを別々に確かめる。
    # 権限は、利用者の設定（tar.umask と umask）に左右されないようにする
    if ! context_git "$repo" -c tar.umask=0022 archive --format=tar "$commit" > "$work/archive.tar"; then
        context_error "git archive に失敗しました"
        return 1
    fi
    if ! (umask 022; unset TAR_OPTIONS; cd "$dir" && tar -xf "$work/archive.tar"); then
        context_error "アーカイブの展開に失敗しました"
        return 1
    fi
    rm -f -- "$work/archive.tar"
}

# context_verify REPO COMMIT DIR WORK: DIR の中身がコミットと一致することを確かめる。
# Git の属性（export-ignore、export-subst、フィルタ）は、リポジトリの外の設定からも指定でき、
# git archive の出力から、ファイルが抜けたり、内容が変わったりするためである。
# コミットは空のディレクトリを記録しないので、一覧に無い空のディレクトリは調べない
context_verify() {
    local repo="$1" commit="$2" dir="$3" work="$4"
    local tab=$'\t' record mode id path target want inner bad=0

    if ! context_git "$repo" ls-tree -r -z --full-tree "$commit" > "$work/tree" || [ ! -s "$work/tree" ]; then
        context_error "コミットの一覧を取得できません"
        return 1
    fi

    # 「種類と権限、名前」の一覧を、コミットと展開先のそれぞれについて作って比べる。
    # 名前は、改行などを含んでも 1 行になるよう %q で書く
    : > "$work/want"; : > "$work/files"; : > "$work/ids"; : > "$work/links"
    while IFS= read -r -d '' record; do
        path="${record#*"$tab"}"
        mode="${record%%"$tab"*}"
        id="${mode##* }"
        mode="${mode%% *}"
        case "$mode" in
            100644|100755)
                printf '%s\0' "$dir/$path" >> "$work/files"
                printf '%s\n' "$id" >> "$work/ids"
                ;;
            120000) printf '%s\t%s\0' "$id" "$path" >> "$work/links" ;;
            160000)
                # submodule の中身は写さない。空のディレクトリとしてあるか、無い
                if [ -e "$dir/$path" ] || [ -L "$dir/$path" ]; then
                    if [ -L "$dir/$path" ] || [ ! -d "$dir/$path" ] \
                        || ! inner="$(ls -A "$dir/$path")" || [ -n "$inner" ]; then
                        context_mismatch "submodule の場所が空のディレクトリでない" "$path"
                        bad=1
                    fi
                fi
                continue
                ;;
            *)
                context_mismatch "扱えない種類（${mode}）" "$path"
                bad=1
                continue
                ;;
        esac
        printf '%s %q\n' "$mode" "$path" >> "$work/want"
    done < "$work/tree"

    if ! context_walk "$dir" > "$work/have"; then
        context_error "展開した内容の一覧を作れません"
        return 1
    fi
    if ! env LC_ALL=C sort "$work/want" > "$work/want.sorted" \
        || ! env LC_ALL=C sort "$work/have" > "$work/have.sorted" \
        || ! env LC_ALL=C comm -23 "$work/want.sorted" "$work/have.sorted" > "$work/missing" \
        || ! env LC_ALL=C comm -13 "$work/want.sorted" "$work/have.sorted" > "$work/extra"; then
        context_error "一覧を比べられません"
        return 1
    fi
    if [ -s "$work/missing" ] || [ -s "$work/extra" ]; then
        sed 's/^/  コミットの項目が展開先に無い: /' "$work/missing" >&2
        sed 's/^/  展開先の項目がコミットに無い: /' "$work/extra" >&2
        bad=1
    fi
    if [ "$bad" -ne 0 ]; then
        context_error "展開した内容が、コミットと一致しません（種類、権限、名前）"
        return 1
    fi

    # 通常のファイルの内容。ファイルごとに git を起動せず、まとめてハッシュを計算する
    if ! (context_env; xargs -0 git -C "$repo" hash-object --no-filters -- < "$work/files" > "$work/hashes"); then
        context_error "展開した内容のハッシュを計算できません"
        return 1
    fi
    if [ "$(wc -l < "$work/hashes")" -ne "$(wc -l < "$work/ids")" ]; then
        context_error "ハッシュの数が、ファイルの数と合いません"
        return 1
    fi
    while IFS= read -r -d '' path <&3 && IFS= read -r want <&4 && IFS= read -r id <&5; do
        if [ "$want" != "$id" ]; then
            context_mismatch "内容が違う" "${path#"$dir/"}"
            bad=1
        fi
    done 3< "$work/files" 4< "$work/ids" 5< "$work/hashes"

    # リンク先。末尾の改行がコマンド置換で消えないよう、x を付けて比べる。readlink に -n を
    # 付けるのは、リンク先が改行で終わるときに、改行を足すかどうかが OS によって違うためである
    while IFS= read -r -d '' record; do
        id="${record%%"$tab"*}"
        path="${record#*"$tab"}"
        want="$(context_git "$repo" cat-file blob "$id" && echo x)"
        target="$(readlink -n "$dir/$path" && echo x)"
        if [ -z "$want" ] || [ "$target" != "$want" ]; then
            context_mismatch "リンク先が違う" "$path"
            bad=1
        fi
    done < "$work/links"

    if [ "$bad" -ne 0 ]; then
        context_error "展開した内容が、コミットと一致しません（内容）"
        return 1
    fi
}

context_mismatch() {
    printf '  %s: %q\n' "$1" "$2" >&2
}

# context_walk DIR: DIR にある、ディレクトリ以外のすべてを「種類と権限、名前」の形で出力する
context_walk() {
    local dir="$1"
    context_walk_kind "$dir" 100755 -type f -perm -100 \
        && context_walk_kind "$dir" 100644 -type f ! -perm -100 \
        && context_walk_kind "$dir" 120000 -type l \
        && context_walk_kind "$dir" other ! -type d ! -type f ! -type l
}

# context_walk_kind DIR LABEL FIND_ARGS...: 条件に合うものを、LABEL を付けて出力する。
# find の失敗を見落とさないよう、最後に目印を出させて確かめる
context_walk_kind() {
    local dir="$1" label="$2" path done_mark=0; shift 2
    while IFS= read -r -d '' path; do
        case "$path" in
            ./*) printf '%s %q\n' "$label" "${path#./}" ;;
            *) done_mark=1 ;;
        esac
    done < <(unset CDPATH; cd "$dir" && find . "$@" -print0 && printf 'done\0')
    [ "$done_mark" -eq 1 ]
}

# context_drop_ignore DIR WORK: 写すものをさらに除く定義を、DIR から無くす。
# コミットの内容だけが入っているので、除く必要が無い
context_drop_ignore() {
    local dir="$1" work="$2"
    # .containerignore と、定義ファイルごとの *.containerignore、*.dockerignore は、
    # .dockerignore より優先される。今は無いので、見つけたら止まる
    if ! (unset CDPATH; cd "$dir" && find . \( -path ./.containerignore \
        -o -name '?*.containerignore' -o -name '?*.dockerignore' \) -print) > "$work/ignores"; then
        context_error "イメージから除くファイルの定義を探せません"
        return 1
    fi
    if [ -s "$work/ignores" ]; then
        sed 's/^/  /' "$work/ignores" >&2
        context_error "イメージから除くファイルの定義があります。写すファイルが欠けるので、使えません"
        return 1
    fi
    if ! rm -f -- "$dir/.dockerignore"; then
        context_error ".dockerignore を消せません"
        return 1
    fi
}

# context_physical_dir DIR: DIR の物理パスを出力する。改行を含むなら 1 を返す。
# 末尾の改行はコマンド置換で消え、別の場所のパスに見えるためである（context_real_path も同じ）
context_physical_dir() {
    local dir nl=$'\n'
    dir="$(unset CDPATH; cd -P -- "$1" && pwd -P && echo x)" || return 1
    dir="${dir%"${nl}x"}"
    case "$dir" in
        *"$nl"*|"") return 1 ;;
    esac
    printf '%s\n' "$dir"
}

# context_real_path PATH: リンクをすべてたどった物理パスを出力する。たどれないか、
# 途中のリンク先か結果に改行があれば、1 を返す
context_real_path() {
    local path="$1" target dir count=0
    while [ -L "$path" ]; do
        count=$((count + 1))
        [ "$count" -le 40 ] || return 1
        target="$(readlink -n "$path" && echo x)" || return 1
        target="${target%x}"
        case "$target" in
            *$'\n'*) return 1 ;;
            /*) path="$target" ;;
            *) path="$(dirname -- "$path")/$target" ;;
        esac
    done
    if [ -d "$path" ]; then
        context_physical_dir "$path"
    elif [ -e "$path" ]; then
        dir="$(context_physical_dir "$(dirname -- "$path")")" || return 1
        printf '%s/%s\n' "$dir" "${path##*/}"
    else
        return 1
    fi
}

# context_check_file DIR REL: DIR の中の REL が、ビルドなどに使えるファイルであることを確かめる。
# 通常のファイルで、リンクではなく、親を含む実体が DIR の中にあること。
# 外を指すリンクは、コミットと一致していても、コミットに無い内容を使わせるためである
context_check_file() {
    local dir="$1" rel="$2" real
    if dir="$(context_physical_dir "$dir")" && [ -f "$dir/$rel" ] && [ ! -L "$dir/$rel" ] \
        && real="$(context_real_path "$dir/$rel")"; then
        case "$real" in
            "$dir"/*) return 0 ;;
        esac
    fi
    context_mismatch "写すものの中にある通常のファイルでない" "$rel"
    context_error "使うファイルに問題があります: $rel"
    return 1
}

# context_list_links DIR WORK: make deploy のリンクの一覧を、DIR の Makefile から取り、
# WORK/list-links に保存する
context_list_links() {
    local dir="$1" work="$2"
    dir="$(context_physical_dir "$dir")" || return 1
    context_check_file "$dir" Makefile || return 1
    # 環境変数（MAKEFLAGS など）と、利用者の HOME を引き継がない
    if ! mkdir -p "$work/home" \
        || ! env -i PATH="$PATH" HOME="$work/home" \
            make -s --no-print-directory -C "$dir" -f Makefile HOME="$work/home" list-links > "$work/list-links"; then
        context_error "make list-links に失敗しました"
        return 1
    fi
    if [ ! -s "$work/list-links" ]; then
        context_error "make list-links の出力が空です"
        return 1
    fi
}

# context_check_links DIR WORK: context_list_links が保存した一覧を使って、make deploy の
# リンク元が、DIR の中にすべてあることを確かめる。コンテナの中の make deploy も、リンク元が
# 無ければ失敗するが、イメージを作る前に知らせるためである。写すものを変えないよう、make は実行しない
context_check_links() {
    local dir="$1" work="$2" tab=$'\t' line kind src rest real bad=0
    dir="$(context_physical_dir "$dir")" || return 1
    if [ ! -s "$work/list-links" ]; then
        context_error "リンクの一覧がありません"
        return 1
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        kind="${line%%"$tab"*}"
        rest="${line#*"$tab"}"
        src="${rest%%"$tab"*}"
        case "$line" in
            *"$tab"*"$tab"*"$tab"*) src="" ;;
            ?*"$tab"?*"$tab"?*) ;;
            *) src="" ;;
        esac
        if [ -z "$src" ]; then
            context_mismatch "make list-links の行が 3 列でない" "$line"
            bad=1
            continue
        fi
        case "$kind" in
            file|skill) ;;
            *) context_mismatch "make list-links の種類が分からない" "$line"; bad=1; continue ;;
        esac
        case "$src" in
            "$dir"/*) ;;
            *) context_mismatch "リンク元が外にある" "$src"; bad=1; continue ;;
        esac
        if ! real="$(context_real_path "$src")"; then
            context_mismatch "リンク元が無いか、たどれない" "${src#"$dir/"}"
            bad=1
            continue
        fi
        case "$real" in
            "$dir"/*) ;;
            *) context_mismatch "リンク元の実体が外にある" "${src#"$dir/"}"; bad=1; continue ;;
        esac
        if [ "$kind" = skill ] && [ ! -d "$src" ]; then
            context_mismatch "skill のリンク元がディレクトリでない" "${src#"$dir/"}"
            bad=1
        fi
    done < "$work/list-links"
    if [ "$bad" -ne 0 ]; then
        context_error "make deploy のリンク元に問題があります"
        return 1
    fi
}

# context_describe REPO: 対象のコミットと、対象に含まれない変更の件数を表示する。
# context_prepare から呼ばれる。変更したファイルの名前と中身は表示しない
context_describe() {
    local repo="$1" short subject record head count=0
    if ! short="$(context_git "$repo" rev-parse --short "$CONTEXT_COMMIT")" \
        || ! subject="$(context_git "$repo" -c log.showSignature=false log -1 --no-color --format=%s "$CONTEXT_COMMIT")"; then
        context_error "対象のコミットを表示できません"
        return 1
    fi
    echo "対象のコミット: $short $subject"
    # 利用者の設定によらず、追跡していないファイルも 1 件ずつ数える
    if ! context_git "$repo" status --porcelain -z --untracked-files=all > "$CONTEXT_BASE/work/status"; then
        context_error "作業ディレクトリの状態を確認できません"
        return 1
    fi
    while IFS= read -r -d '' record; do
        count=$((count + 1))
        # 名前の変更とコピーは、元の名前が次の項目として続く
        case "${record:0:2}" in
            *[RC]*) IFS= read -r -d '' record || true ;;
        esac
    done < "$CONTEXT_BASE/work/status"
    if [ "$count" -gt 0 ]; then
        echo "警告: 作業ディレクトリに、コミットしていない変更や追跡していないファイルが $count 件あります。"
        echo "      それらは対象に含まれません。"
    fi
    # git status は、今の HEAD と比べる
    if ! head="$(context_commit "$repo")"; then
        return 1
    fi
    if [ "$head" != "$CONTEXT_COMMIT" ]; then
        echo "警告: 準備のあいだに HEAD が動きました。対象は、上に表示したコミットのままです。"
        echo "      変更の件数は、新しい HEAD と比べたものです。"
    fi
}
