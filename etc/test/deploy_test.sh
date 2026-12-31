#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR
#
# -- END

# 実 HOME に触れない。このファイルのテストはすべて一時 HOME に対して実行する。
# 削除の対象は、あとから変わらない専用の変数で持つ（$HOME を直接消さない）。
TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
export HOME="$TEST_HOME"

cleanup_deploy_test() {
    unlock_dir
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
    local name
    while IFS= read -r name; do
        # 同名の skill がグローバル(バンドル)版として実ディレクトリで既に存在する
        # 場合は、deploy 側でも symlink を張らず共存させるためスキップする。
        if [ -e "$HOME/.claude/skills/$name" ] && [ ! -L "$HOME/.claude/skills/$name" ]; then
            test_skip "skill $name のリンク" "同名のグローバル skill と共存している"
            continue
        fi
        check_link "$HOME/.claude/skills/$name" "$DOTPATH/claude/skills/$name"
    done < <(list_skills "$DOTPATH")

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
    new_tmp_dir; tmp_home="$NEW_DIR"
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
        test_skip "D-02" ".git または git が無いため、追跡対象を確認できない"
        return 0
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

# このファイル自身を、別の環境変数で実行し、出力を OUT に入れる（X-01 から X-03）。
# DEPLOY_TEST_NESTED は、入れ子の実行がさらに自分を呼ぶのを防ぐ。
# TEST_SKIP_LOG を外すのは、再実行した先のスキップを親の集計に重ねないため。
run_self() {
    OUT="$(env -u TEST_SKIP_LOG DEPLOY_TEST_NESTED=1 "$@" bash "$DOTPATH/etc/test/deploy_test.sh" 2>&1)"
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

# makeflags_for_home DIR: HOME=DIR を伝える MAKEFLAGS の値を MAKEFLAGS_HOME に入れる。
# 環境変数の HOME よりも優先されること（X-02 と X-05 の前提）を list-links で確かめ、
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

unit12() {
    e_header "X-02: MAKEFLAGS で指定された HOME に触れない"
    local home other rc=0
    new_tmp_dir; home="$NEW_DIR"
    new_tmp_dir; other="$NEW_DIR"
    makeflags_for_home "$other" || return 0
    run_self HOME="$home" MAKEFLAGS="$MAKEFLAGS_HOME" || rc=$?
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
    for name in CLAUDE.md settings.json skills/commit; do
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
    for name in CLAUDE.md settings.json ai.env skills/commit; do
        check "リンク先に $name のリンクがある" links_to "$outside/$name" "$FIXTURE/claude/$name"
    done
}

# set_harmless_uninstall: fixture の uninstall を、実行されたことを記録するだけの
# 処理に差し替える（安全条件の確認が誤っていても何も削除されないようにする）
set_harmless_uninstall() {
    awk '/^uninstall:/ { print "uninstall:\n\t@touch \"$(HOME)/executed\""; skip = 1; next }
        skip && /^\t/ { next }
        { skip = 0; print }' "$DOTPATH/Makefile" > "$FIXTURE/Makefile"
    [ "$(grep -c 'rm -rf' "$FIXTURE/Makefile")" -eq 0 ]
}

# expect_refused DESCRIPTION WANT REPO HOME_DIR
# run_uninstall が WANT を理由に、make uninstall を実行せずに拒否すること
expect_refused() {
    local rc=0
    OUT="$(run_uninstall "$3" "$4" 2>&1)" || rc=$?
    if [ "$rc" -eq 99 ] && contains "$OUT" "$2" \
        && [ -z "$(find "$TEST_HOME" -name executed)" ]; then
        ok "$1: 実行せずに拒否する"
    else
        ng "$1: 期待どおりに拒否しない（戻り値 ${rc}）: $OUT"
    fi
}

unit19() {
    e_header "4.2 節: uninstall を実行する前の安全確認"
    local good tmp saved_real="$REAL_REPO" rc=0
    setup_fixture
    if ! set_harmless_uninstall; then
        ng "fixture の uninstall を無害な処理に差し替えられない"
        return
    fi
    good="$(cat "$FIXTURE/Makefile")"

    tmp="$TEST_HOME/unrecorded"
    mkdir "$tmp"
    cp -R "$FIXTURE" "$tmp/repo"
    expect_refused "条件 1（記録していない場所の fixture）" "unsafe 1" "$tmp/repo" "$FHOME"

    REAL_REPO="$FIXTURE"
    expect_refused "条件 2（実リポジトリと同じ）" "unsafe 2" "$FIXTURE" "$FHOME"
    REAL_REPO="$(dirname "$FIXTURE")"
    expect_refused "条件 2（実リポジトリの配下）" "unsafe 2" "$FIXTURE" "$FHOME"
    REAL_REPO="$FIXTURE/etc"
    expect_refused "条件 2（実リポジトリを含む）" "unsafe 2" "$FIXTURE" "$FHOME"
    REAL_REPO="$saved_real"

    expect_refused "条件 3（記録していない HOME）" "unsafe 3" "$FIXTURE" "$tmp"
    expect_refused "条件 3（fixture と同じ一時ディレクトリ）" "unsafe 3" "$FIXTURE" "$(dirname "$FIXTURE")"

    printf '%s\nDOTPATH := %s\n' "$good" "$tmp" > "$FIXTURE/Makefile"
    expect_refused "条件 4（DOTPATH が別の場所）" "unsafe 4" "$FIXTURE" "$FHOME"

    printf '%s\n' "$good" | sed 's|(abspath nvim)|(abspath ../nvim)|' > "$FIXTURE/Makefile"
    expect_refused "条件 5（リンク元が fixture の外）" "unsafe 5" "$FIXTURE" "$FHOME"
    printf '%s\n' "$good" | sed "s|'\$(HOME)/.config/nvim'|'$tmp/nvim'|" > "$FIXTURE/Makefile"
    expect_refused "条件 5（配置先が HOME の外）" "unsafe 5" "$FIXTURE" "$FHOME"
    printf '%s\n' "$good" | sed 's/^list-links:/other-name:/' > "$FIXTURE/Makefile"
    expect_refused "条件 5（list-links が失敗する）" "unsafe 5" "$FIXTURE" "$FHOME"

    printf '%s\n' "$good" > "$FIXTURE/Makefile"
    OUT="$(run_uninstall "$FIXTURE" "$FHOME" 2>&1)" || rc=$?
    check "条件を満たせば終了コード 0" [ "$rc" -eq 0 ]
    check "条件を満たせば実行する" [ -e "$FHOME/executed" ]
}

unit20() {
    e_header "U-09: ~/.claude がリポジトリ内を指す場合の uninstall"
    local repo_before home_before rc=0
    setup_fixture
    add_untracked
    ln -s "$FIXTURE/.claude" "$FHOME/.claude"
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    repo_before="$(list_tree "$FIXTURE")"
    home_before="$(list_tree "$FHOME")"
    OUT="$(run_uninstall "$FIXTURE" "$FHOME" 2>&1)" || rc=$?
    check "安全条件を満たして実行された" [ "$rc" -ne 99 ]
    check "終了コードが 0 でない" [ "$rc" -ne 0 ]
    check "理由のメッセージが出る" contains "$OUT" "error: ~/.claude がリポジトリ内"
    check "clean が実行されていない" links_to "$FHOME/.zshrc" "$FIXTURE/.zshrc"
    check "~/.claude のリンクが変わらない" links_to "$FHOME/.claude" "$FIXTURE/.claude"
    check "目印のファイルが変わらない" has_content "$FIXTURE/.claude/history" "state"
    check "fixture の一覧が変わらない" [ "$repo_before" = "$(list_tree "$FIXTURE")" ]
    check "HOME の一覧が変わらない" [ "$home_before" = "$(list_tree "$FHOME")" ]
}

unit21() {
    e_header "U-10: uninstall の成功"
    local name rc=0
    if [ "${CI:-}" != "true" ]; then
        test_skip "U-10" "使い捨ての環境（CI=true）でだけ実行する"
        return 0
    fi
    setup_fixture
    mkdir "$FHOME/.claude"
    echo "mine" > "$FHOME/.claude/history"
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    OUT="$(run_uninstall "$FIXTURE" "$FHOME" 2>&1)" || rc=$?
    check "終了コード 0" [ "$rc" -eq 0 ]
    check "fixture が削除されている" is_absent "$FIXTURE"
    check "~/.claude は実ディレクトリのまま" is_real_dir "$FHOME/.claude"
    check "目印のファイルが残っている" has_content "$FHOME/.claude/history" "mine"
    for name in .zshrc bin .config/nvim .claude/settings.json .claude/skills/commit; do
        check "~/$name のリンクは削除されている" is_absent "$FHOME/$name"
    done
}

unit22() {
    e_header "U-11: ~/.claude がリポジトリ内を指す場合の make -i uninstall"
    local rc=0
    setup_fixture
    add_untracked
    ln -s "$FIXTURE/.claude" "$FHOME/.claude"
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    # make -i の終了コードは 0 になりうるため、99（安全条件による拒否）でないことだけを見る
    OUT="$(run_uninstall "$FIXTURE" "$FHOME" -i 2>&1)" || rc=$?
    check "安全条件を満たして実行された" [ "$rc" -ne 99 ]
    check "理由のメッセージが出る" contains "$OUT" "error: ~/.claude がリポジトリ内"
    check "fixture が削除されていない" [ -f "$FIXTURE/Makefile" ]
    check "目印のファイルが変わらない" has_content "$FIXTURE/.claude/history" "state"
    check "~/.claude のリンクが残っている" links_to "$FHOME/.claude" "$FIXTURE/.claude"
}

unit23() {
    e_header "X-03: 空白を含む TMPDIR で、隣のディレクトリに触れない"
    local base name rc=0 before after outer outer_before
    new_tmp_dir; base="$NEW_DIR"
    # tmp と dir は、「tmp dir」が空白で分割されたときに操作されうる名前
    for name in tmp dir "tmp dir.keep"; do
        mkdir "$base/$name"
        echo "keep $name" > "$base/$name/mark"
    done
    mkdir "$base/tmp dir"
    before="$(list_tree "$base")"
    # あわせて、呼び出し元の Git の変数が別のリポジトリを指していても、使わないことを確かめる
    new_tmp_dir; outer="$NEW_DIR"
    echo keep > "$outer/mark"
    if test_require git "X-03: 別のリポジトリを指す Git の変数"; then
        fixture_git_in "$outer" init -q
    fi
    outer_before="$(list_tree "$outer")"
    remember_repo
    run_self TMPDIR="$base/tmp dir" GIT_DIR="$outer/.git" GIT_WORK_TREE="$outer" CDPATH="$outer" || rc=$?
    after="$(list_tree "$base")"
    check "終了コード 0" [ "$rc" -eq 0 ]
    check "Git の変数が指す場所の一覧が変わらない" [ "$(list_tree "$outer")" = "$outer_before" ]
    check "Git の変数が指す場所の目印が変わらない" has_content "$outer/mark" keep
    check "指定した TMPDIR が使われている" contains "$OUT" "一時 HOME: $base/tmp dir/"
    check "一覧が変わらない" [ "$before" = "$after" ]
    for name in tmp dir "tmp dir.keep"; do
        check "$name は実ディレクトリのまま" is_real_dir "$base/$name"
        check "$name の目印が変わらない" has_content "$base/$name/mark" "keep $name"
    done
    check "直下に .bak. が無い" no_backup "$base" -maxdepth 1
    check "リポジトリが変わらない" repo_is_unchanged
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
        (unset CDPATH; cd "$1" && find . -maxdepth 1 | LC_ALL=C sort) || return 1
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
            mode="$(LC_ALL=C ls -ld "$path")" || exit 1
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
    printf '%s\n' "$out" | LC_ALL=C sort
}

not() { ! "$@"; }
# repo_change LABEL COMMAND: FIXTURE の中で COMMAND を実行すると、変化に気付くこと
repo_change() {
    remember_repo "$FIXTURE"
    check "$1: 前提として、変えなければ一致する" repo_is_unchanged
    (unset CDPATH; cd "$FIXTURE" && eval "$2") || ng "$1: 変えられない"
    if repo_is_unchanged; then ng "$1: 気付かない"; else ok "$1: 気付く"; fi
}

unit37() {
    e_header "T-13: 「リポジトリが変わらない」の検査が、変化と調べられないことを見落とさない"
    local label command outer
    # .git が無いときは、ファイルごとに調べる。何度も調べるので、小さなディレクトリで確かめる
    new_tmp_dir; FIXTURE="$NEW_DIR"
    mkdir -p "$FIXTURE/dir/deep"
    echo one > "$FIXTURE/dir/deep/file"
    # 権限を変える検査が umask に左右されないよう、変える前の権限を決めておく
    chmod 0644 "$FIXTURE/dir/deep/file"
    ln -s file "$FIXTURE/dir/deep/link"
    echo x > "$FIXTURE/dir/deep/"$'new\nline'
    # 行の順に、前の変更が残った状態で試す
    while IFS='|' read -r label command; do
        repo_change ".git が無い、$label" "$command"
    done <<'END'
下の階層のファイルの追加|echo x > dir/deep/added
下の階層のファイルの削除|rm dir/deep/added
大きさが同じ内容の変化|echo two > dir/deep/file
モードの変化|chmod 0700 dir/deep/file
リンク先の変化|rm dir/deep/link; ln -s other dir/deep/link
リンク先の末尾の改行だけの変化|rm dir/deep/link; ln -s $'other\n' dir/deep/link
リンクから、同じ場所のファイルへの変化|rm dir/deep/link; echo x > dir/deep/link
空のディレクトリの追加|mkdir -m 0755 dir/deep/empty
ディレクトリのモードの変化|chmod 0700 dir/deep/empty
END
    repo_change ".git が無い、改行を含む名前の内容の変化" 'echo y > dir/deep/$'"'new\\nline'"

    remember_repo "$FIXTURE"
    touch "$FIXTURE/dir/deep/file"
    check ".git が無い: 時刻だけの変化は、変化としない" repo_is_unchanged

    if [ "$(id -u)" -ne 0 ]; then
        chmod 0000 "$FIXTURE/dir/deep/file"
        remember_repo "$FIXTURE" 2>/dev/null
        check ".git が無い: 読めないファイルがあれば、前後が同じでも一致としない" not repo_is_unchanged
        chmod 0600 "$FIXTURE/dir/deep/file"
    else
        test_skip "T-13: 読めないファイル" "root のため、読めないファイルを作れない"
    fi
    remember_repo "$FIXTURE/no-such-dir" 2>/dev/null
    check "リポジトリに入れなければ、前後が同じでも一致としない" not repo_is_unchanged

    test_require git "T-13: .git があるとき" || return 0
    setup_fixture
    commit_fixture
    repo_change ".git がある、下の階層の変化" 'echo changed >> etc/lib/vital.sh'
    # git が無いマシンでは、.git があっても、すべてを比べる
    # shellcheck disable=SC2329
    (has() { return 1; }; repo_change "git が無い、下の階層の変化" 'echo changed >> etc/lib/link.sh'; exit "$ERR") || ERR=1

    commit_fixture
    new_tmp_dir; outer="$NEW_DIR"
    fixture_git_in "$outer" init -q
    # 呼び出し元の Git の変数で、別のリポジトリを調べない
    export GIT_DIR="$outer/.git" GIT_WORK_TREE="$outer"
    repo_change "GIT_DIR が別のリポジトリを指す" 'echo changed >> etc/lib/vital.sh'
    unset GIT_DIR GIT_WORK_TREE

    remember_repo "$FIXTURE"
    echo broken > "$FIXTURE/.git/HEAD"
    check "git status が途中から失敗したら、一致としない" not repo_is_unchanged
    remember_repo "$FIXTURE" 2>/dev/null
    check "git status が前後とも失敗したら、一致としない" not repo_is_unchanged
    OUT="$(remember_repo "$FIXTURE" 2>&1)"
    check "理由が出る" contains "$OUT" "git status"
}

unit24() {
    e_header "X-04: 扱えない文字を含む一時ディレクトリを拒否する"
    local path base name rc
    for path in "/tmp/a" "/private/var/folders/z_/T/x.Y-1" "/tmp/a b/c" "/tmp/ a  b "; do
        if path_is_supported "$path"; then
            ok "受け入れる: $path"
        else
            ng "受け入れるべきパスを拒否した: $path"
        fi
    done
    for path in "" "/tmp/a'b" '/tmp/a"b' '/tmp/a$' '/tmp/a`b' '/tmp/a\b' $'/tmp/a\nb' $'/tmp/a\tb' \
        '/tmp/a*b' '/tmp/a?b' '/tmp/a[b' '/tmp/a#b' '/tmp/a%b' '/tmp/a;b' '/tmp/a&b' '/tmp/a:b' \
        '/tmp/a=b' '/tmp/a(b' '/tmp/~a' '/tmp/é' '/tmp/あ'; do
        if path_is_supported "$path"; then
            ng "拒否すべきパスを受け入れた: $(printf '%q' "$path")"
        else
            ok "拒否する: $(printf '%q' "$path")"
        fi
    done

    # テスト全体が、make を 1 度も呼ばずに失敗すること
    new_tmp_dir; base="$NEW_DIR"
    mkdir "$base/bin" "$base/it's"
    printf '#!/bin/bash\n: > "%s/make-called"\nexit 1\n' "$base" > "$base/bin/make"
    chmod +x "$base/bin/make"
    for name in deploy_test.sh claude_migration_test.sh doctor_test.sh; do
        rc=0
        OUT="$(env -u TEST_SKIP_LOG DEPLOY_TEST_NESTED=1 PATH="$base/bin:$PATH" TMPDIR="$base/it's" \
            bash "$DOTPATH/etc/test/$name" 2>&1)" || rc=$?
        check "$name: 終了コード 1" [ "$rc" -eq 1 ]
        check "$name: 理由が出る" contains "$OUT" "テストで扱えない文字があります"
        check "$name: make を呼ばない" is_absent "$base/make-called"
        check "$name: 何も残さない" [ "$(list_tree "$base/it's")" = "." ]
    done
}

unit25() {
    e_header "X-05: doctor_test.sh が MAKEFLAGS で指定された HOME に触れない"
    local other rc=0 before after
    new_tmp_dir; other="$NEW_DIR"
    echo "keep" > "$other/.zshrc"
    mkdir "$other/bin"
    echo "keep" > "$other/bin/mark"
    makeflags_for_home "$other" || return 0
    before="$(list_tree "$other")"
    remember_repo
    OUT="$(env -u TEST_SKIP_LOG MAKEFLAGS="$MAKEFLAGS_HOME" \
        bash "$DOTPATH/etc/test/doctor_test.sh" 2>&1)" || rc=$?
    after="$(list_tree "$other")"
    check "終了コード 0" [ "$rc" -eq 0 ]
    check "指定したディレクトリの一覧が変わらない" [ "$before" = "$after" ]
    check "~/.zshrc の目印が変わらない" has_content "$other/.zshrc" "keep"
    check "~/bin の目印が変わらない" has_content "$other/bin/mark" "keep"
    check "リポジトリが変わらない" repo_is_unchanged
}

# tracked_problems REPO DIR: 追跡している skill（DIR が claude/skills）か hook のスクリプト
# （claude/hooks）と、Makefile の一覧との食い違いを、直し方で示す。問題が無ければ 0 を返す。
# Makefile の一覧に書けるよう、名前は英小文字、数字、ハイフンだけ（hook は末尾に .sh）に限る。
# Git は日本語などを含むパスを引用して出力するので、-z で取り出す。
tracked_problems() {
    local repo="$1" dir="$2" var file path name base tracked="" listed="" bad=0
    new_tmp_dir; file="$NEW_DIR/tracked"
    case "$dir" in claude/skills) var=CLAUDE_SKILLS ;; *) var=CLAUDE_HOOKS ;; esac
    if ! fixture_git_in "$repo" ls-files -z -- "$dir" > "$file"; then
        echo "git ls-files に失敗しました"
        return 1
    fi
    while IFS= read -r -d '' path; do
        name="${path#"$dir"/}"
        case "$dir:$name" in
            claude/skills:*/*) name="${name%%/*}"; base="$name" ;;
            claude/hooks:*.sh) base="${name%.sh}" ;;
            *) continue ;;
        esac
        case "$base" in
            ""|*[!abcdefghijklmnopqrstuvwxyz0123456789-]*)
                printf '名前に使えるのは英小文字、数字、ハイフンだけです: %s\n' "$dir/$name"
                bad=1 ;;
            *) tracked="$tracked$name"$'\n' ;;
        esac
    done < "$file"
    if ! listed="$(run_make "$repo" /home-dir list-links)"; then
        echo "make list-links に失敗しました"
        return 1
    fi
    printf '%s' "$tracked" | LC_ALL=C sort -u > "$file.tracked"
    printf '%s\n' "$listed" | cut -f 3 | sed -n "s|^/home-dir/\.$dir/||p" | LC_ALL=C sort > "$file.listed"
    [ -s "$file.tracked" ] || { echo "追跡しているものが $dir にありません"; bad=1; }
    if ! cmp -s "$file.tracked" "$file.listed"; then
        LC_ALL=C comm -23 "$file.tracked" "$file.listed" | sed "s/^/$var に追加する: /"
        LC_ALL=C comm -13 "$file.tracked" "$file.listed" | sed "s/^/$var から消す: /"
        bad=1
    fi
    return "$bad"
}

# check_tracked DIR LABEL: 実リポジトリを tracked_problems で調べる
check_tracked() {
    local problems
    if [ ! -e "$DOTPATH/.git" ] || ! has git; then
        test_skip "$2" ".git または git が無いため、追跡対象を確認できない"
        return 0
    fi
    if problems="$(tracked_problems "$DOTPATH" "$1")"; then
        ok "追跡対象と Makefile の一覧が一致する: $1"
    else
        ng "追跡している $1 と、Makefile の一覧が一致しません"
        printf '%s\n' "$problems" | e_indent
    fi
}

# found_problem MESSAGE NAME: 直前の tracked_problems が、MESSAGE と NAME を示して失敗した
# shellcheck disable=SC2329
found_problem() { [ "$RC" -eq 1 ] && contains "$OUT" "$1" && contains "$OUT" "$2"; }

unit26() {
    e_header "D-12: 追跡している skill が、すべて一覧にある"
    local name expected
    check_tracked claude/skills "D-12"

    # 検査そのものの確認。使い捨てのリポジトリに、一覧に無いものを追跡として加える
    test_require git "D-12 の検査の確認" || return 0
    for name in new-skill New_Skill new-skill.sh 日本語 "my skill" 'q"uote'; do
        setup_fixture
        commit_fixture || { ng "fixture を git に記録できない"; return; }
        OUT="$(tracked_problems "$FIXTURE" claude/skills)" || true
        check "前提: 加える前は食い違いが無い" [ -z "$OUT" ]
        if ! mkdir "$FIXTURE/claude/skills/$name" || ! echo x > "$FIXTURE/claude/skills/$name/SKILL.md" \
            || ! echo x > "$FIXTURE/claude/hooks/$name.sh" || ! fixture_git add -A; then
            ng "一覧に無いものを追跡に加えられない: $name"
            continue
        fi
        # 名前の規則だけを確かめられるよう、.sh で終わる名前は、一覧にも書く
        if [ "$name" = new-skill.sh ]; then
            sed 's/^CLAUDE_SKILLS := /&new-skill.sh /' "$DOTPATH/Makefile" > "$FIXTURE/Makefile"
        fi
        # 使えない文字を含む名前は、一覧に無いことではなく、名前そのものを理由に失敗する
        expected="名前に使えるのは英小文字、数字、ハイフンだけです: claude/"
        RC=0; OUT="$(tracked_problems "$FIXTURE" claude/skills)" || RC=$?
        [ "$name" != new-skill ] || expected="CLAUDE_SKILLS に追加する: "
        check "skill の問題を、名前を示して見つける: $name" found_problem "$expected" "$name"
        RC=0; OUT="$(tracked_problems "$FIXTURE" claude/hooks)" || RC=$?
        [ "$name" != new-skill ] || expected="CLAUDE_HOOKS に追加する: "
        check "hook の問題を、名前を示して見つける: $name.sh" found_problem "$expected" "$name.sh"
    done
    RC=0; OUT="$(tracked_problems "$FHOME" claude/skills 2>/dev/null)" || RC=$?
    check "git ls-files の失敗を、一致とみなさない" [ "$RC:$OUT" = "1:git ls-files に失敗しました" ]
}

# add_doctor: fixture に、doctor とそれが読み込むファイルを写す
add_doctor() {
    mkdir "$FIXTURE/etc/test" || return 1
    cp "$DOTPATH/etc/test/shellcheck_targets.sh" "$FIXTURE/etc/test/" || return 1
    cp -R "$DOTPATH/etc/doctor" "$FIXTURE/etc/doctor"
}

# output_of FILE CMD...: CMD の標準出力、標準エラー、終了コードを FILE に書く。
# doctor の集計に出る経過時間（(Ns)）は、実行のたびに変わるので伏せる
output_of() {
    local file="$1" rc=0; shift
    "$@" > "$file" 2> "$file.err" || rc=$?
    { sed 's/([0-9][0-9]*s)$/(Ns)/' "$file"; echo "--- stderr"; cat "$file.err"; echo "--- rc=$rc"; } > "$file.all"
    mv "$file.all" "$file"
}

unit27() {
    e_header "D-13: 追跡されていない skill のディレクトリを扱わない"
    local dir name skills names=() markers="D5_MARKER D5_Q D5_DOLLAR D5_SQUOTE"
    setup_fixture
    new_tmp_dir; dir="$NEW_DIR"
    add_doctor || { ng "doctor を写せない"; return; }
    skills="$(list_skills "$FIXTURE" | LC_ALL=C sort)"
    # 後の 2 つは空白を含まない。make に分割されず、名前がそのままレシピに入る
    # shellcheck disable=SC2016
    names=("my skill" 'x$(touch D5_MARKER)' "q';touch D5_Q;'" 'y$(pwd>D5_DOLLAR)' "z';pwd>D5_SQUOTE;'")

    output_of "$dir/links.before" run_make "$FIXTURE" "$FHOME" list-links
    check "前提: list-links の標準エラーが空で、終了コード 0" \
        [ "$(tail -n 2 "$dir/links.before")" = "--- stderr"$'\n'"--- rc=0" ]
    make_target deploy
    check "前提: 作る前の deploy の終了コード 0" [ "$RC" -eq 0 ]
    output_of "$dir/doctor.before" run_make "$FIXTURE" "$FHOME" \
        doctor DOCTOR_ARGS="--only dotfiles --verbose"
    check "前提: doctor がリンクを調べている" grep -q "リンク: [0-9]* 件すべて正常" "$dir/doctor.before"
    make_target clean

    for name in "${names[@]}"; do
        mkdir "$FIXTURE/claude/skills/$name" || { ng "ディレクトリを作れない: $name"; return; }
    done
    output_of "$dir/links.after" run_make "$FIXTURE" "$FHOME" list-links
    check "list-links の出力、標準エラー、終了コードが変わらない" cmp "$dir/links.before" "$dir/links.after"
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    check "張られる skill は一覧のものだけ" \
        [ "$(find "$FHOME/.claude/skills" -type l | sed 's|.*/skills/||' | LC_ALL=C sort)" = "$skills" ]
    output_of "$dir/doctor.after" run_make "$FIXTURE" "$FHOME" \
        doctor DOCTOR_ARGS="--only dotfiles --verbose"
    check "doctor の出力と終了コードが変わらない" cmp "$dir/doctor.before" "$dir/doctor.after"
    make_target clean
    check "clean の終了コード 0" [ "$RC" -eq 0 ]
    check "clean で skill のリンクが消える" [ -z "$(find "$FHOME/.claude/skills" -type l)" ]
    for name in $markers; do
        check "ディレクトリ名がコマンドとして実行されない: $name" \
            [ -z "$(find "$FIXTURE" "$FHOME" -name "$name")" ]
    done
}

unit28() {
    e_header "D-14: 一覧にあるのにディレクトリが無い skill"
    setup_fixture
    rm -r "$FIXTURE/claude/skills/commit"
    make_target deploy
    check "deploy の終了コードが 0 でない" [ "$RC" -ne 0 ]
    check "無い skill の名前が出る" contains "$OUT" "error: skill のディレクトリがありません: claude/skills/commit"
    check "壊れたリンクを張らない" is_absent "$FHOME/.claude/skills/commit"
    check "ほかの skill は張る" \
        links_to "$FHOME/.claude/skills/diagnose" "$FIXTURE/claude/skills/diagnose"
    check "nvim も張る" links_to "$FHOME/.config/nvim" "$FIXTURE/nvim"
    make_target clean
    check "clean の終了コード 0" [ "$RC" -eq 0 ]
}

# deployed_except NAME: NAME のほかの DOTFILES、設定、skill、hook、nvim がすべて張られている
# shellcheck disable=SC2329
deployed_except() {
    local kind src dst bad=0
    while IFS=$'\t' read -r kind src dst; do
        [ "$dst" != "$FHOME/$1" ] || continue
        links_to "$dst" "$src" || { echo "張られていない（${kind}）: $dst"; bad=1; }
    done < <(run_make "$FIXTURE" "$FHOME" list-links)
    return "$bad"
}
# cleaned_except NAME: NAME だけが残り、ほかのリンクがすべて消えている
# shellcheck disable=SC2329
cleaned_except() {
    local kind src dst bad=0
    while IFS=$'\t' read -r kind src dst; do
        if [ "$dst" = "$FHOME/$1" ]; then
            links_to "$dst" "$src" || { echo "残っていない: $dst"; bad=1; }
        else
            is_absent "$dst" || { echo "消えていない（${kind}）: $dst"; bad=1; }
        fi
    done < <(run_make "$FIXTURE" "$FHOME" list-links)
    return "$bad"
}

unit29() {
    e_header "D-15: 1 件の失敗で残りを止めず、make の失敗として返す"
    local name
    # DOTFILES の最初、途中、最後と、Claude 関連、nvim
    for name in .bash_profile .zsh bin .claude/settings.json .config/nvim; do
        setup_fixture
        make_failing ln "$FHOME/$name"
        PATH="$FAIL_BIN:$PATH" make_target deploy
        check "deploy: $name に失敗すると、終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "deploy: 失敗した対象が出る" contains "$OUT" "stub: failed: $FHOME/$name"
        check "deploy: 最後にまとめて知らせる" contains "$OUT" "error: リンクの一部を張れませんでした。"
        check "deploy: 残りはすべて張る" deployed_except "$name"

        make_target deploy
        check "前提: 失敗しなければ終了コード 0" [ "$RC" -eq 0 ]
        make_failing rm "$FHOME/$name"
        PATH="$FAIL_BIN:$PATH" make_target clean
        check "clean: $name に失敗すると、終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "clean: 失敗した対象が出る" contains "$OUT" "stub: failed: $FHOME/$name"
        check "clean: 最後にまとめて知らせる" contains "$OUT" "error: リンクの一部を削除できませんでした。"
        check "clean: 残りはすべて消す" cleaned_except "$name"
    done

    # リンク先を読み取れないものを、ほかのリンクとみなして飛ばさない
    for name in .bash_profile .zsh .claude/settings.json .config/nvim; do
        setup_fixture
        make_target deploy
        make_failing readlink "$FHOME/$name"
        make_rm_stub
        PATH="$FAIL_BIN:$PATH" make_stubbed "$FIXTURE" "$FHOME" clean
        check "clean: $name の readlink に失敗すると、終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "clean: 読み取れなかった対象が出る" contains "$OUT" "error: リンク先を読み取れません: $FHOME/$name"
        check "clean: 残りはすべて消す" cleaned_except "$name"
        PATH="$FAIL_BIN:$PATH" make_stubbed "$FIXTURE" "$FHOME" uninstall
        check "uninstall: 終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "uninstall: リポジトリの削除に進まない" [ ! -s "$RM_LOG" ]
    done
    # 例外：make -i は clean の失敗を無視するので、保護の確認を通れば、削除に進む
    PATH="$FAIL_BIN:$PATH" make_stubbed "$FIXTURE" "$FHOME" -i uninstall
    check "make -i uninstall: clean の失敗では止まらない" [ "$(cat "$RM_LOG")" = "-rf|--|$FIXTURE" ]

    # make -i でも、残りを済ませることは変わらない
    setup_fixture
    make_failing ln "$FHOME/.zsh"
    PATH="$FAIL_BIN:$PATH" make_target -i deploy
    check "make -i deploy: 残りはすべて張る" deployed_except .zsh
    make_target deploy
    make_failing rm "$FHOME/.zsh"
    PATH="$FAIL_BIN:$PATH" make_target -i clean
    check "make -i clean: 残りはすべて消す" cleaned_except .zsh
}

unit30() {
    e_header "D-16: make list は、途中の失敗を隠さない"
    setup_fixture
    make_target list
    check "終了コード 0" [ "$RC" -eq 0 ]
    rm "$FIXTURE/.bashrc"
    make_target list
    check "無いものがあると、終了コードが 0 でない" [ "$RC" -ne 0 ]
    check "残りは表示する" contains "$OUT" ".zshrc"
}

# unquoted_paths FILE: Makefile のコメント以外の行で、$(DOTPATH)、$(HOME)、$(abspath ...) が
# 引用符の外にあれば、行番号と内容を出力する。二重引用符の中の単一引用符は、引用符とみなさない。
# macOS の awk は、日本語をバイトの途中で切ると止まるので、先に ASCII 以外のバイトを除く
unquoted_paths() {
    LC_ALL=C tr -d '\200-\377' < "$1" | awk '!/^[[:space:]]*@?#/ {
        quote = ""
        for (i = 1; i <= length($0); i++) {
            c = substr($0, i, 1)
            if (c == "\\" && quote != "\047") { i++; continue }
            if (quote == "" && (c == "\"" || c == "\047")) { quote = c; continue }
            if (c == quote) { quote = ""; continue }
            if (quote == "" && substr($0, i) ~ /^\$\((DOTPATH|HOME|abspath )/) { print FNR ": " $0; break }
        }
    }'
}

unit31() {
    e_header "D-17: Makefile は、パスを必ず引用符で囲む"
    local found sample
    new_tmp_dir; sample="$NEW_DIR/sample"
    # shellcheck disable=SC2016
    printf '%s\n' '# $(DOTPATH)' '	@a "$(DOTPATH)/x" '"'"'$(HOME)'"'" '	@A=$(DOTPATH) b' '	@bash "$(HOME)"/x $(DOTPATH)/y' \
        '	$(if x,単一引用符) "日本語 $(HOME)"' '	@echo 日本語 $(HOME)' \
        > "$sample"
    check "前提: 引用符の外にある 3 行だけを見つける" \
        [ "$(unquoted_paths "$sample" | cut -d : -f 1 | tr '\n' ' ')" = "3 4 6 " ]
    found="$(unquoted_paths "$DOTPATH/Makefile")" || found="調べられない"
    if [ -z "$found" ]; then
        ok "引用符の外で使っている行が無い"
    else
        ng "Makefile で、パスを引用符で囲んでください"
        printf '%s\n' "$found" | e_indent
    fi
}

unit32() {
    e_header "D-18: 空白を含む場所のリポジトリで make を呼ぶ"
    works_in "re po" "ho me"
    e_header "D-18: 日本語を含む場所のリポジトリで make を呼ぶ"
    works_in "日本語 の場所" "利用者のホーム"
}

# works_in REPO_NAME HOME_NAME: その名前のリポジトリと HOME で、make の各ターゲットが動く
works_in() {
    local target script args message
    new_tmp_dir; FIXTURE="$NEW_DIR/$1"
    new_tmp_dir; FHOME="$NEW_DIR/$2"
    if ! message="$({ mkdir "$FHOME" && make_fixture "$FIXTURE" && add_doctor; } 2>&1)"; then
        ng "この名前の fixture を作れない（$1、$2）: $message"
        return
    fi
    make_target list-links
    check "list-links の終了コード 0" [ "$RC" -eq 0 ]
    check "list-links のリンク元が正しい" contains "$OUT" "$FIXTURE/claude/skills/commit"$'\t'
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    for target in doctor doctor-verbose; do
        make_target "$target" DOCTOR_ARGS="--only dotfiles"
        check "$target の終了コード 0" [ "$RC" -eq 0 ]
        check "$target がリンクを調べている" contains "$OUT" "件すべて正常"
    done

    # 残りは、呼ばれたことと引数だけを記録するスクリプトに置き換えて調べる（本物は実行しない）
    while IFS='|' read -r target script args; do
        # shellcheck disable=SC2016
        printf 'printf "%%s|%%s|%%s\\n" "$0" "${DOTPATH:-}" "$*"\n' > "$FIXTURE/etc/test/$script"
        make_target "$target" OS=fedora
        case "$target" in
            test-container*|test-integration) check "$target" [ "$RC:$OUT" = "0:$FIXTURE/etc/test/$script||$args" ] ;;
            *) check "$target" [ "$RC:$OUT" = "0:$FIXTURE/etc/test/$script|$FIXTURE|$args" ] ;;
        esac
    done <<'EOF'
