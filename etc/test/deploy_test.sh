#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR
#
# -- END

# 実 HOME に触れない。このファイルのテストはすべて一時 HOME に対して実行する。
# 削除の対象は、あとから変わらない専用の変数で持つ（$HOME を直接消さない）。
TEST_HOME="$(mktemp -d)" || exit 1
readonly TEST_HOME
export HOME="$TEST_HOME"

cleanup_deploy_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_deploy_test EXIT

# デプロイテスト
unit1() {
    e_header "デプロイテストの実行"
    
    cd "$DOTPATH" || exit
    if run_make "$DOTPATH" "$HOME" deploy >/dev/null; then
        e_success "デプロイが成功しました"
    else
        e_failure "デプロイに失敗しました"
        ERR=1
    fi
}

# シンボリックリンクの整合性チェック
unit2() {
    e_header "シンボリックリンクの整合性チェック"
    
    cd "$DOTPATH" || exit
    local invalid_links=0
    
    for i in $(run_make "$DOTPATH" "$HOME" list | sed "s|[*@/]$||g"); do
        local target="$HOME/$i"
        local source="$DOTPATH/$i"
        
        # ファイルの存在確認
        if [ ! -e "$source" ]; then
            e_warning "ソースファイルが存在しません: $source"
            invalid_links=$((invalid_links + 1))
            continue
        fi
        
        # シンボリックリンクの確認
        if [ ! -L "$target" ]; then
            e_warning "シンボリックリンクではありません: $target"
            invalid_links=$((invalid_links + 1))
            continue
        fi
        
        # リンク先の確認
        local link_target=$(readlink "$target")
        if [ "$link_target" != "$source" ]; then
            e_warning "不正なリンク先: $target -> $link_target (期待: $source)"
            invalid_links=$((invalid_links + 1))
        fi
    done
    
    if [ "$invalid_links" -eq 0 ]; then
        e_success "すべてのシンボリックリンクが正しく設定されています"
    else
        e_failure "$invalid_links 個の不正なリンクが見つかりました"
        ERR=1
    fi
}

