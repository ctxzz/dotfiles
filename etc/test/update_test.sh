#!/bin/bash

# -- START sh test
#

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR

trap 'echo Error: $0: stopped; exit 1' ERR INT
#
# -- END

# make update のテスト（UD-01 〜 UD-09）。
# 設計: docs/design/05a-init-upgrade.md 3.11 節、4.6 節
#
# 一時ディレクトリに作った使い捨てのリポジトリだけを対象にする。実際のリポジトリと
# その submodule、利用者の git の設定には触れない（isolated と run_update を参照）。

test_require git "make update のテスト" || exit "$ERR"

# 削除の対象は、あとから変わらない専用の変数で持つ（deploy_test.sh と同じ形）。
TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME

cleanup_update_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_update_test EXIT

GIT_HOME="$TEST_HOME/home"
mkdir "$GIT_HOME"

SUB_PATH=".tmux/plugins/tpm"

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }

# isolated CMD ARGS...: 環境変数を引き継がずに CMD を実行する。
# GIT_DIR や MAKEFLAGS などが外から入らず、利用者とシステムの git の設定も読まない。
# git の設定は GIT_CONFIG_* で渡す。make のレシピから起動される git にも届かせるためで、
# make を経由する呼び出しには -c では渡せない。設定ファイルには書かない。
#   protocol.allow=never、protocol.file.allow=always  ローカルのパスだけを許す（通信しない）
#   commit.gpgsign=false、core.hooksPath=/dev/null    署名とフックを使わない
# GIT_CEILING_DIRECTORIES は、対象がリポジトリでなかったときに、git が一時ディレクトリの
# 外のリポジトリを探し当てるのを防ぐ。
isolated() {
    env -i PATH="$PATH" HOME="$GIT_HOME" LC_ALL=C \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
        GIT_CEILING_DIRECTORIES="$TEST_HOME" GIT_TERMINAL_PROMPT=0 \
        GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid \
        GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid \
        GIT_CONFIG_COUNT=4 \
        GIT_CONFIG_KEY_0=protocol.allow GIT_CONFIG_VALUE_0=never \
        GIT_CONFIG_KEY_1=protocol.file.allow GIT_CONFIG_VALUE_1=always \
        GIT_CONFIG_KEY_2=commit.gpgsign GIT_CONFIG_VALUE_2=false \
        GIT_CONFIG_KEY_3=core.hooksPath GIT_CONFIG_VALUE_3=/dev/null \
        "$@"
}

# g REPO ARGS...: 使い捨てのリポジトリに対する git。
# 準備に失敗したまま進むと「変わらない」ことの確認が誤って成功するため、失敗したら
# テストを終える（コマンド置換の中では、置換が失敗するだけである）。
g() {
    local repo="$1"; shift
    isolated git -C "$repo" "$@" || exit 1
}

# commit_file REPO NAME: 新しいファイル NAME を 1 つ加えてコミットする
commit_file() {
    echo "$2" > "$1/$2"
    g "$1" add -- "$2"
    g "$1" commit -q -m "add $2"
}

head_of() { g "$1" rev-parse HEAD; }

# recorded REPO: REPO の HEAD が記録している submodule のコミット
recorded() { g "$1" rev-parse "HEAD:$SUB_PATH"; }

# new_repo DIR: 空のリポジトリを作る。既定のブランチ名に頼らず master にする
# （git init -b は古い git に無いため使わない）
new_repo() {
    isolated git init -q "$1" || exit 1
    g "$1" symbolic-ref HEAD refs/heads/master
}