test|test.sh|
lint-fix|shellcheck_fix.sh|
test-container|run_container.sh|fedora
test-container-full|run_container.sh|fedora --init
test-integration|run_integration.sh|
EOF

    make_target clean
    check "clean の終了コード 0" [ "$RC" -eq 0 ]
    check "clean でリンクが消える" [ -z "$(find "$FHOME" -type l)" ]
    make_rm_stub
    make_stubbed "$FIXTURE" "$FHOME" uninstall
    check "uninstall の終了コード 0" [ "$RC" -eq 0 ]
    check "uninstall はこのリポジトリだけを削除しようとする" [ "$(cat "$RM_LOG")" = "-rf|--|$FIXTURE" ]
}

# make_rm_stub: 引数を RM_LOG に記録する rm を RM_BIN に置く。clean が使う「rm -v」だけは
# 本物を実行し、ほか（uninstall の rm -rf）は記録するだけで何も消さない
RM_BIN=""
RM_LOG=""
make_rm_stub() {
    new_tmp_dir; RM_BIN="$NEW_DIR"
    new_tmp_dir; RM_LOG="$NEW_DIR/log"
    : > "$RM_LOG"
    {
        printf '#!/bin/bash\nLOG=%q\nREAL=%q\n' "$RM_LOG" "$(command -v rm)"
        cat <<'STUB'
[ "$1" != -v ] || exec "$REAL" "$@"
(IFS='|'; printf '%s\n' "$*" >> "$LOG")
STUB
    } > "$RM_BIN/rm"
    chmod +x "$RM_BIN/rm"
}