# ファイルのパーミッションチェック
unit3() {
    e_header "ファイルのパーミッションチェック"
    
    cd "$DOTPATH" || exit
    local invalid_perms=0
    
    for i in $(run_make "$DOTPATH" "$HOME" list | sed "s|[*@/]$||g"); do
        local source="$DOTPATH/$i"
        
        # 実行可能ファイルのチェック
        if [[ "$i" == *.sh ]] || [[ "$i" == */bin/* ]]; then
            if [ ! -x "$source" ]; then
                e_warning "実行権限がありません: $source"
                invalid_perms=$((invalid_perms + 1))
            fi
        fi
    done
    
    if [ "$invalid_perms" -eq 0 ]; then
        e_success "すべてのファイルのパーミッションが正しく設定されています"
    else
        e_failure "$invalid_perms 個の不正なパーミッションが見つかりました"
        ERR=1
    fi
}

# .claude のシンボリックリンクチェック
unit4() {
    e_header ".claude のシンボリックリンクチェック"

    cd "$DOTPATH" || exit
    local invalid_links=0

    check_link() {
        local target="$1" source="$2"
        if [ ! -e "$source" ]; then
            e_warning "ソースファイルが存在しません: $source"
            invalid_links=$((invalid_links + 1)); return
        fi
        if [ ! -L "$target" ]; then
            e_warning "シンボリックリンクではありません: $target"
            invalid_links=$((invalid_links + 1)); return
        fi
        local link_target
        link_target=$(readlink "$target")
        if [ "$link_target" != "$source" ]; then
            e_warning "不正なリンク先: $target -> $link_target (期待: $source)"
            invalid_links=$((invalid_links + 1))
        fi
    }

    # 単一ファイルは ~/.claude 直下にリンク（リンク元はドットなしの claude/）
    for f in CLAUDE.md settings.json ai.env; do
        check_link "$HOME/.claude/$f" "$DOTPATH/claude/$f"
    done

    # skills/ は実ディレクトリのまま、リポジトリの各 skill を個別にリンク
    # （ランタイム/グローバル skill との共存を保つ）
    if [ -L "$HOME/.claude/skills" ]; then
        e_warning "~/.claude/skills は実ディレクトリであるべきです（symlink になっています）"
        invalid_links=$((invalid_links + 1))
    fi
    for d in "$DOTPATH"/claude/skills/*/; do
        local name
        name=$(basename "$d")
        # 同名の skill がグローバル(バンドル)版として実ディレクトリで既に存在する
        # 場合は、deploy 側でも symlink を張らず共存させるためスキップする。
        if [ -e "$HOME/.claude/skills/$name" ] && [ ! -L "$HOME/.claude/skills/$name" ]; then
            printf "  - スキップ（グローバル skill と共存）: %s\n" "$name"
            continue
        fi
        check_link "$HOME/.claude/skills/$name" "${d%/}"
    done

    if [ "$invalid_links" -eq 0 ]; then
        e_success ".claude のシンボリックリンクが正しく設定されています"
    else
        e_failure "$invalid_links 個の不正な .claude リンクが見つかりました"
        ERR=1
    fi
}

# nvim (~/.config/nvim) のシンボリックリンクチェック
unit5() {
    e_header "nvim のシンボリックリンクチェック"

    cd "$DOTPATH" || exit
    local target="$HOME/.config/nvim"
    local source="$DOTPATH/nvim"

    if [ ! -d "$source" ]; then
        e_warning "ソースディレクトリが存在しません: $source"
        ERR=1
        return
    fi
    if [ ! -L "$target" ]; then
        e_failure "シンボリックリンクではありません: $target"
        ERR=1
        return
    fi
    local link_target
    link_target=$(readlink "$target")
    if [ "$link_target" != "$source" ]; then
        e_failure "不正なリンク先: $target -> $link_target (期待: $source)"
        ERR=1
        return
    fi
    e_success "~/.config/nvim が正しくリンクされています"
}

# 既存ファイルのバックアップと clean の安全性チェック（一時 HOME で実行）
unit6() {
    e_header "deploy のバックアップ / clean の安全性チェック"

    cd "$DOTPATH" || exit
    local tmp_home
    tmp_home=$(mktemp -d)
    local ng=0

    # 既存の実ファイル・実ディレクトリと、無関係なシンボリックリンクを用意
    echo "original" > "$tmp_home/.gitconfig"
    mkdir -p "$tmp_home/.zsh"
    echo "keep" > "$tmp_home/.zsh/local.zsh"

    run_make "$DOTPATH" "$tmp_home" deploy >/dev/null

    local bak
    bak=$(find "$tmp_home" -maxdepth 1 -name '.gitconfig.bak.*' | head -n 1)
    if [ -L "$tmp_home/.gitconfig" ] && [ -n "$bak" ] && [ "$(cat "$bak")" = "original" ]; then
        e_success "既存ファイルはバックアップしてからリンクされます"
    else
        e_failure "既存ファイルのバックアップに失敗しました"
        ng=1
    fi
    if [ -L "$tmp_home/.zsh" ] && [ ! -e "$DOTPATH/.zsh/.zsh" ] \
        && find "$tmp_home" -maxdepth 2 -path '*/.zsh.bak.*/local.zsh' | grep -q .; then
        e_success "既存ディレクトリはバックアップしてからリンクされます"
    else
        e_failure "既存ディレクトリの扱いが不正です"
        ng=1
    fi

    # clean 前に、無関係なリンクに差し替えておく
    rm "$tmp_home/.tmux.conf"
    ln -s /dev/null "$tmp_home/.tmux.conf"

    run_make "$DOTPATH" "$tmp_home" clean >/dev/null

    if [ -L "$tmp_home/.zshrc" ] || [ -L "$tmp_home/.config/nvim" ]; then
        e_failure "clean 後もリポジトリへのリンクが残っています"
        ng=1
    elif [ ! -L "$tmp_home/.tmux.conf" ] || [ -z "$bak" ] || [ ! -f "$bak" ] || [ ! -d "$DOTPATH" ]; then
        e_failure "clean が無関係なファイル・リンク・リポジトリを削除しました"
        ng=1
    else
        e_success "clean はリポジトリへのリンクだけを削除します"
    fi

    rm -rf "$tmp_home"
    [ "$ng" -eq 0 ] || ERR=1
}

ok() {
    e_success "$1"
}

ng() {
    e_failure "$1"
    ERR=1
}

# 以下の番号（D-NN、U-NN、X-NN）は docs/design/03a-deploy-targets.md 4 章に対応する。

unit7() {
    e_header "D-01: list-links の対象"
    local dsts name bad=0
    dsts="$(run_make "$DOTPATH" /home-dir list-links | cut -f 3)" || dsts=""
    for name in .claude .gitignore .github .dockerignore .gitmodules .config .git; do
        if printf '%s\n' "$dsts" | grep -qxF "/home-dir/$name"; then
            ng "リンク対象に $name が含まれている"
            bad=1
        fi
    done
    for name in .zshrc bin .claude/settings.json .config/nvim; do
        if ! printf '%s\n' "$dsts" | grep -qxF "/home-dir/$name"; then
            ng "リンク対象に $name が無い"
            bad=1
        fi
    done
    [ "$bad" -ne 0 ] || ok "必要なものだけがリンク対象になっている"
}

unit8() {
    e_header "D-02: 直下のドットファイルがすべて分類されている"
    local files tracked declared
    if [ ! -e "$DOTPATH/.git" ] || ! has git; then
        e_warning "SKIP: .git または git が無いため、追跡対象を確認できない"
        return
    fi
    if ! files="$(git -C "$DOTPATH" ls-files)"; then
        ng "git ls-files に失敗しました"
        return
    fi
    tracked="$(printf '%s\n' "$files" | cut -d / -f 1 | grep '^\.' | LC_ALL=C sort -u)"
    declared="$({ list_dotfiles "$DOTPATH" | grep -vxF bin
        run_make "$DOTPATH" /home-dir list-not-deployed; } | LC_ALL=C sort -u)"
    if [ -n "$tracked" ] && [ "$tracked" = "$declared" ]; then
        ok "追跡対象と、DOTFILES と NOT_DEPLOYED の和集合が一致する"
    else
        ng "Makefile の DOTFILES か NOT_DEPLOYED に、直下のドットファイルを追加または削除してください"
        diff <(printf '%s\n' "$tracked") <(printf '%s\n' "$declared") | e_indent
    fi
}