# setup: 1 件のテストで使うリポジトリの一式を新しく作り、場所を変数に入れる。
#   ORIGIN  元のリポジトリ（bare）      SEED  ORIGIN へコミットを足すための作業用
#   SUB     submodule の元のリポジトリ  WORK  make update を実行する写し
setup() {
    local base
    new_tmp_dir; base="$NEW_DIR"
    ORIGIN="$base/origin.git"
    SEED="$base/seed"
    SUB="$base/sub"
    WORK="$base/work"

    new_repo "$SUB"
    commit_file "$SUB" sub-1

    new_repo "$SEED"
    cp "$DOTPATH/Makefile" "$SEED/Makefile" || exit 1
    g "$SEED" add Makefile
    g "$SEED" submodule --quiet add "$SUB" "$SUB_PATH"
    g "$SEED" commit -q -m "first"

    isolated git clone -q --bare "$SEED" "$ORIGIN" || exit 1
    g "$SEED" remote add origin "$ORIGIN"
    isolated git clone -q --recurse-submodules "$ORIGIN" "$WORK" || exit 1
}

# push_commit NAME [BRANCH]: ORIGIN の BRANCH（既定は master）に新しいコミットを足す
push_commit() {
    commit_file "$SEED" "$1"
    g "$SEED" push -q origin "HEAD:refs/heads/${2:-master}"
}