# make_stubbed REPO HOME_DIR ARGS...: rm を記録用のものに替えて make を呼び、OUT と RC に入れる。
# uninstall_is_safe は、make が拒否するパスでは確かめられないので、代わりに、対象が
# テストの一時ディレクトリの中にあることと、rm が置き換わっていることを確かめる
make_stubbed() {
    local repo="$1" home="$2" given="$2" dir phys; shift 2
    RC=99; OUT="unsafe: 実行しなかった"
    # 相対パスの HOME は、make -C によって REPO の中になる
    case "$home" in *..*) return 0 ;; ""|/*) ;; *) home="" ;; esac
    for dir in "$repo" ${home:+"$home"}; do
        # HOME を検索できない場合も確かめられるよう、親の物理パスで調べる
        [ -d "$dir" ] && [ ! -L "$dir" ] || return 0
        phys="$(unset CDPATH; cd -P "${dir%/*}" 2>/dev/null && pwd -P)/${dir##*/}" || return 0
        case "$phys" in "$TEST_HOME"/?*) ;; *) return 0 ;; esac
    done
    [ "$(PATH="$RM_BIN:$PATH" bash -c 'command -v rm')" = "$RM_BIN/rm" ] || return 0
    RC=0
    OUT="$(PATH="$RM_BIN:$PATH" run_make "$repo" "$given" "$@" 2>&1)" || RC=$?
}

