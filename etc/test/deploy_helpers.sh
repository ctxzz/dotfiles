#!/bin/bash
# make deploy / clean / uninstall のテストで共有する補助関数。source して使う
# （DOTPATH が設定済みであること）。

# run_make REPO HOME_DIR ARGS...
# 環境変数を引き継がずに make を呼ぶ。HOME はコマンドラインでも指定する。
# 「make HOME=/some/path test」のように起動されると、MAKEFLAGS で伝わる HOME が
# シェルで設定した HOME より優先されるためである。
run_make() {
    local repo="$1" home="$2"; shift 2
    env -i PATH="$PATH" HOME="$home" make -s --no-print-directory -C "$repo" HOME="$home" "$@"
}

# list_dotfiles REPO: Makefile の DOTFILES を 1 行 1 件で出力する
# （list-links のうち、配置先が HOME の直下にあるもの）
list_dotfiles() {
    run_make "$1" /home-dir list-links | awk -F '\t' '{
        name = substr($3, length("/home-dir/") + 1)
        if (index(name, "/") == 0) print name
    }'
}

# list_skills REPO: Makefile の CLAUDE_SKILLS を 1 行 1 件で出力する
list_skills() {
    run_make "$1" /home-dir list-links | sed -n 's|^skill.*/home-dir/\.claude/skills/||p'
}

# path_is_supported PATH: テストに使ってよいパスか調べる。
# 英数字と / . _ - 空白 だけでできていれば 0 を返す。引用符、$、バッククォート、
# 改行などは、make かシェルが別の意味に解釈し、一時ディレクトリの外を操作しうる。
# [a-z] のような範囲はロケールによって意味が変わるため、文字をすべて書く。
path_is_supported() {
    case "$1" in
        ""|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._\ -]*) return 1 ;;
    esac
    return 0
}

# require_supported_path PATH: 扱えないパスなら、標準エラーに理由を出して 1 を返す
require_supported_path() {
    path_is_supported "$1" && return 0
    printf 'error: 一時ディレクトリのパスに、テストで扱えない文字があります: %q\n' "$1" >&2
    echo "       英数字と / . _ - 空白 だけのパスを TMPDIR に指定してください。" >&2
    return 1
}

# make_test_home: テストの基点にする一時ディレクトリを TMPDIR の下に作り、物理パスを
# 出力する。扱えないパスなら、作ったものを消して 1 を返す。make は実行しない。
make_test_home() {
    local dir phys
    dir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-test.XXXXXXXX")" || return 1
    phys="$(unset CDPATH; cd -P "$dir" && pwd -P)" || phys=""
    if ! require_supported_path "$phys"; then
        rmdir "$dir"
        return 1
    fi
    printf '%s\n' "$phys"
}

# new_tmp_dir: 一時ディレクトリを作り、物理パスを NEW_DIR に入れる。
# TEST_HOME の下に作るので、テストの終了時にまとめて削除される。
# 作ったものは TMP_DIRS（1 行 1 件）に記録し、破壊的なテストの安全確認に使う。
TMP_DIRS=""
NEW_DIR=""
new_tmp_dir() {
    NEW_DIR="$(mktemp -d "$TEST_HOME/tmp.XXXXXXXX")" || exit 1
    NEW_DIR="$(unset CDPATH; cd -P "$NEW_DIR" && pwd -P)" || exit 1
    require_supported_path "$NEW_DIR" || exit 1
    TMP_DIRS="${TMP_DIRS}${NEW_DIR}
"
}

# make_fixture REPO: 最小構成のリポジトリを REPO に作る。
# Makefile、etc/lib/、claude/hooks/ だけが本物の写しで、ほかは空のファイルかディレクトリにする。
# skill は、Makefile の一覧にある名前で、中身が 1 行だけのものを作る。
make_fixture() {
    local repo="$1" name
    mkdir -p "$repo/etc" "$repo/nvim" "$repo/claude/skills" || return 1
    cp "$DOTPATH/Makefile" "$repo/Makefile" || return 1
    cp -R "$DOTPATH/etc/lib" "$repo/etc/lib" || return 1
    cp -R "$DOTPATH/claude/hooks" "$repo/claude/hooks" || return 1
    while IFS= read -r name; do
        if [ -d "$DOTPATH/$name" ]; then
            mkdir "$repo/$name" || return 1
        else
            : > "$repo/$name" || return 1
        fi
    done < <(list_dotfiles "$DOTPATH")
    for name in CLAUDE.md settings.json ai.env; do
        echo "fixture $name" > "$repo/claude/$name" || return 1
    done
    while IFS= read -r name; do
        mkdir "$repo/claude/skills/$name" || return 1
        echo "fixture $name" > "$repo/claude/skills/$name/SKILL.md" || return 1
    done < <(list_skills "$DOTPATH")
}