unit9() {
    e_header "D-03: DOTFILES と NOT_DEPLOYED が重複しない"
    local dup
    dup="$({ list_dotfiles "$DOTPATH"; run_make "$DOTPATH" /home-dir list-not-deployed; } | LC_ALL=C sort | uniq -d)"
    if [ -z "$dup" ]; then
        ok "重複なし"
    else
        ng "重複している名前: $dup"
    fi
}

unit10() {
    e_header "D-04: DOTFILES がすべて存在する"
    local name count=0 bad=0
    while IFS= read -r name; do
        count=$((count + 1))
        if [ ! -e "$DOTPATH/$name" ]; then
            ng "リポジトリに $name が無い"
            bad=1
        fi
    done < <(list_dotfiles "$DOTPATH")
    if [ "$count" -eq 0 ]; then
        ng "DOTFILES を取得できない"
    elif [ "$bad" -eq 0 ]; then
        ok "$count 件すべて存在する"
    fi
}

# このファイル自身を、別の環境変数で実行する（X-01、X-02）。
# DEPLOY_TEST_NESTED は、入れ子の実行がさらに自分を呼ぶのを防ぐ。
run_self() {
    env DEPLOY_TEST_NESTED=1 "$@" bash "$DOTPATH/etc/test/deploy_test.sh" >/dev/null 2>&1
}

unit11() {
    e_header "X-01: 起動時の HOME に触れない"
    local home rc=0 before after
    new_tmp_dir; home="$NEW_DIR"
    echo "keep" > "$home/.zshrc"
    mkdir -p "$home/.claude/projects" "$home/bin"
    echo "keep" > "$home/.claude/projects/log"
    ln -s /dev/null "$home/.tmux.conf"
    ln -s "$DOTPATH/.bashrc" "$home/.bashrc"
    before="$(list_tree "$home")"
    run_self HOME="$home" || rc=$?
    after="$(list_tree "$home")"
    if [ "$rc" -eq 0 ]; then ok "終了コード 0"; else ng "終了コードが $rc"; fi
    if [ "$before" = "$after" ] \
        && [ "$(cat "$home/.zshrc" "$home/.claude/projects/log")" = "keep"$'\n'"keep" ] \
        && [ "$(readlink "$home/.tmux.conf")" = "/dev/null" ] \
        && [ "$(readlink "$home/.bashrc")" = "$DOTPATH/.bashrc" ]; then
        ok "一覧、ファイルの内容、リンク先が変わらない"
    else
        ng "起動時の HOME が変わった"
        diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | e_indent
    fi
}