# snapshot DIR...: 一覧、ファイルの内容、リンク先を出力する
snapshot() {
    local dir
    for dir in "$@"; do
        (unset CDPATH; cd "$dir" && {
            find . -exec ls -ld {} + | awk '{ print $1 }' | LC_ALL=C sort | uniq -c
            list_tree .
            find . -type f -exec cksum {} + | LC_ALL=C sort
            find . -type l -exec readlink {} \; | LC_ALL=C sort
        })
    done
}

# rejected: 直前の make が、対応していないパスとして拒否した
rejected() {
    [ "$RC" -ne 0 ] && [ "$RC" -ne 99 ] && contains "$OUT" "対応していないパスです"
}

# expect_rejected LABEL REPO HOME_DIR DIR...: どのターゲットも拒否され、rm が呼ばれず、
# DIR の中が変わらない
expect_rejected() {
    local label="$1" repo="$2" home="$3" before args bad=""; shift 3
    before="$(snapshot "$@")"
    make_rm_stub
    make_stubbed "$repo" "$home" list-links
    # HOME が空のときに拒否されなければ、deploy は / の直下に書き込む。ここで止める
    if [ -z "$home" ] && ! rejected; then
        ng "$label: 拒否されない。危険なので、ほかのターゲットは実行しない"
        return
    fi
    for args in list-links doctor deploy "-i deploy" clean uninstall "-i uninstall" "-n uninstall"; do
        # shellcheck disable=SC2086
        make_stubbed "$repo" "$home" $args
        rejected || bad="$bad [$args]"
    done
    check "$label: どのターゲットも拒否する（拒否しなかったもの:${bad:- 無し}）" [ -z "$bad" ]
    check "$label: rm が呼ばれない" [ ! -s "$RM_LOG" ]
    check "$label: 何も変わらない" [ "$before" = "$(snapshot "$@")" ]
}

unit33() {
    e_header "D-19: 対応できない文字を含むパスを、レシピの前に拒否する"
    local name shown plain repos homes
    # 名前から引用符を除いた隣のディレクトリも用意する。別の場所として解釈されれば、変化が出る
    # shellcheck disable=SC2016
    for name in "a'b" "a'b'c" 'other"co"py' 'a`b' 'a$b' 'a\b' $'a\nb' $'a\tb'; do
        setup_fixture
        shown="$(printf '%s' "$name" | tr '\n\t' '??')"
        new_tmp_dir; repos="$NEW_DIR"
        new_tmp_dir; homes="$NEW_DIR"
        plain="$(printf '%s' "$name" | tr -d "'\"")"
        cp -R "$FIXTURE" "$repos/$name" || { ng "作れない: $shown"; continue; }
        [ "$plain" = "$name" ] || cp -R "$FIXTURE" "$repos/$plain"
        mkdir "$repos/$name/.claude"
        echo state > "$repos/$name/.claude/history"
        expect_rejected "リポジトリ $shown" "$repos/$name" "$FHOME" "$repos" "$FHOME"

        mkdir "$homes/$name" || { ng "作れない: $shown"; continue; }
        [ "$plain" = "$name" ] || mkdir "$homes/$plain"
        ln -s "$FIXTURE/claude" "$homes/$name/.claude"
        expect_rejected "HOME $shown" "$FIXTURE" "$homes/$name" "$FIXTURE" "$homes"
    done
    setup_fixture
    expect_rejected "HOME が空" "$FIXTURE" "" "$FIXTURE"
    # / で始まらなければ、make を実行した場所からの相対パスになり、リポジトリの中に書き込む
    # shellcheck disable=SC2088
    for name in -n '~' relative/dir ./x "x /y" "x'/y"; do
        setup_fixture
        expect_rejected "HOME=$name" "$FIXTURE" "$name" "$FIXTURE"
    done
    for name in " $FHOME" $'\r'"$FHOME"; do
        RC=0; OUT="$(env -i PATH="$PATH" HOME="$name" make -s -C "$FIXTURE" list-links 2>&1)" || RC=$?
        check "先頭が空白か復帰文字の HOME を拒否する" rejected
    done

    make_rm_stub
    make_stubbed "$FIXTURE" "$FHOME" DOTPATH= print-dotpath
    check "DOTPATH が空なら拒否する" rejected
    make_stubbed "$FIXTURE" "$FHOME" DOTPATH=relative print-dotpath
    check "DOTPATH が / で始まらなければ拒否する" rejected
    make_stubbed "$FIXTURE" "$FHOME" HOME="/it's" print-dotpath
    check "メッセージに変数の名前と値が出る" contains "$OUT" "HOME=[/it's]"
    check "メッセージに見つかった文字が出る" contains "$OUT" "単一引用符"

    # HOME の渡し方によらない（環境変数、MAKEFLAGS）。$ は、make が展開する前の値で判定する
    # shellcheck disable=SC2016
    for name in "/it's" '/a$b' '/a$(shell touch D19_MARKER)'; do
        RC=0; OUT="$(env -i PATH="$PATH" HOME="$name" make -s -C "$FIXTURE" list-links 2>&1)" || RC=$?
        check "環境変数の HOME でも拒否する: $name" rejected
    done
    check "HOME の中の関数が実行されない" is_absent "$FIXTURE/D19_MARKER"
    RC=0
    OUT="$(env -i PATH="$PATH" HOME="$FHOME" MAKEFLAGS="HOME=/it's" make -s -C "$FIXTURE" print-dotpath 2>&1)" || RC=$?
    check "MAKEFLAGS の HOME でも拒否する" rejected
}

unit34() {
    e_header "D-20: 拒否する文字のほかは、どの引用符でも同じに解釈される"
    local name='!#%&()*+,-.:;<=>?@[]^_{|}~ x' links
    new_tmp_dir; FIXTURE="$NEW_DIR/r$name"
    new_tmp_dir; FHOME="$NEW_DIR/h$name"
    if ! mkdir "$FHOME" || ! make_fixture "$FIXTURE"; then
        ng "この名前の fixture を作れない: $name"
        return
    fi
    make_target print-dotpath
    check "print-dotpath が正しい" [ "$RC:$OUT" = "0:$FIXTURE" ]
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    check "list-links のとおりに張られる" deployed_except ""
    links="$(find "$FHOME" -type l | wc -l)"
    check "張られた数が list-links と同じ" \
        [ "$links" -eq "$(run_make "$FIXTURE" "$FHOME" list-links | wc -l)" ]
    make_rm_stub
    make_stubbed "$FIXTURE" "$FHOME" uninstall
    check "uninstall はこのリポジトリだけを削除しようとする" [ "$RC:$(cat "$RM_LOG")" = "0:-rf|--|$FIXTURE" ]
    check "リンクはすべて消える" [ -z "$(find "$FHOME" -type l)" ]
}

unit35() {
    e_header "D-21: uninstall は、確認したパスだけを削除する"
    local repos log repo flag guarded
    # 拒否の検査を外した写しで、引用符のために別の場所と解釈されるときも、確認と削除がずれない
    setup_fixture
    new_tmp_dir; log="$NEW_DIR/guard"
    grep -v '^[$](call require_safe_path' "$FIXTURE/Makefile" > "$NEW_DIR/Makefile"
    cp "$NEW_DIR/Makefile" "$FIXTURE/Makefile"
    # shellcheck disable=SC2016
    {
        echo 'eval "$(declare -f uninstall_guard | sed "1s/uninstall_guard/real_guard/")"'
        printf 'uninstall_guard() { printf "%%s\\n" "$2" >> %q; real_guard "$@"; }\n' "$log"
    } >> "$FIXTURE/etc/lib/link.sh"
    new_tmp_dir; repos="$NEW_DIR"
    cp -R "$FIXTURE" "$repos/abc"
    for repo in "$repos/abc" "$repos/a'b'c"; do
        [ -d "$repo" ] || { cp -R "$FIXTURE" "$repo"; mkdir "$repo/.claude"; echo state > "$repo/.claude/history"; }
        for flag in "" -i; do
            : > "$log"
            make_rm_stub
            # shellcheck disable=SC2086
            make_stubbed "$repo" "$FHOME" $flag uninstall
            guarded="$(tail -n 1 "$log")"
            check "make $flag uninstall: 確認を通ったパスだけを rm に渡す（${repo##*/}）" \
                [ "$(cat "$RM_LOG")" = "-rf|--|${guarded:-確認が無い}" ]
        done
    done
    make_rm_stub
    make_stubbed "$repos/abc" "$FHOME" -n uninstall
    check "make -n uninstall は rm を実行しない" [ "$RC:$(cat "$RM_LOG")" = "0:" ]
}

# 以下の番号（DH-NN）は docs/design/02a-claude-settings.md 4.1 節に対応する。
# ~/.claude/hooks に置く hook のスクリプトを扱う。

HOOK_NAME="check-shell.sh"

# commit_fixture: fixture の今の内容を git に記録する。以後の変更を fixture_is_clean で調べる
fixture_git_in() {
    local repo="$1"; shift
    env -i PATH="$PATH" HOME="$TEST_HOME" GIT_CONFIG_NOSYSTEM=1 \
        git -C "$repo" -c user.name=test -c user.email=test@example.invalid "$@"
}
fixture_git() {
    fixture_git_in "$FIXTURE" "$@"
}
commit_fixture() {
    fixture_git init -q && fixture_git add -A && fixture_git commit -q -m fixture
}
# check に名前で渡して呼ぶため、ShellCheck には呼び出しが見えない（is_repo_hook も同じ）
# shellcheck disable=SC2329
fixture_is_clean() {
    local status
    status="$(fixture_git status --porcelain --ignored)" && [ -z "$status" ]
}

# is_repo_hook: fixture の hook のスクリプトが、元の内容の通常のファイルのままである
# shellcheck disable=SC2329
is_repo_hook() {
    is_real_file "$FIXTURE/claude/hooks/$HOOK_NAME" \
        && cmp -s "$DOTPATH/claude/hooks/$HOOK_NAME" "$FIXTURE/claude/hooks/$HOOK_NAME"
}

dh01() {
    e_header "DH-01: hook のスクリプトの配置と削除"
    local links hooks
    setup_fixture
    hooks="$FHOME/.claude/hooks"
    links="$(run_make "$FIXTURE" "$FHOME" list-links)"
    check "list-links に出る" contains "$links" \
        "file"$'\t'"$FIXTURE/claude/hooks/$HOOK_NAME"$'\t'"$hooks/$HOOK_NAME"
    make_target clean
    check "何も無い状態の clean は、終了コード 0" [ "$RC" -eq 0 ]
    check "clean は ~/.claude を作らない" is_absent "$FHOME/.claude"
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "~/.claude/hooks は実ディレクトリ" is_real_dir "$hooks"
    check "リンクが張られる" links_to "$hooks/$HOOK_NAME" "$FIXTURE/claude/hooks/$HOOK_NAME"
    check "hook の警告が出ない" [ "$(printf '%s\n' "$OUT" | grep -c 'warning: ')" -eq 0 ]

    # 利用者のファイルとリンクは、もう一度の deploy でも clean でも変わらない
    echo "mine" > "$hooks/mine.sh"
    ln -s /dev/null "$hooks/other.sh"
    make_target deploy
    check "2 回目も終了コード 0" [ "$RC" -eq 0 ]
    check "2 回目もリンクのまま" links_to "$hooks/$HOOK_NAME" "$FIXTURE/claude/hooks/$HOOK_NAME"
    check ".bak. を作らない" no_backup "$FHOME"
    make_target clean
    check "clean の終了コード 0" [ "$RC" -eq 0 ]
    check "clean でリンクが消える" is_absent "$hooks/$HOOK_NAME"
    check "利用者のファイルは残る" has_content "$hooks/mine.sh" "mine"
    check "利用者のリンクは残る" links_to "$hooks/other.sh" /dev/null
    check "リポジトリのスクリプトは変わらない" is_repo_hook
}