# list_tree DIR: DIR の中身を、ドットで始まる名前も含めて一覧にする
list_tree() {
    (unset CDPATH; cd "$1" && find . | env LC_ALL=C sort)
}

# ファイルの状態を調べる関数
is_real_dir() { [ -d "$1" ] && [ ! -L "$1" ]; }
is_real_file() { [ -f "$1" ] && [ ! -L "$1" ]; }
is_absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
links_to() { [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ]; }
has_content() { is_real_file "$1" && [ "$(cat "$1")" = "$2" ]; }
# no_backup DIR [find のオプション]: 名前に .bak. を含むものが無い
no_backup() {
    local dir="$1"; shift
    [ -z "$(find "$dir" "$@" -name '*.bak.*')" ]
}

# 実リポジトリの場所。破壊的なテストの対象がこれと重ならないことを確かめる。
REAL_REPO="$DOTPATH"

# uninstall_is_safe REPO HOME_DIR: make uninstall を実行してよい fixture か調べる
# （docs/design/03a-deploy-targets.md 4.2 節の安全条件 1 〜 5）。
# 満たさない条件があれば、標準エラーに理由を出して 1 を返す。
uninstall_is_safe() {
    local repo home real dir root="" home_dir="" out count=0 kind src dst
    if ! repo="$(unset CDPATH; cd -P "$1" 2>/dev/null && pwd -P)" \
        || ! home="$(unset CDPATH; cd -P "$2" 2>/dev/null && pwd -P)" \
        || ! real="$(unset CDPATH; cd -P "$REAL_REPO" 2>/dev/null && pwd -P)" \
        || [ -z "$repo" ] || [ -z "$home" ] || [ -z "$real" ]; then
        echo "unsafe: 物理パスを確認できない" >&2
        return 1
    fi
    while IFS= read -r dir; do
        [ -n "$dir" ] || continue
        case "$repo" in "$dir"/*) root="$dir" ;; esac
        if [ "$home" = "$dir" ]; then home_dir="$dir"; fi
    done < <(printf '%s' "$TMP_DIRS")

    # 1. fixture が、テストが作った一時ディレクトリの配下にある
    if [ -z "$root" ]; then
        echo "unsafe 1: fixture が一時ディレクトリの配下にない: $repo" >&2
        return 1
    fi
    # 2. fixture と実リポジトリが、同じでも互いの配下でもない
    case "$repo/" in
        "$real"/*) echo "unsafe 2: fixture が実リポジトリと重なる: $repo" >&2; return 1 ;;
    esac
    case "$real/" in
        "$repo"/*) echo "unsafe 2: 実リポジトリが fixture の配下にある: $repo" >&2; return 1 ;;
    esac
    # 3. HOME が、テストが作った別の一時ディレクトリである
    if [ -z "$home_dir" ] || [ "$home_dir" = "$root" ]; then
        echo "unsafe 3: HOME が別の一時ディレクトリではない: $home" >&2
        return 1
    fi
    # 4. 削除の対象になる DOTPATH が fixture である
    out="$(run_make "$repo" "$home" print-dotpath)" || out=""
    if [ "$out" != "$repo" ]; then
        echo "unsafe 4: DOTPATH が fixture ではない: ${out}" >&2
        return 1
    fi
    # 5. リンク元がすべて fixture の配下、配置先がすべて HOME の配下である
    out="$(run_make "$repo" "$home" list-links)" || out=""
    while IFS=$'\t' read -r kind src dst; do
        count=$((count + 1))
        case "$src" in
            *..*|"") src="" ;;
            "$repo"/*) ;;
            *) src="" ;;
        esac
        case "$dst" in
            *..*|"") dst="" ;;
            "$home"/*) ;;
            *) dst="" ;;
        esac
        if [ -z "$kind" ] || [ -z "$src" ] || [ -z "$dst" ]; then
            echo "unsafe 5: list-links の $count 行目が fixture と HOME の外を指す" >&2
            return 1
        fi
    done < <(printf '%s\n' "$out")
    return 0
}

# run_uninstall REPO HOME_DIR [-i]: 安全条件をすべて満たすときだけ make uninstall を実行する。
# 満たさなければ実行せずに 99 を返す。テストから make uninstall を呼ぶ唯一の経路。
# 3 つ目の引数は -i だけを受け付ける。DOTPATH=... などを渡すと、確認した内容と
# 実行の対象が変わってしまうためである。
run_uninstall() {
    local repo home
    case "$#:${3:-}" in
        2:|3:-i) ;;
        *) echo "unsafe: 想定外の引数" >&2; return 99 ;;
    esac
    uninstall_is_safe "$1" "$2" || return 99
    repo="$(unset CDPATH; cd -P "$1" && pwd -P)" || return 99
    home="$(unset CDPATH; cd -P "$2" && pwd -P)" || return 99
    if [ "$#" -eq 3 ]; then
        run_make "$repo" "$home" -i uninstall
    else
        run_make "$repo" "$home" uninstall
    fi
}

# makeflags_for_home DIR: HOME=DIR を伝える MAKEFLAGS の値を MAKEFLAGS_HOME に入れる。
# 呼び出し元の ng と TEST_HOME を使う。環境変数の HOME よりも優先されること（X-02 と X-05 の前提）を list-links で確かめ、
# 成り立たなければ 1 を返す。前提の確認なので、MAKEFLAGS を消す run_make は使わない。
MAKEFLAGS_HOME=""
makeflags_for_home() {
    local escaped links
    # MAKEFLAGS の中では、空白をバックスラッシュで表す
    escaped="$(printf '%s\n' "$1" | sed 's/ /\\ /g')"
    MAKEFLAGS_HOME="-- HOME=$escaped"
    links="$(MAKEFLAGS="$MAKEFLAGS_HOME" HOME="$TEST_HOME" make -s --no-print-directory -C "$DOTPATH" list-links)" || links=""
    if ! contains "$links" "$1/.zshrc"; then
        ng "MAKEFLAGS で HOME を指定する前提が成り立たない"
        return 1
    fi
}

# remember_repo [DIR]: リポジトリ（既定は実リポジトリ）の状態を覚える。
# repo_is_unchanged: 覚えたときから変わっていなければ 0。どちらかで状態を調べられなければ 1
REPO_DIR=""
REPO_BEFORE=""
remember_repo() {
    REPO_DIR="${1:-$DOTPATH}"
    REPO_BEFORE="$(repo_status "$REPO_DIR")" || REPO_BEFORE=""
}
repo_is_unchanged() {
    local after
    [ -n "$REPO_BEFORE" ] && after="$(repo_status "$REPO_DIR")" && [ "$after" = "$REPO_BEFORE" ]
}
# repo_status DIR: DIR の状態を出力する。調べられなければ、理由を出して 1 を返す。
# git で調べられるときは、直下の一覧と git status。呼び出し元の Git の変数（GIT_DIR など）は使わない。
# .git か git が無いとき（make test-container の中など）は、すべてのファイルの一覧
repo_status() {
    if [ -e "$1/.git" ] && has git; then
        (unset CDPATH; cd "$1" && find . -maxdepth 1 | env LC_ALL=C sort) || return 1
        if ! (unset "${!GIT_@}"; GIT_OPTIONAL_LOCKS=0 git -C "$1" status --porcelain); then
            echo "リポジトリの状態を調べられません（git status が失敗しました）: $1" >&2
            return 1
        fi
    elif ! tree_state "$1"; then
        echo "リポジトリの状態を調べられません: $1" >&2
        return 1
    fi
}
# tree_state DIR: DIR の中のすべてのものを、1 行に 1 件、モード、リンク先か内容の cksum、名前の
# 順に出力する。時刻は含めない。jq や python3 が無い環境でも動くよう、基本のコマンドだけを使う
tree_state() {
    local list out path mode value
    new_tmp_dir; list="$NEW_DIR/list"
    (unset CDPATH; cd "$1" && find . -print0) > "$list" || return 1
    out="$(cd "$1" || exit 1
        while IFS= read -r -d '' path; do
            mode="$(env LC_ALL=C ls -ld "$path")" || exit 1
            value=-
            if [ -L "$path" ]; then
                # コマンド置換で末尾の改行が消えないよう、x を付けてから外す（container_context.sh と同じ）
                value="$(readlink -n "$path" && printf x)" || exit 1
                value="${value%x}"
            elif [ -f "$path" ]; then
                value="$(cksum < "$path")" || exit 1
            fi
            printf '%s %q %q\n' "${mode%% *}" "$value" "$path"
        done < "$list")" || return 1
    printf '%s\n' "$out" | env LC_ALL=C sort
}