# run_update: WORK で make update を実行し、出力を OUT、終了コードを RC に入れる。
# WORK が使い捨てのリポジトリの最上位でなければ、実行せずに失敗にする。
OUT=""
RC=0
run_update() {
    local top
    RC=0
    top="$(g "$WORK" rev-parse --show-toplevel)" || top=""
    case "$WORK" in "$TEST_HOME"/*) ;; *) top="" ;; esac
    if [ -z "$top" ] || [ "$top" != "$WORK" ]; then
        ng "テスト用のリポジトリを確認できないため、make update を実行しない: $WORK"
        exit 1
    fi
    OUT="$(isolated make -s --no-print-directory -C "$WORK" HOME="$GIT_HOME" update 2>&1)" || RC=$?
}

show_out() { printf '%s\n' "$OUT" | sed 's/^/    /' >&2; }

expect_success() {
    if [ "$RC" -eq 0 ]; then ok "終了コード 0"; else ng "終了コードが 0 ではない: $RC"; show_out; fi
}

expect_failure() {
    if [ "$RC" -ne 0 ]; then ok "終了コードが 0 以外"; else ng "終了コードが 0"; show_out; fi
}

# expect_same LABEL ACTUAL EXPECTED
expect_same() {
    if [ -n "$2" ] && [ "$2" = "$3" ]; then
        ok "$1"
    else
        ng "$1: 実際は ${2:-（空）}、期待は ${3:-（空）}"
        show_out
    fi
}

expect_clean() {
    local status
    status="$(g "$WORK" status --porcelain)" || status="git status が失敗"
    if [ -z "$status" ]; then ok "作業ツリーに差分が無い"; else ng "作業ツリーに差分がある: $status"; show_out; fi
}

# state: HEAD、ブランチ、作業ツリーのファイルの内容、submodule のコミット
state() {
    g "$WORK" rev-parse HEAD
    g "$WORK" symbolic-ref HEAD
    g "$WORK" status --porcelain
    (
        unset CDPATH
        cd "$WORK" || exit 1
        find . -name .git -prune -o -type f -exec cksum {} + | env LC_ALL=C sort
    )
    g "$WORK/$SUB_PATH" rev-parse HEAD
}

# expect_submodule LABEL COMMIT: submodule が COMMIT で、HEAD の記録とも一致する
expect_submodule() {
    local actual=""
    # 未初期化だと git が外側の WORK を答えるため、submodule 自身の .git を先に確かめる
    if [ -e "$WORK/$SUB_PATH/.git" ]; then
        actual="$(head_of "$WORK/$SUB_PATH")" || actual=""
    fi
    expect_same "$1" "$actual" "$2"
    expect_same "submodule が記録と一致する" "$actual" "$(recorded "$WORK")"
}

ud01() {
    e_header "UD-01: master にいて、元に新しいコミットがある"
    setup
    push_commit new
    run_update
    expect_success
    expect_same "新しいコミットを取り込む" "$(head_of "$WORK")" "$(head_of "$SEED")"
    expect_clean
}

ud02() {
    local before
    e_header "UD-02: 別のブランチにいて、元の master にだけ新しいコミットがある"
    setup
    g "$SEED" push -q origin HEAD:refs/heads/topic
    g "$WORK" fetch -q origin
    g "$WORK" checkout -q -b topic --track origin/topic
    before="$(head_of "$WORK")"
    push_commit only-master
    run_update
    expect_success
    expect_same "master のコミットを取り込まない" "$(head_of "$WORK")" "$before"
    expect_clean

    # 何も取り込まないだけの実装でも上は通るため、追跡先は取り込むことも確かめる
    g "$SEED" checkout -q -b topic "$before"
    push_commit only-topic topic
    run_update
    expect_success
    expect_same "追跡先のコミットは取り込む" "$(head_of "$WORK")" "$(head_of "$SEED")"
}

ud03() {
    local before
    e_header "UD-03: 手元と元の両方に、独自のコミットがある"
    setup
    # 統合方法の設定が無い git は、分かれていると --ff-only が無くても失敗する。このリポジトリの
    # .gitconfig と同じ設定（使い捨ての写しだけに書く）にして、--ff-only の効果を確かめる
    g "$WORK" config pull.rebase true
    commit_file "$WORK" local
    push_commit remote
    before="$(state)"
    run_update
    expect_failure
    expect_same "HEAD と作業ツリーが変わらない" "$(state)" "$before"
    # 取得の失敗ではなく、分かれているために失敗したことを確かめる
    expect_same "追跡先の参照は更新される" "$(g "$WORK" rev-parse origin/master)" "$(head_of "$SEED")"
}

ud04() {
    local before
    e_header "UD-04: 手元だけにコミットがある"
    setup
    commit_file "$WORK" local
    before="$(state)"
    run_update
    expect_success
    expect_same "HEAD と作業ツリーが変わらない" "$(state)" "$before"
}

ud05() {
    local before
    e_header "UD-05: 追跡先の無いブランチにいる"
    setup
    g "$WORK" checkout -q --no-track -b no-upstream
    push_commit new
    before="$(state)"
    run_update
    expect_failure
    expect_same "HEAD と作業ツリーが変わらない" "$(state)" "$before"
}

ud06() {
    local before
    e_header "UD-06: submodule の元だけに、記録より新しいコミットがある"
    setup
    before="$(recorded "$WORK")"
    commit_file "$SUB" sub-2
    run_update
    expect_success
    expect_submodule "submodule を最新へ動かさない" "$before"
    expect_clean
}

ud07() {
    e_header "UD-07: 元のリポジトリで、submodule の記録が進んでいる"
    setup
    commit_file "$SUB" sub-2
    g "$SEED/$SUB_PATH" pull -q --ff-only origin master
    g "$SEED" add "$SUB_PATH"
    g "$SEED" commit -q -m "bump submodule"
    g "$SEED" push -q origin HEAD:refs/heads/master
    run_update
    expect_success
    expect_submodule "submodule が新しい記録へ進む" "$(head_of "$SUB")"
    expect_clean
}

ud08() {
    e_header "UD-08: submodule が初期化されていない"
    setup
    rm -rf "$WORK"
    isolated git clone -q "$ORIGIN" "$WORK" || exit 1
    if [ -e "$WORK/$SUB_PATH/.git" ]; then
        ng "前提が成り立たない: submodule が初期化されている"
    fi
    run_update
    expect_success
    expect_submodule "submodule を取得する" "$(head_of "$SUB")"
    expect_clean
}

ud09() {
    e_header "UD-09: Makefile に .NOTPARALLEL: がある"
    if grep -q '^\.NOTPARALLEL:[[:space:]]*$' "$DOTPATH/Makefile"; then
        ok ".NOTPARALLEL: がある"
    else
        ng ".NOTPARALLEL: が無い"
    fi
}

main() {
    e_header "make update のテスト"
    isolated git --version
    isolated make --version | sed -n 1p

    ud01
    ud02
    ud03
    ud04
    ud05
    ud06
    ud07
    ud08
    ud09

    if [ "$ERR" -eq 0 ]; then
        ok "すべての make update のテストが成功しました"
    else
        e_failure "一部の make update のテストが失敗しました"
    fi
}

main
cleanup_update_test
exit "$ERR"