dh02() {
    e_header "DH-02: 同じ場所に実ファイルがある"
    local hooks bak
    setup_fixture
    hooks="$FHOME/.claude/hooks"
    mkdir -p "$hooks"
    echo "mine" > "$hooks/$HOOK_NAME"
    make_target clean
    check "clean は実ファイルを消さない" has_content "$hooks/$HOOK_NAME" "mine"
    make_target deploy
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "リンクが張られる" links_to "$hooks/$HOOK_NAME" "$FIXTURE/claude/hooks/$HOOK_NAME"
    bak="$(find "$hooks" -name "$HOOK_NAME.bak.*")"
    check "元のファイルが退避される" has_content "$bak" "mine"
}

dh03() {
    e_header "DH-03: ~/.claude がリポジトリ内を指す"
    local name before
    for name in .claude claude; do
        setup_fixture
        mkdir -p "$FIXTURE/$name"
        ln -s "$FIXTURE/$name" "$FHOME/.claude"
        before="$(list_tree "$FIXTURE")"
        make_target deploy
        check "$name: deploy の終了コード 0" [ "$RC" -eq 0 ]
        check "$name: deploy で何も増えない" [ "$before" = "$(list_tree "$FIXTURE")" ]
        make_target clean
        check "$name: clean の終了コード 0" [ "$RC" -eq 0 ]
        check "$name: clean で何も消えない" [ "$before" = "$(list_tree "$FIXTURE")" ]
        check "$name: リポジトリのスクリプトは変わらない" is_repo_hook
    done
}

# check_hooks_skipped WARNING: deploy が警告を出して hook だけを飛ばし、ほかは配置したこと
check_hooks_skipped() {
    local name
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    check "deploy が警告を出す" contains "$OUT" "$1"
    check "deploy が hook を更新しないと伝える" contains "$OUT" "hook のスクリプトのリンクは更新しません"
    for name in CLAUDE.md settings.json ai.env skills/commit; do
        check "~/.claude/$name のリンク" links_to "$FHOME/.claude/$name" "$FIXTURE/claude/$name"
    done
}

# check_clean_skipped WARNING: clean が警告を出し、ほかのリンクは消したこと
check_clean_skipped() {
    check "DH-06: clean の終了コード 0" [ "$RC" -eq 0 ]
    check "DH-06: clean が警告を出す" contains "$OUT" "$1"
    check "DH-06: clean が hook を削除しないと伝える" contains "$OUT" "hook のスクリプトのリンクは削除しません"
    check "DH-06: ほかのリンクは消える" is_absent "$FHOME/.claude/settings.json"
}

dh04() {
    e_header "DH-04、DH-06: ~/.claude/hooks がリポジトリの claude/hooks を指す"
    test_require git "DH-04" || return 0
    local hooks warning="warning: ~/.claude/hooks がリンクです"
    setup_fixture
    commit_fixture || { ng "fixture を git に記録できない"; return; }
    hooks="$FHOME/.claude/hooks"
    mkdir "$FHOME/.claude"
    ln -s "$FIXTURE/claude/hooks" "$hooks"
    make_target deploy
    check_hooks_skipped "$warning"
    check "リポジトリに .bak. が無い" no_backup "$FIXTURE"
    check "スクリプトが通常のファイルのまま" is_repo_hook
    check "git status に差分が無い" fixture_is_clean
    make_target clean
    check_clean_skipped "$warning"
    check "DH-06: ~/.claude/hooks のリンクが残る" links_to "$hooks" "$FIXTURE/claude/hooks"
    check "DH-06: スクリプトが通常のファイルのまま" is_repo_hook
    check "DH-06: git status に差分が無い" fixture_is_clean
}

dh05() {
    e_header "DH-05、DH-06: ~/.claude/hooks が別のディレクトリへのリンク"
    local hooks outside before warning="warning: ~/.claude/hooks がリンクです"
    setup_fixture
    new_tmp_dir; outside="$NEW_DIR"
    hooks="$FHOME/.claude/hooks"
    mkdir "$FHOME/.claude"
    echo "mine" > "$outside/$HOOK_NAME"
    # リンク先にあるものは、このリポジトリを指すリンクでも消さない
    ln -s "$FIXTURE/claude/hooks/$HOOK_NAME" "$outside/link.sh"
    ln -s "$outside" "$hooks"
    before="$(list_tree "$outside")"
    make_target deploy
    check_hooks_skipped "$warning"
    make_target clean
    check_clean_skipped "$warning"
    check "リンクが変わらない" links_to "$hooks" "$outside"
    check "リンク先の一覧が変わらない" [ "$before" = "$(list_tree "$outside")" ]
    check "リンク先のファイルが変わらない" has_content "$outside/$HOOK_NAME" "mine"

    # clean が、リンク先にある同名のリンクも消さないこと
    rm "$outside/$HOOK_NAME"
    ln -s "$FIXTURE/claude/hooks/$HOOK_NAME" "$outside/$HOOK_NAME"
    make_target clean
    check "DH-06: リンク先の同名のリンクも残る" \
        links_to "$outside/$HOOK_NAME" "$FIXTURE/claude/hooks/$HOOK_NAME"

    e_header "DH-05、DH-06: ~/.claude/hooks が壊れたリンク"
    setup_fixture
    hooks="$FHOME/.claude/hooks"
    mkdir "$FHOME/.claude"
    ln -s "$FHOME/none" "$hooks"
    make_target deploy
    check_hooks_skipped "$warning"
    make_target clean
    check_clean_skipped "$warning"
    check "リンクが変わらない" links_to "$hooks" "$FHOME/none"
    check "リンク先を作らない" is_absent "$FHOME/none"

    e_header "DH-05、DH-06: ~/.claude/hooks が通常のファイル"
    warning="warning: ~/.claude/hooks がディレクトリではありません"
    setup_fixture
    hooks="$FHOME/.claude/hooks"
    mkdir "$FHOME/.claude"
    echo "mine" > "$hooks"
    make_target deploy
    check_hooks_skipped "$warning"
    make_target clean
    check_clean_skipped "$warning"
    check "ファイルが変わらない" has_content "$hooks" "mine"
}

dh07() {
    e_header "DH-07: 追跡されていない hook のスクリプトを扱わない"
    local before name hooks
    setup_fixture
    hooks="$FHOME/.claude/hooks"
    before="$(run_make "$FIXTURE" "$FHOME" list-links)"
    # コマンドを含む名前は、make が空白で分割しないよう、空白を使わずに書く
    # shellcheck disable=SC2016
    for name in extra.sh "a b.sh" '`pwd>BACKQUOTE`.sh' 'x$(pwd>DOLLAR).sh' 'y;pwd>SEMICOLON;.sh' \
        "z';pwd>SQUOTE;'.sh" 'w";pwd>DQUOTE;".sh'; do
        printf 'echo extra\n' > "$FIXTURE/claude/hooks/$name"
    done
    check "list-links の出力が変わらない" [ "$before" = "$(run_make "$FIXTURE" "$FHOME" list-links)" ]
    make_target deploy
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    check "配置されるのは $HOOK_NAME だけ" [ "$(list_tree "$hooks")" = "."$'\n'"./$HOOK_NAME" ]
    ln -s "$FIXTURE/claude/hooks/extra.sh" "$hooks/extra.sh"
    make_target clean
    check "clean の終了コード 0" [ "$RC" -eq 0 ]
    check "clean は一覧に無いリンクを消さない" [ "$(list_tree "$hooks")" = "."$'\n'"./extra.sh" ]
    for name in BACKQUOTE DOLLAR SEMICOLON SQUOTE DQUOTE; do
        check "ファイル名がコマンドとして実行されない: $name" \
            [ -z "$(find "$FIXTURE" "$FHOME" -name "$name")" ]
    done
}

dh08() {
    e_header "DH-08: 追跡している hook のスクリプトが、すべて一覧にある"
    check_tracked claude/hooks "DH-08"
}

unit36() {
    e_header "U-13: HOME を検索できないときの uninstall"
    local mode flag before
    for mode in 0700 0600 0000; do
        for flag in "" -i; do
            setup_fixture
            echo state > "$FIXTURE/claude/history"
            ln -s "$FIXTURE/claude" "$FHOME/.claude"
            before="$(snapshot "$FIXTURE")"
            make_rm_stub
            lock_dir "$mode" "$FHOME"
            if [ "$mode" != 0700 ] && [ -L "$FHOME/.claude" ]; then
                unlock_dir
                test_skip "U-13 HOME の権限 $mode" "権限を外しても検索できる（root など）ため確認できない"
                break
            fi
            # shellcheck disable=SC2086
            make_stubbed "$FIXTURE" "$FHOME" $flag uninstall
            unlock_dir
            check "$mode: make $flag uninstall を実行した" [ "$RC" -ne 99 ]
            check "$mode: make $flag uninstall は rm -rf を呼ばない" [ ! -s "$RM_LOG" ]
            check "$mode: リポジトリが変わらない" [ "$before" = "$(snapshot "$FIXTURE")" ]
            [ -n "$flag" ] || check "$mode: 終了コードが 0 でない" [ "$RC" -ne 0 ]
            [ "$mode" = 0700 ] || check "$mode: 理由が出る" contains "$OUT" "確認できないため、削除を中止します"
        done
    done
    setup_fixture
    make_rm_stub
    make_stubbed "$FIXTURE" "$FHOME" uninstall
    check "0700 で、保護する対象が無ければ、削除に進む" [ "$RC:$(cat "$RM_LOG")" = "0:-rf|--|$FIXTURE" ]
}

# dst_state PATH: PATH の種類、リンク先、ファイルの内容、ディレクトリの中身を出力する
dst_state() {
    if [ -L "$1" ]; then echo "link $(readlink "$1")"
    elif [ -d "$1" ]; then echo "dir"; snapshot "$1"
    elif [ -e "$1" ]; then echo "file"; cat "$1"
    else echo "absent"
    fi
}

unit38() {
    e_header "D-22: リンク元が無いときは、リンク先に触れず、失敗として返す"
    local name src source target label before
    # DOTFILES の最初、途中、最後と、CLAUDE_FILES、nvim。リンク元は、無い場合（none）と、
    # 先の無いリンクの場合（dangling）。リンク先は、すべての種類を両方の場合で確かめる
    while read -r name src source target; do
        label="${name}（リンク元 ${source}、リンク先 ${target}）"
        setup_fixture
        rm -r "${FIXTURE:?}/$src"
        [ "$source" = none ] || ln -s "$FIXTURE/none" "$FIXTURE/$src"
        mkdir -p "$(dirname "$FHOME/$name")"
        case "$target" in
            file) echo "mine" > "$FHOME/$name" ;;
            dir) mkdir "$FHOME/$name"; echo "mine" > "$FHOME/$name/mark" ;;
            own) ln -s "$FIXTURE/$src" "$FHOME/$name" ;;
            other) ln -s /dev/null "$FHOME/$name" ;;
            broken) ln -s "$FHOME/none" "$FHOME/$name" ;;
        esac
        before="$(dst_state "$FHOME/$name")"
        make_target deploy
        check "$label: 終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "$label: 無いリンク元が出る" contains "$OUT" "error: リンク元がありません: $FIXTURE/$src"
        check "$label: 最後にまとめて知らせる" contains "$OUT" "error: リンクの一部を張れませんでした。"
        check "$label: リンク先が変わらない" [ "$before" = "$(dst_state "$FHOME/$name")" ]
        check "$label: .bak. を作らない" no_backup "$FHOME"
        check "$label: 残りはすべて張る" deployed_except "$name"
    done <<'EOF'
.bash_profile .bash_profile none absent
.zsh .zsh none dir
bin bin none other
.claude/settings.json claude/settings.json none file
.claude/ai.env claude/ai.env none own
.config/nvim nvim none broken
.bash_profile .bash_profile dangling file
.zsh .zsh dangling own
bin bin dangling dir
.claude/settings.json claude/settings.json dangling other
.claude/ai.env claude/ai.env dangling broken
.config/nvim nvim dangling absent
EOF

    # doctor も、同じリンク元を「ありません」と報告する（最後の場面は nvim）
    add_doctor || { ng "doctor を写せない"; return; }
    make_target doctor DOCTOR_ARGS="--only dotfiles"
    check "doctor の表示と食い違わない" contains "$OUT" "リンク元がありません: "

    # リンク元がリンクでも、その先があれば、これまでどおり張る
    setup_fixture
    mv "$FIXTURE/.bashrc" "$FIXTURE/real-bashrc"
    ln -s real-bashrc "$FIXTURE/.bashrc"
    make_target deploy
    check "リンク元が、先のあるリンクなら、終了コード 0" [ "$RC" -eq 0 ]
    check "リンク元が、先のあるリンクなら、すべて張る" deployed_except ""
}