unit12() {
    e_header "X-02: MAKEFLAGS で指定された HOME に触れない"
    local home other links rc=0
    new_tmp_dir; home="$NEW_DIR"
    new_tmp_dir; other="$NEW_DIR"
    # 前提の確認: 環境変数の HOME よりも MAKEFLAGS の HOME が優先される
    links="$(MAKEFLAGS="-- HOME=$other" HOME="$home" make -s --no-print-directory -C "$DOTPATH" list-links)" || links=""
    if ! contains "$links" "$other/.zshrc"; then
        ng "MAKEFLAGS で HOME を指定する前提が成り立たない"
        return
    fi
    run_self HOME="$home" MAKEFLAGS="-- HOME=$other" || rc=$?
    if [ "$rc" -eq 0 ]; then ok "終了コード 0"; else ng "終了コードが $rc"; fi
    if [ "$(list_tree "$other")" = "." ] && [ "$(list_tree "$home")" = "." ]; then
        ok "どちらの HOME にも何も作られない"
    else
        ng "MAKEFLAGS か環境変数の HOME に何か作られた"
    fi
}

FIXTURE=""
FHOME=""

# setup_fixture: 最小構成のリポジトリ FIXTURE と、空の一時 HOME FHOME を用意する
setup_fixture() {
    new_tmp_dir; FIXTURE="$NEW_DIR/repo"
    new_tmp_dir; FHOME="$NEW_DIR"
    make_fixture "$FIXTURE" || { ng "fixture を作れません"; exit 1; }
}

# make_target TARGET: fixture に対して make を実行し、出力を OUT、終了コードを RC に入れる
OUT=""
RC=0
make_target() {
    RC=0
    OUT="$(run_make "$FIXTURE" "$FHOME" "$@" 2>&1)" || RC=$?
}

# check DESCRIPTION CMD...: CMD が成功すれば合格
check() {
    local desc="$1"; shift
    if "$@"; then
        ok "$desc"
    else
        ng "$desc: 満たされていない"
        printf '%s\n' "$OUT" | e_indent
    fi
}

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

# fixture の直下に、追跡されていないドットファイルを作る
add_untracked() {
    mkdir "$FIXTURE/.claude" "$FIXTURE/.venv" "$FIXTURE/.vscode"
    echo "repo" > "$FIXTURE/.env"
    echo "state" > "$FIXTURE/.claude/history"
}

unit13() {
    e_header "D-05: 追跡されていないドットファイルをリンクしない"
    local before after name
    setup_fixture
    before="$(run_make "$FIXTURE" "$FHOME" list-links)"
    add_untracked
    after="$(run_make "$FIXTURE" "$FHOME" list-links)"
    check "list-links の出力が変わらない" [ "$before" = "$after" ]
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    for name in .env .venv .vscode; do
        check "~/$name が無い" is_absent "$FHOME/$name"
    done
    check "~/.claude は実ディレクトリ" is_real_dir "$FHOME/.claude"
    for name in CLAUDE.md settings.json skills/sample; do
        check "~/.claude/$name のリンク" links_to "$FHOME/.claude/$name" "$FIXTURE/claude/$name"
    done
}

unit14() {
    e_header "D-06: HOME の同名の実体を退避しない"
    local name
    setup_fixture
    add_untracked
    echo "mine" > "$FHOME/.env"
    for name in .venv .vscode .claude; do
        mkdir "$FHOME/$name"
        echo "mine" > "$FHOME/$name/mark"
    done
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "~/.env が変わらない" has_content "$FHOME/.env" "mine"
    for name in .venv .vscode .claude; do
        check "~/$name は実ディレクトリ" is_real_dir "$FHOME/$name"
        check "~/$name の中身が変わらない" has_content "$FHOME/$name/mark" "mine"
    done
    check "~ の直下に .bak. が無い" no_backup "$FHOME" -maxdepth 1
}

