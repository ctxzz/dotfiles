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

# new_tmp_dir: 一時ディレクトリを作り、物理パスを NEW_DIR に入れる。
# TEST_HOME の下に作るので、テストの終了時にまとめて削除される。
# 作ったものは TMP_DIRS（1 行 1 件）に記録し、破壊的なテストの安全確認に使う。
TMP_DIRS=""
NEW_DIR=""
new_tmp_dir() {
    NEW_DIR="$(mktemp -d "$TEST_HOME/tmp.XXXXXXXX")" || exit 1
    NEW_DIR="$(unset CDPATH; cd -P "$NEW_DIR" && pwd -P)" || exit 1
    TMP_DIRS="${TMP_DIRS}${NEW_DIR}
"
}

# make_fixture REPO: 最小構成のリポジトリを REPO に作る。
# Makefile と etc/lib/ だけが本物の写しで、ほかは空のファイルかディレクトリにする。
make_fixture() {
    local repo="$1" name
    mkdir -p "$repo/etc" "$repo/nvim" "$repo/claude/skills/sample" || return 1
    cp "$DOTPATH/Makefile" "$repo/Makefile" || return 1
    cp -R "$DOTPATH/etc/lib" "$repo/etc/lib" || return 1
    while IFS= read -r name; do
        if [ -d "$DOTPATH/$name" ]; then
            mkdir "$repo/$name" || return 1
        else
            : > "$repo/$name" || return 1
        fi
    done < <(list_dotfiles "$DOTPATH")
    for name in CLAUDE.md settings.json ai.env skills/sample/SKILL.md; do
        echo "fixture $name" > "$repo/claude/$name" || return 1
    done
}

# list_tree DIR: DIR の中身を、ドットで始まる名前も含めて一覧にする
list_tree() {
    (unset CDPATH; cd "$1" && find . | LC_ALL=C sort)
}