# put_source_link SRC TARGET: fixture の SRC を、TARGET を指すリンクに置き換える（もとの内容は横に残す）
put_source_link() {
    mv "$FIXTURE/$1" "$FIXTURE/$1.moved" && ln -s "$2" "$FIXTURE/$1"
}

# make_blocked CASE: リンク元が、配置先の実ファイルか実ディレクトリに頼っている状態を作り、
# 配置先の名前（HOME から）を NAME、リンク元の名前（fixture から）を SRC に入れる
NAME=""
SRC=""
make_blocked() {
    local up outside
    setup_fixture
    up="../../${FHOME##*/}"     # fixture の直下から見た HOME
    case "$1" in
        settings-*) NAME=.claude/settings.json; SRC=claude/settings.json ;;
        hook-*) NAME=".claude/hooks/$HOOK_NAME"; SRC="claude/hooks/$HOOK_NAME" ;;
        nvim-*) NAME=.config/nvim; SRC=nvim ;;
        zsh-*) NAME=.zsh; SRC=.zsh ;;
        *) NAME=.tmux.conf; SRC=.tmux.conf ;;
    esac
    mkdir -p "$(dirname "$FHOME/$NAME")"
    case "$NAME" in
        .config/nvim|.zsh)
            mkdir -p "$FHOME/$NAME/sub"
            echo "mine" > "$FHOME/$NAME/sub/mark" ;;
        *) echo "mine" > "$FHOME/$NAME" ;;
    esac
    case "$1" in
        file-absolute|settings-absolute|hook-absolute|nvim-self) put_source_link "$SRC" "$FHOME/$NAME" ;;
        file-relative) put_source_link "$SRC" "$up/$NAME" ;;
        file-chain)
            ln -s .tmux.conf "$FHOME/middle"
            put_source_link "$SRC" "$FHOME/middle" ;;
        nvim-inside) put_source_link "$SRC" "$FHOME/$NAME/sub" ;;
        nvim-relative) put_source_link "$SRC" "$up/$NAME/sub" ;;
        zsh-parent)
            # 途中のディレクトリがリンクで、文字列だけでは配置先の中だと分からない
            ln -s .zsh "$FHOME/alias"
            put_source_link "$SRC" "$FHOME/alias/sub" ;;
        nvim-through)
            # 実体は配置先の外にあるが、配置先の中のリンクを通らないと届かない
            new_tmp_dir; outside="$NEW_DIR"
            ln -s "$outside" "$FHOME/$NAME/out"
            put_source_link "$SRC" "$FHOME/$NAME/out" ;;
        *) ng "未定義の場面: $1" ;;
    esac
}

# expect_untouched LABEL BEFORE REPO_BEFORE: 直前の deploy が、NAME を理由に失敗し、配置先とリンク元を変えず、
# 残りをすべて張った
expect_untouched() {
    check "$1: 終了コードが 0 でない" [ "$RC" -ne 0 ]
    check "$1: 配置先の種類と内容が変わらない" [ "$2" = "$(dst_state "$FHOME/$NAME")" ]
    check "$1: .bak. を作らない" no_backup "$FHOME"
    check "$1: リポジトリの中が変わらない" [ "$3" = "$(snapshot "$FIXTURE")" ]
    check "$1: 最後にまとめて知らせる" contains "$OUT" "error: リンクの一部を張れませんでした。"
}

unit40() {
    e_header "D-24: 配置先を退避するとリンク元が見えなくなるときは、触れずに、失敗として返す"
    local scene before repo_before
    for scene in file-absolute file-relative file-chain nvim-inside nvim-relative nvim-self \
        zsh-parent nvim-through settings-absolute hook-absolute; do
        make_blocked "$scene"
        check "前提（${scene}）: リンク元をたどれる" [ -e "$FIXTURE/$SRC" ]
        before="$(dst_state "$FHOME/$NAME")"
        repo_before="$(snapshot "$FIXTURE")"
        make_target deploy
        expect_untouched "$scene" "$before" "$repo_before"
        check "$scene: リンク元と配置先の場所が出る" \
            contains "$OUT" "error: リンク元が、配置先かその中を指しています: $FIXTURE/$SRC -> $FHOME/$NAME"
        check "$scene: 次にすることが出る" contains "$OUT" "git checkout -- <ファイル>"
        check "$scene: 残りはすべて張る" deployed_except "$NAME"
    done

    # リンク元がリンクでなくても、配置先の中にあれば同じである
    new_tmp_dir; FHOME="$NEW_DIR"
    NAME=.zsh
    mkdir "$FHOME/.zsh"
    FIXTURE="$FHOME/.zsh/repo"
    make_fixture "$FIXTURE" || { ng "fixture を作れません"; return; }
    before="$(dst_state "$FHOME/$NAME")"
    repo_before="$(snapshot "$FIXTURE")"
    make_target deploy
    expect_untouched "リポジトリが配置先の中にある" "$before" "$repo_before"
    check "リポジトリが配置先の中にある: 場所が出る" \
        contains "$OUT" "error: リンク元が、配置先かその中を指しています: $FIXTURE/.zsh -> $FHOME/.zsh"

    # 判定できないときは、「該当しない」とみなさない。リンク元がリンクの場合と、ふつうのファイルの場合
    local how stub
    for how in fail silent clear-but-fail no-function broken-function; do
        for scene in file-absolute plain; do
            case "$scene" in
                plain)
                    setup_fixture
                    NAME=.tmux.conf
                    echo "mine" > "$FHOME/$NAME" ;;
                *) make_blocked "$scene" ;;
            esac
            new_tmp_dir; stub="$NEW_DIR"
            case "$how" in
                fail) printf '#!/bin/sh\nexit 1\n' > "$stub/bash" ;;
                silent) printf '#!/bin/sh\nexit 0\n' > "$stub/bash" ;;
                clear-but-fail) printf '#!/bin/sh\necho clear\nexit 1\n' > "$stub/bash" ;;
                no-function) printf '\nunset -f link_src_state\n' >> "$FIXTURE/etc/lib/link.sh" ;;
                broken-function) printf '\nlink_src_state() { echo unknown; }\n' >> "$FIXTURE/etc/lib/link.sh" ;;
            esac
            if [ -e "$stub/bash" ]; then chmod +x "$stub/bash"; fi
            before="$(dst_state "$FHOME/$NAME")"
            repo_before="$(snapshot "$FIXTURE")"
            PATH="$stub:$PATH" make_target deploy
            expect_untouched "判定できない（${how}、${scene}）" "$before" "$repo_before"
            check "判定できない（${how}、${scene}）: 場所が出る" contains "$OUT" \
                "error: 配置先を退避してよいか確認できないため、変更していません: $FIXTURE/.tmux.conf -> $FHOME/.tmux.conf"
            check "判定できない（${how}、${scene}）: 退避の要らないものは張る" links_to "$FHOME/.zshrc" "$FIXTURE/.zshrc"
        done
    done
}

# expect_replaced LABEL NAME BACKUPS: 直前の deploy が成功し、NAME の実体（中身は mine）を退避してリンクを
# 張った。退避したものは、HOME の全体で BACKUPS 件である。リンク先は、実体で比べる
expect_replaced() {
    local bak
    check "$1: 終了コード 0" [ "$RC" -eq 0 ]
    check "$1: リンクを張る" [ -L "$FHOME/$2" ]
    check "$1: リンク元を指す" [ "$FHOME/$2" -ef "$FIXTURE/$2" ]
    check "$1: 退避したものは $3 件" [ "$(find "$FHOME" -name '*.bak.*' | wc -l | tr -d ' ')" = "$3" ]
    bak="$(find "$FHOME" -maxdepth 1 -name "$2.bak.*")"
    if [ -d "$bak" ]; then bak="$bak/mark"; fi
    check "$1: もとの内容が、退避した先に残る" has_content "$bak" "mine"
}

unit41() {
    e_header "D-25: リンク元が配置先に頼っていなければ、これまでどおり退避して、リンクを張る"
    local outside real name
    # 1 回目は実体を退避する。2 回目は、すでに正しいリンクなので、何も退避しない
    setup_fixture
    echo "mine" > "$FHOME/.tmux.conf"
    mkdir "$FHOME/.zsh"; echo "mine" > "$FHOME/.zsh/mark"
    for name in "1 回目" "2 回目"; do
        make_target deploy
        expect_replaced "ふつうの deploy（${name}）" .tmux.conf 2
        expect_replaced "ふつうの deploy（${name}）" .zsh 2
        check "ふつうの deploy（${name}）: すべて張る" deployed_except ""
    done

    # リポジトリと HOME の場所が、リンクを通る
    for name in DOTPATH HOME; do
        setup_fixture
        new_tmp_dir; outside="$NEW_DIR"
        echo "mine" > "$FHOME/.tmux.conf"
        case "$name" in
            DOTPATH) ln -s "${FIXTURE%/*}" "$outside/link"; FIXTURE="$outside/link/repo" ;;
            HOME) ln -s "$FHOME" "$outside/link"; real="$FHOME"; FHOME="$outside/link" ;;
        esac
        make_target deploy
        # find は、引数がリンクだとその中を調べないので、HOME は実際の場所で調べる
        [ "$name" != HOME ] || FHOME="$real"
        expect_replaced "$name がリンクを通る" .tmux.conf 1
    done

    # リンク元はリンクだが、実体は配置先の外にある。名前が似ているだけの場所も含む
    for name in outside similar-file similar-dir similar-parent hardlink; do
        setup_fixture
        new_tmp_dir; outside="$NEW_DIR"
        real=.tmux.conf
        case "$name" in similar-dir|similar-parent) real=.zsh ;; esac
        case "$real" in
            .zsh) mkdir "$FHOME/.zsh"; echo "mine" > "$FHOME/.zsh/mark" ;;
            *) echo "mine" > "$FHOME/$real" ;;
        esac
        case "$name" in
            outside) echo "other" > "$outside/conf"; put_source_link "$real" "$outside/conf" ;;
            similar-file) echo "other" > "$FHOME/.tmux.conf-old"; put_source_link "$real" "$FHOME/.tmux.conf-old" ;;
            similar-dir) mkdir "$FHOME/.zsh-old"; put_source_link "$real" "$FHOME/.zsh-old" ;;
            similar-parent) mkdir -p "$FHOME/.zshrc.d/.zsh"; put_source_link "$real" "$FHOME/.zshrc.d/.zsh" ;;
            hardlink) ln "$FHOME/$real" "$outside/conf"; put_source_link "$real" "$outside/conf" ;;
        esac
        make_target deploy
        expect_replaced "リンク元の実体が配置先の外（${name}）" "$real" 1
        check "リンク元の実体が配置先の外（${name}）: 残りもすべて張る" deployed_except ""
    done
}