unit15() {
    e_header "D-07: ~/.claude がリポジトリの .claude を指す場合の deploy"
    local before
    setup_fixture
    add_untracked
    ln -s "$FIXTURE/.claude" "$FHOME/.claude"
    before="$(list_tree "$FIXTURE")"
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "警告が出る" contains "$OUT" "warning: ~/.claude がリポジトリ内（$FIXTURE/.claude）を指しています。"
    check "~/.zshrc のリンク" links_to "$FHOME/.zshrc" "$FIXTURE/.zshrc"
    check "~/bin のリンク" links_to "$FHOME/bin" "$FIXTURE/bin"
    check "~/.config/nvim のリンク" links_to "$FHOME/.config/nvim" "$FIXTURE/nvim"
    check "fixture に何も増えない" [ "$before" = "$(list_tree "$FIXTURE")" ]
    check "目印のファイルが残っている" has_content "$FIXTURE/.claude/history" "state"

    e_header "D-09: 同じ状態での clean"
    make_target clean
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "メッセージが出る" contains "$OUT" "リンクは削除しません"
    check "~/.claude のリンクが残っている" links_to "$FHOME/.claude" "$FIXTURE/.claude"
    check "fixture が変わらない" [ "$before" = "$(list_tree "$FIXTURE")" ]
    check "目印のファイルが残っている" has_content "$FIXTURE/.claude/history" "state"
    check "~/.zshrc のリンクは削除されている" is_absent "$FHOME/.zshrc"
    check "~/.config/nvim のリンクは削除されている" is_absent "$FHOME/.config/nvim"
}

unit16() {
    e_header "D-08: ~/.claude がリポジトリの claude を指す場合の deploy"
    local name before
    setup_fixture
    ln -s "$FIXTURE/claude" "$FHOME/.claude"
    before="$(list_tree "$FIXTURE")"
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "警告が出る" contains "$OUT" "warning: ~/.claude がリポジトリ内"
    for name in settings.json CLAUDE.md ai.env; do
        check "claude/$name が元の実ファイルのまま" has_content "$FIXTURE/claude/$name" "fixture $name"
    done
    check "fixture に .bak. が無い" no_backup "$FIXTURE"
    check "fixture に何も増えない" [ "$before" = "$(list_tree "$FIXTURE")" ]
}

unit17() {
    e_header "D-10: ~/.claude が壊れたリンクの場合の deploy と clean"
    setup_fixture
    ln -s "$FHOME/none" "$FHOME/.claude"
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "警告が出る" contains "$OUT" "warning: ~/.claude が壊れたリンク"
    check "~/.claude のリンクが変わらない" links_to "$FHOME/.claude" "$FHOME/none"
    check "リンク先を作らない" is_absent "$FHOME/none"
    check "~/.zshrc のリンク" links_to "$FHOME/.zshrc" "$FIXTURE/.zshrc"
    make_target clean
    check "clean も終了コード 0" [ "$RC" -eq 0 ]
    check "clean のあとも ~/.claude のリンクが変わらない" links_to "$FHOME/.claude" "$FHOME/none"
    check "~/.zshrc のリンクは削除されている" is_absent "$FHOME/.zshrc"
}

unit18() {
    e_header "D-11: ~/.claude がリポジトリ外を指す場合の deploy"
    local outside name
    setup_fixture
    new_tmp_dir; outside="$NEW_DIR"
    ln -s "$outside" "$FHOME/.claude"
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "~/.claude のリンクが変わらない" links_to "$FHOME/.claude" "$outside"
    for name in CLAUDE.md settings.json ai.env skills/sample; do
        check "リンク先に $name のリンクがある" links_to "$outside/$name" "$FIXTURE/claude/$name"
    done
}

# テストの実行
main() {
    unit1
    unit2
    unit3
    unit4
    unit5
    unit6
    unit7
    unit8
    unit9
    unit10
    unit13
    unit14
    unit15
    unit16
    unit17
    unit18

    # 自分自身を実行するテストは、入れ子の実行では行わない
    if [ -z "${DEPLOY_TEST_NESTED:-}" ]; then
        unit11
        unit12
    fi

    if [ "$ERR" -eq 0 ]; then
        e_success "すべてのデプロイテストが成功しました"
    else
        e_failure "一部のデプロイテストが失敗しました"
    fi
    
}

# メイン処理の実行
main
exit "$ERR"