unit42() {
    e_header "D-26: 互いを指し合う状態からの deploy と、README の戻し方"
    local name mark
    test_require git "D-26" || return 0
    for name in .tmux.conf .zsh; do
        setup_fixture
        # 空のディレクトリは git に記録されない
        mark="$FIXTURE/$name"
        if [ -d "$mark" ]; then mark="$mark/file"; fi
        echo "repo" > "$mark"
        commit_fixture || { ng "fixture を git に記録できない"; return; }

        # 以前の make deploy が残した状態（配置先にあったものは、.bak. に移っている）
        put_source_link "$name" "$FHOME/$name"
        ln -s "$FIXTURE/$name" "$FHOME/$name"
        echo "mine" > "$FHOME/$name.bak.20260101000000"
        check "前提（${name}）: 互いを指し合い、読めない" [ ! -e "$FHOME/$name" ]
        make_target deploy
        check "$name: 終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "$name: リンク元が無いと知らせる" contains "$OUT" "error: リンク元がありません: $FIXTURE/$name"
        check "$name: 残りはすべて張る" deployed_except "$name"

        check "$name: git checkout でリンク元が戻る" fixture_git checkout -q -- "$name"
        check "$name: リンク元がリンクではなくなる" [ ! -L "$FIXTURE/$name" ]
        make_target deploy
        check "$name: 戻したあとは、終了コード 0" [ "$RC" -eq 0 ]
        check "$name: 戻したあとは、すべて張られている" deployed_except ""
        check "$name: 配置先から、リポジトリの内容を読める" [ "$(cat "$FHOME/${mark#"$FIXTURE"/}")" = "repo" ]
        check "$name: もとの内容は、.bak. に残っている" has_content "$FHOME/$name.bak.20260101000000" "mine"
    done
}

# make_linked CASE: 配置先がすでにリンクである状態を作り、NAME と SRC に名前を入れる。REAL は、リンクの先に
# ある、リポジトリの外の実体である。配置先が X を指す場合は、X が REAL である
REAL=""
make_linked() {
    local up outside kind=file
    setup_fixture
    new_tmp_dir; outside="$NEW_DIR"
    up="../../${FHOME##*/}"     # fixture の直下から見た HOME
    NAME=.tmux.conf; SRC=.tmux.conf
    case "$1" in
        settings-*) NAME=.claude/settings.json; SRC=claude/settings.json ;;
        hook-*) NAME=".claude/hooks/$HOOK_NAME"; SRC="claude/hooks/$HOOK_NAME" ;;
        nvim-*) NAME=.config/nvim; SRC=nvim; kind=dir ;;
        zsh-*) NAME=.zsh; SRC=.zsh; kind=dir ;;
        skill-*) NAME=.claude/skills/commit; SRC=claude/skills/commit; kind=dir ;;
    esac
    mkdir -p "$(dirname "$FHOME/$NAME")"
    REAL="$outside/real"
    if [ "$kind" = dir ]; then
        mkdir -p "$REAL/sub"; echo "mine" > "$REAL/mark"; echo "mine" > "$REAL/sub/mark"
    else
        echo "mine" > "$REAL"
    fi
    case "$1" in
        own|skill-own) ln -s "$FIXTURE/$SRC" "$FHOME/$NAME" ;;
        skill-absent) ;;
        skill-coexist) mkdir "$FHOME/$NAME"; echo "mine" > "$FHOME/$NAME/mark" ;;
        broken|*-broken) ln -s "$outside/none" "$FHOME/$NAME" ;;
        *) ln -s "$REAL" "$FHOME/$NAME" ;;
    esac
    case "$1" in
        # リンク元が、配置先（リンク）に頼っている
        absolute|to-broken|settings-absolute|hook-absolute|zsh-self|skill-self|skill-to-broken)
            put_source_link "$SRC" "$FHOME/$NAME" ;;
        relative) put_source_link "$SRC" "$up/$NAME" ;;
        chain)
            ln -s .tmux.conf "$FHOME/middle"
            put_source_link "$SRC" "$FHOME/middle" ;;
        zsh-inside|nvim-inside|skill-inside) put_source_link "$SRC" "$FHOME/$NAME/sub" ;;
        other-case) put_source_link "$SRC" "$FHOME/.TMUX.CONF" ;;
        # リンク元が、配置先に頼っていない
        own|broken|elsewhere|zsh-elsewhere|skill-own|skill-absent|skill-coexist|skill-broken|skill-elsewhere) ;;
        unrelated) echo "other" > "$outside/other"; put_source_link "$SRC" "$outside/other" ;;
        shared|zsh-shared|skill-shared) put_source_link "$SRC" "$REAL" ;;
        shared-chain) ln -s "$REAL" "$outside/middle"; put_source_link "$SRC" "$outside/middle" ;;
        zsh-shared-inside) put_source_link "$SRC" "$REAL/sub" ;;
        *) ng "未定義の場面: $1" ;;
    esac
}

unit43() {
    e_header "D-27: 配置先がすでにリンクでも、リンク元が見えなくなるときは、触れずに、失敗として返す"
    local scene before repo_before real_before message
    for scene in absolute relative chain zsh-inside nvim-inside zsh-self settings-absolute hook-absolute \
        to-broken other-case; do
        make_linked "$scene"
        if [ "$scene" = other-case ] && [ ! -e "$FIXTURE/$SRC" ]; then
            test_skip "D-27 $scene" "このファイルシステムは、大文字と小文字を区別する"
            continue
        fi
        message="error: リンク元が、配置先かその中を指しています: $FIXTURE/$SRC -> $FHOME/$NAME"
        if [ "$scene" = to-broken ]; then
            # 配置先の先が無いので、リンク元も見えない。先に D-22 の検査で止まる
            check "前提（${scene}）: リンク元をたどれない" [ ! -e "$FIXTURE/$SRC" ]
            message="error: リンク元がありません: $FIXTURE/$SRC"
        else
            check "前提（${scene}）: リンク元をたどれる" [ -e "$FIXTURE/$SRC" ]
        fi
        before="$(dst_state "$FHOME/$NAME")"
        repo_before="$(snapshot "$FIXTURE")"
        real_before="$(dst_state "$REAL")"
        make_target deploy
        expect_untouched "$scene" "$before" "$repo_before"
        check "$scene: 配置先のリンクの先が変わらない" [ "$real_before" = "$(dst_state "$REAL")" ]
        check "$scene: 理由と場所が出る" contains "$OUT" "$message"
        [ "$scene" = to-broken ] || check "$scene: 次にすることが出る" contains "$OUT" "git checkout -- <ファイル>"
        check "$scene: 残りはすべて張る" deployed_except "$NAME"
    done

    # 判定できないときは、「該当しない」とみなさない。リンク元が配置先に頼っていなくても、触れない
    local how stub
    for how in fail silent clear-but-fail no-function broken-function no-inode; do
        for scene in absolute elsewhere broken; do
            make_linked "$scene"
            new_tmp_dir; stub="$NEW_DIR"
            case "$how" in
                fail) printf '#!/bin/sh\nexit 1\n' > "$stub/bash" ;;
                silent) printf '#!/bin/sh\nexit 0\n' > "$stub/bash" ;;
                clear-but-fail) printf '#!/bin/sh\necho clear\nexit 1\n' > "$stub/bash" ;;
                no-function) printf '\nunset -f link_dst_state\n' >> "$FIXTURE/etc/lib/link.sh" ;;
                broken-function) printf '\nlink_dst_state() { echo unknown; }\n' >> "$FIXTURE/etc/lib/link.sh" ;;
                no-inode) printf '\nls() { return 1; }\n' >> "$FIXTURE/etc/lib/link.sh" ;;
            esac
            if [ -e "$stub/bash" ]; then chmod +x "$stub/bash"; fi
            before="$(dst_state "$FHOME/$NAME")"
            repo_before="$(snapshot "$FIXTURE")"
            PATH="$stub:$PATH" make_target deploy
            expect_untouched "判定できない（${how}、${scene}）" "$before" "$repo_before"
            check "判定できない（${how}、${scene}）: 場所が出る" contains "$OUT" \
                "error: 配置先を退避してよいか確認できないため、変更していません: $FIXTURE/$SRC -> $FHOME/$NAME"
        done
    done
}

unit44() {
    e_header "D-28: 配置先がすでにリンクで、リンク元が配置先に頼っていなければ、これまでどおり置き換える"
    local scene count want read real_before
    for scene in own broken elsewhere zsh-elsewhere unrelated shared shared-chain zsh-shared zsh-shared-inside; do
        make_linked "$scene"
        real_before="$(dst_state "$REAL")"
        # 配置先から読めるはずの内容。リンク元が実体のときは、リポジトリに目印を書く
        read="$FHOME/$NAME"
        case "$scene" in
            own|broken|elsewhere) echo "repo" > "$FIXTURE/$SRC"; want=repo ;;
            zsh-elsewhere) echo "repo" > "$FIXTURE/$SRC/mark"; read="$read/mark"; want=repo ;;
            unrelated) want=other ;;
            zsh-*) read="$read/mark"; want=mine ;;
            *) want=mine ;;
        esac
        # 2 回目は、すでに正しいリンクである
        for count in "1 回目" "2 回目"; do
            make_target deploy
            check "${scene}（${count}）: 終了コード 0" [ "$RC" -eq 0 ]
            check "${scene}（${count}）: リンク元を指す" links_to "$FHOME/$NAME" "$FIXTURE/$SRC"
            check "${scene}（${count}）: 配置先から内容を読める" [ "$(cat "$read" 2>&1)" = "$want" ]
            check "${scene}（${count}）: もとのリンクの先が変わらない" [ "$real_before" = "$(dst_state "$REAL")" ]
            check "${scene}（${count}）: .bak. を作らない" no_backup "$FHOME"
            check "${scene}（${count}）: すべて張る" deployed_except ""
        done
    done
}

unit45() {
    e_header "D-29: skill でも、リンク元が見えなくなるときは、触れずに、失敗として返す"
    local scene before repo_before real_before message
    for scene in skill-self skill-inside skill-to-broken; do
        make_linked "$scene"
        message="error: リンク元が、配置先かその中を指しています: $FIXTURE/$SRC -> $FHOME/$NAME"
        if [ "$scene" = skill-to-broken ]; then
            # リンク元をたどれないので、D-14 の検査で止まる
            check "前提（${scene}）: リンク元をたどれない" [ ! -e "$FIXTURE/$SRC" ]
            message="error: skill のディレクトリがありません: $SRC"
        else
            check "前提（${scene}）: リンク元をたどれる" [ -d "$FIXTURE/$SRC" ]
        fi
        before="$(dst_state "$FHOME/$NAME")"
        repo_before="$(snapshot "$FIXTURE")"
        real_before="$(dst_state "$REAL")"
        make_target deploy
        expect_untouched "$scene" "$before" "$repo_before"
        check "$scene: 配置先のリンクの先が変わらない" [ "$real_before" = "$(dst_state "$REAL")" ]
        check "$scene: 理由と場所が出る" contains "$OUT" "$message"
        check "$scene: ほかの skill と、残りの対象はすべて張る" deployed_except "$NAME"
    done

    # 判定だけを失敗させる。bash をすべて失敗させると、~/.claude の検査が先に止め、skill の処理に進まない
    local how stub real_bash
    real_bash="$(command -v bash)"
    for how in fail silent clear-but-fail broken-function; do
        for scene in skill-self skill-elsewhere skill-broken; do
            make_linked "$scene"
            new_tmp_dir; stub="$NEW_DIR"
            {
                printf '#!/bin/sh\ncase "$2" in *link_dst_state*)\n'
                case "$how" in
                    fail) echo 'exit 1' ;;
                    silent) echo 'exit 0' ;;
                    clear-but-fail) echo 'echo clear; exit 1' ;;
                    broken-function) echo 'echo unknown; exit 0' ;;
                esac
                printf ';; esac\nexec "%s" "$@"\n' "$real_bash"
            } > "$stub/bash"
            chmod +x "$stub/bash"
            before="$(dst_state "$FHOME/$NAME")"
            repo_before="$(snapshot "$FIXTURE")"
            PATH="$stub:$PATH" make_target deploy
            expect_untouched "判定できない（${how}、${scene}）" "$before" "$repo_before"
            check "判定できない（${how}、${scene}）: 場所が出る" contains "$OUT" \
                "error: 配置先を退避してよいか確認できないため、変更していません: $FIXTURE/$SRC -> $FHOME/$NAME"
            # 配置先が無ければ判定は要らないので、ほかの対象は張られる
            check "判定できない（${how}、${scene}）: 残りはすべて張る" deployed_except "$NAME"
        done
    done
}

unit46() {
    e_header "D-30: skill のリンク元が配置先に頼っていなければ、これまでどおり張るか、共存させる"
    local scene count want before real_before
    for scene in skill-absent skill-own skill-elsewhere skill-broken skill-shared skill-coexist; do
        make_linked "$scene"
        want=repo
        case "$scene" in
            skill-shared) want=mine ;;
            *) echo "repo" > "$FIXTURE/$SRC/mark" ;;
        esac
        before="$(dst_state "$FHOME/$NAME")"
        real_before="$(dst_state "$REAL")"
        for count in "1 回目" "2 回目"; do
            make_target deploy
            check "${scene}（${count}）: 終了コード 0" [ "$RC" -eq 0 ]
            check "${scene}（${count}）: もとのリンクの先が変わらない" [ "$real_before" = "$(dst_state "$REAL")" ]
            check "${scene}（${count}）: .bak. を作らない" no_backup "$FHOME"
            if [ "$scene" = skill-coexist ]; then
                check "${scene}（${count}）: 共存すると表示する" \
                    contains "$OUT" "skip (coexists with global skill): commit"
                check "${scene}（${count}）: 実ディレクトリが変わらない" [ "$before" = "$(dst_state "$FHOME/$NAME")" ]
                check "${scene}（${count}）: 残りはすべて張る" deployed_except "$NAME"
            else
                check "${scene}（${count}）: リンク元を指す" links_to "$FHOME/$NAME" "$FIXTURE/$SRC"
                check "${scene}（${count}）: 配置先から内容を読める" [ "$(cat "$FHOME/$NAME/mark" 2>&1)" = "$want" ]
                check "${scene}（${count}）: すべて張る" deployed_except ""
            fi
        done
    done
}

# cleaned_outside DIR: 直前の make のあと、DIR の下のリンクだけが残り、ほかがすべて消えている。
# HIDDEN に、残ったリンクを 1 行 1 件で入れる
HIDDEN=""
# shellcheck disable=SC2329
cleaned_outside() {
    local kind src dst bad=0
    HIDDEN=""
    while IFS=$'\t' read -r kind src dst; do
        case "$dst" in
            "$1"/*)
                HIDDEN="$HIDDEN$dst"$'\n'
                links_to "$dst" "$src" || { echo "残っていない: $dst"; bad=1; } ;;
            *) is_absent "$dst" || { echo "消えていない（${kind}）: $dst"; bad=1; } ;;
        esac
    done < <(run_make "$FIXTURE" "$FHOME" list-links)
    [ -n "$HIDDEN" ] || { echo "対象のリンクが無い: $1"; bad=1; }
    return "$bad"
}

unit39() {
    e_header "D-23: 検索できないディレクトリの中のリンクを、無いとみなさない"
    local name mode probe dir dst missing flag outside i
    while read -r mode name probe; do
        setup_fixture
        make_target deploy
        check "前提: deploy の終了コード 0" [ "$RC" -eq 0 ]
        dir="$FHOME"
        [ "$name" = "~" ] || dir="$FHOME/$name"
        make_rm_stub
        lock_dir "$mode" "$dir"
        if [ -L "$dir/$probe" ]; then
            unlock_dir
            test_skip "D-23 $name の権限 $mode" "権限を外しても検索できる（root など）ため確認できない"
            continue
        fi
        make_stubbed "$FIXTURE" "$FHOME" clean
        unlock_dir
        check "$mode $name: clean の終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "$mode $name: 最後にまとめて知らせる" contains "$OUT" "error: リンクの一部を削除できませんでした。"
        check "$mode $name: 検索できないところだけが残る" cleaned_outside "$dir"
        missing=""
        while IFS= read -r dst; do
            contains "$OUT" "リンクの有無を確かめられません: ${dst}（${dir}）" || missing="$missing $dst"
        done < <(printf '%s' "$HIDDEN")
        check "$mode $name: 確かめられないリンクと、理由のディレクトリがすべて出る（出ないもの:${missing:- 無し}）" \
            [ -z "$missing" ]

        # make -k（失敗しても、ほかのターゲットを続ける指定）でも、削除には進まない
        for flag in "" -k; do
            lock_dir "$mode" "$dir"
            # shellcheck disable=SC2086
            make_stubbed "$FIXTURE" "$FHOME" $flag uninstall
            unlock_dir
            check "$mode $name: make $flag uninstall の終了コードが 0 でない" [ "$RC" -ne 0 ]
            check "$mode $name: make $flag uninstall を実行した" [ "$RC" -ne 99 ]
            check "$mode $name: make $flag uninstall は、リポジトリの削除に進まない" [ ! -s "$RM_LOG" ]
        done

        make_stubbed "$FIXTURE" "$FHOME" uninstall
        check "$mode $name: 権限を戻せば、リンクを消して削除に進む" \
            [ "$RC:$(find "$FHOME" -type l):$(cat "$RM_LOG")" = "0::-rf|--|$FIXTURE" ]
    done <<'EOF'
0600 .config nvim
0000 .config nvim
0600 .claude settings.json
0600 .claude/skills commit
0600 .claude/hooks check-shell.sh
0600 ~ .zshrc
EOF

    # ~/.config がリンクで、その先への途中のディレクトリを検索できない
    setup_fixture
    new_tmp_dir; outside="$NEW_DIR"
    mkdir -p "$outside/locked/config"
    ln -s "$outside/locked/config" "$FHOME/.config"
    make_target deploy
    lock_dir 0600 "$outside/locked"
    if [ -d "$FHOME/.config" ]; then
        unlock_dir
        test_skip "D-23 リンクの先" "権限を外しても検索できる（root など）ため確認できない"
    else
        make_target clean
        unlock_dir
        check "リンクの先を検索できない: 終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "リンクの先を検索できない: 理由のディレクトリが出る" \
            contains "$OUT" "リンクの有無を確かめられません: $FHOME/.config/nvim（$outside/locked）"
    fi

    # ~/.config のリンクをたどれない理由が、権限の表示だけでは分からない場合。
    # newline は、リンク先の名前が改行で終わる。long は、たどれる回数を超える。loop は、自分を指す
    for name in newline long loop; do
        setup_fixture
        new_tmp_dir; outside="$NEW_DIR"
        mkdir -p "$outside/locked/config"
        ln -s "$FIXTURE/nvim" "$outside/locked/config/nvim"
        case "$name" in
            newline)
                ln -s alias$'\n' "$FHOME/.config"
                ln -s "$outside/locked/config" "$FHOME/alias"$'\n' ;;
            long)
                ln -s s1 "$FHOME/.config"
                for ((i = 1; i < 60; i++)); do ln -s "s$((i + 1))" "$FHOME/s$i"; done
                ln -s "$outside/locked/config" "$FHOME/s60" ;;
            loop) ln -s .config "$FHOME/.config" ;;
        esac
        make_rm_stub
        [ "$name" != newline ] || lock_dir 0600 "$outside/locked"
        if [ -d "$FHOME/.config" ]; then
            unlock_dir
            test_skip "D-23 $name" "権限を外しても検索できる（root など）ため確認できない"
            continue
        fi
        make_stubbed "$FIXTURE" "$FHOME" clean
        check "~/.config をたどれない（${name}）: clean の終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "~/.config をたどれない（${name}）: 確かめられないリンクが出る" \
            contains "$OUT" "リンクの有無を確かめられません: $FHOME/.config/nvim（"
        make_stubbed "$FIXTURE" "$FHOME" uninstall
        unlock_dir
        check "~/.config をたどれない（${name}）: uninstall の終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "~/.config をたどれない（${name}）: uninstall を実行した" [ "$RC" -ne 99 ]
        check "~/.config をたどれない（${name}）: uninstall は、リポジトリの削除に進まない" [ ! -s "$RM_LOG" ]
        check "~/.config をたどれない（${name}）: 先にあるリンクが残る" \
            links_to "$outside/locked/config/nvim" "$FIXTURE/nvim"
    done

    # 本当に無い場合は、これまでどおり成功する
    for name in absent dangling file; do
        setup_fixture
        case "$name" in
            dangling) ln -s "$FHOME/none" "$FHOME/.config" ;;
            file) echo "mine" > "$FHOME/.config" ;;
        esac
        make_target clean
        check "~/.config が無い（${name}）: 何も出さずに終了コード 0" \
            [ "$RC:$OUT" = "0:Remove symlinks created by deploy from your home directory..." ]
        make_rm_stub
        make_stubbed "$FIXTURE" "$FHOME" uninstall
        check "~/.config が無い（${name}）: uninstall は削除に進む" [ "$RC:$(cat "$RM_LOG")" = "0:-rf|--|$FIXTURE" ]
    done
    setup_fixture
    printf '\ncan_confirm_absence() { return 1; }\n' >> "$FIXTURE/etc/lib/link.sh"
    make_target clean
    check "調べる処理そのものの失敗を、無いとみなさない" [ "$RC" -ne 0 ]
}

# make_failing CMD TARGET: 引数に TARGET があるときだけ失敗し、ほかは本物を実行する CMD を
# 新しいディレクトリ FAIL_BIN に置く
FAIL_BIN=""
make_failing() {
    local real
    real="$(command -v "$1")"
    new_tmp_dir; FAIL_BIN="$NEW_DIR"
    {
        printf '#!/bin/bash\nTARGET=%q\nREAL=%q\n' "$2" "$real"
        cat <<'STUB'
for arg in "$@"; do
    [ "$arg" != "$TARGET" ] || { echo "stub: failed: $arg" >&2; exit 1; }
done
exec "$REAL" "$@"
STUB
    } > "$FAIL_BIN/$1"
    chmod +x "$FAIL_BIN/$1"
}

dh09() {
    e_header "DH-09: リンクの作成や削除の失敗を、make の失敗として返す"
    local name other first last
    first="$(list_skills "$DOTPATH" | head -n 1)"
    last="$(list_skills "$DOTPATH" | tail -n 1)"
    check "前提: skill が 2 つ以上ある" [ "$first" != "$last" ]
    for name in settings.json "skills/$first" "skills/$last" "hooks/$HOOK_NAME"; do
        case "$name" in "skills/$last") other="hooks/$HOOK_NAME" ;; *) other="skills/$last" ;; esac
        setup_fixture
        make_failing ln "$FHOME/.claude/$name"
        PATH="$FAIL_BIN:$PATH" make_target deploy
        check "deploy: $name のリンクに失敗すると、終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "deploy: $name の失敗を実際に起こした" contains "$OUT" "stub: failed: "
        check "deploy: ほかのリンク（${other}）は張る" links_to "$FHOME/.claude/$other" "$FIXTURE/claude/$other"

        make_target deploy
        check "前提: 失敗しなければ終了コード 0" [ "$RC" -eq 0 ]
        make_failing rm "$FHOME/.claude/$name"
        PATH="$FAIL_BIN:$PATH" make_target clean
        check "clean: $name の削除に失敗すると、終了コードが 0 でない" [ "$RC" -ne 0 ]
        check "clean: ほかのリンク（${other}）は消す" is_absent "$FHOME/.claude/$other"
    done

    # 退避に失敗したら、元のファイルをリンクで上書きしない
    setup_fixture
    mkdir "$FHOME/.claude"
    echo "mine" > "$FHOME/.claude/settings.json"
    make_failing mv "$FHOME/.claude/settings.json"
    PATH="$FAIL_BIN:$PATH" make_target deploy
    check "deploy: 退避に失敗すると、終了コードが 0 でない" [ "$RC" -ne 0 ]
    check "deploy: 退避できなかったファイルが残る" has_content "$FHOME/.claude/settings.json" "mine"
}

dh10() {
    e_header "DH-10: make -i でも、~/.claude/hooks のリンク先に書き込まない"
    local outside before target
    test_require git "DH-10" || return 0
    setup_fixture
    commit_fixture || { ng "fixture を git に記録できない"; return; }
    mkdir "$FHOME/.claude"
    ln -s "$FIXTURE/claude/hooks" "$FHOME/.claude/hooks"
    # 途中の失敗を無視して進んでも、保護が外れないこと
    make_failing ln "$FHOME/.claude/skills/commit"
    for target in deploy clean; do
        PATH="$FAIL_BIN:$PATH" make_target -i "$target"
        check "$target: リポジトリを指すとき、git status に差分が無い" fixture_is_clean
        check "$target: スクリプトが通常のファイルのまま" is_repo_hook
    done

    new_tmp_dir; outside="$NEW_DIR"
    echo "mine" > "$outside/$HOOK_NAME"
    ln -sfn "$outside" "$FHOME/.claude/hooks"
    before="$(list_tree "$outside")"
    for target in deploy clean; do
        PATH="$FAIL_BIN:$PATH" make_target -i "$target"
        check "$target: 別の場所を指すとき、リンク先の一覧が変わらない" [ "$before" = "$(list_tree "$outside")" ]
        check "$target: リンク先のファイルが変わらない" has_content "$outside/$HOOK_NAME" "mine"
    done
}

dh11() {
    e_header "DH-11: 一覧にあるのに無い hook のスクリプト"
    setup_fixture
    rm "$FIXTURE/claude/hooks/$HOOK_NAME"
    make_target deploy
    check "deploy の終了コードが 0 でない" [ "$RC" -ne 0 ]
    check "無いスクリプトの名前が出る" contains "$OUT" "error: hook のスクリプトがありません: claude/hooks/$HOOK_NAME"
    check "壊れたリンクを張らない" is_absent "$FHOME/.claude/hooks/$HOOK_NAME"
    check "skill は張る" links_to "$FHOME/.claude/skills/commit" "$FIXTURE/claude/skills/commit"
    check "nvim も張る" links_to "$FHOME/.config/nvim" "$FIXTURE/nvim"
    make_target clean
    check "clean の終了コード 0" [ "$RC" -eq 0 ]
}

# テストの実行
main() {
    printf '一時 HOME: %s\n' "$TEST_HOME"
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
    unit19
    unit20
    unit21
    unit22
    unit26
    unit27
    unit28
    unit29
    unit30
    unit31
    unit32
    unit33
    unit34
    unit35
    unit36
    dh01
    dh02
    dh03
    dh04
    dh05
    dh07
    dh08
    dh09
    dh10
    dh11

    # 自分自身を実行するテストと、1 度で足りるテストは、入れ子の実行では行わない
    if [ -z "${DEPLOY_TEST_NESTED:-}" ]; then
        # 検査の部品のテスト。繰り返しても確かめることは増えず、時間がかかる
        unit37
        # D-22 から D-30 は、場面が多く時間がかかる
        unit38
        unit39
        unit40
        unit41
        unit42
        unit43
        unit44
        unit45
        unit46
        unit11
        unit12
        unit23
        unit24
        unit25
    fi

    if [ "$ERR" -eq 0 ]; then
        e_success "すべてのデプロイテストが成功しました"
    else
        e_failure "一部のデプロイテストが失敗しました"
    fi
    
}

# メイン処理の実行
main
cleanup_deploy_test
exit "$ERR"
