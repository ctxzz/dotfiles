#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/link.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR
#
# -- END

# README.md の「~/.claude の移行」に載せたスクリプトのテスト
# （docs/design/03a-deploy-targets.md 5.3 節、受け入れ条件 7）。
# README から取り出したものをそのまま、一時 HOME と fixture に対して実行する。

# 実 HOME に触れない。削除の対象は、あとから変わらない専用の変数で持つ。
TEST_HOME="$(mktemp -d)" || exit 1
readonly TEST_HOME
export HOME="$TEST_HOME"

cleanup_migration_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_migration_test EXIT

SCRIPT="$TEST_HOME/migrate.sh"
MIG_SHELL=""
MIG_BIN=""
MIG_HOME=""
MIG_REPO=""
OUT=""
RC=0

ok() {
    e_success "$1"
}

ng() {
    e_failure "$1"
    printf '%s\n' "$OUT" | e_indent
    ERR=1
}

# check DESCRIPTION CMD...: CMD が成功すれば合格
check() {
    local desc="$1"; shift
    if "$@"; then
        ok "$desc"
    else
        ng "$desc: 満たされていない"
    fi
}

is_real_dir() { [ -d "$1" ] && [ ! -L "$1" ]; }
is_absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
links_to() { [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ]; }
has_mode_700() { [ -n "$(find "$1" -prune -perm 700)" ]; }

# README に書いた 1 つのブロック（bash の起動からヒアドキュメントの終わりまで）を取り出す
extract_script() {
    awk '/^BASH_ENV= bash --noprofile --norc <</ { on = 1 }
        on { print }
        on && /^BASH$/ { exit }' "$DOTPATH/README.md" > "$SCRIPT"
}

# setup_migration [HOME_NAME]: 移行が必要な状態の HOME を作る
# （~/.claude が ~/.dotfiles/.claude を指し、そこに Claude Code の状態がある）
setup_migration() {
    new_tmp_dir
    MIG_BIN="$NEW_DIR/bin"
    MIG_HOME="$NEW_DIR/${1:-home}"
    MIG_REPO="$MIG_HOME/.dotfiles"
    mkdir "$MIG_BIN" "$MIG_HOME" || exit 1
    # スクリプトの中の bash を、テスト対象の bash にする
    ln -s "$MIG_SHELL" "$MIG_BIN/bash"
    make_fixture "$MIG_REPO" || { ng "fixture を作れません"; exit 1; }
    mkdir -p "$MIG_REPO/.claude/projects/a"
    echo "history" > "$MIG_REPO/.claude/history.jsonl"
    echo "hidden" > "$MIG_REPO/.claude/.credentials"
    echo "log" > "$MIG_REPO/.claude/projects/a/log"
    ln -s projects/a "$MIG_REPO/.claude/latest"
    ln -s "$MIG_REPO/.claude" "$MIG_HOME/.claude"
}

run_migration() {
    RC=0
    OUT="$(env -i HOME="$MIG_HOME" PATH="$MIG_BIN:$PATH" "$MIG_SHELL" "$SCRIPT" 2>&1)" || RC=$?
}

# has_state DIR: Claude Code の状態に見立てたものがすべて DIR にあるか
has_state() {
    is_real_dir "$1" \
        && [ "$(cat "$1/history.jsonl")" = "history" ] \
        && [ "$(cat "$1/.credentials")" = "hidden" ] \
        && [ "$(cat "$1/projects/a/log")" = "log" ] \
        && links_to "$1/latest" "projects/a"
}

# snapshot: HOME 全体の一覧と、移行に関係するリンクの値
snapshot() {
    list_tree "$MIG_HOME"
    readlink "$MIG_HOME/.claude"
    readlink "$MIG_REPO/.claude"
    find "$MIG_REPO/.claude/" -type f -exec cksum {} + 2>/dev/null
    return 0
}

test_success() {
    local name="$1" backup
    e_header "正常系: HOME の名前は「${name}」"
    setup_migration "$name"
    run_migration
    check "終了コード 0" [ "$RC" -eq 0 ]
    check "完了のメッセージが出る" contains "$OUT" "移行完了: ~/.claude"
    check "~/.claude に状態がすべてある" has_state "$MIG_HOME/.claude"
    check "リポジトリの .claude が無い" is_absent "$MIG_REPO/.claude"
    backup="$(find "$MIG_HOME" -maxdepth 1 -name 'claude-home-backup.*')"
    check "バックアップに状態がすべてある" has_state "$backup/claude"
    check "バックアップの親ディレクトリの権限が 700" has_mode_700 "$backup"
    check "バックアップのパスが表示される" contains "$OUT" "バックアップ作成完了: $backup/claude"
    check "移行後は uninstall の保護に当たらない" uninstall_guard "$MIG_HOME" "$MIG_REPO"
}

test_deploy_after() {
    e_header "移行後の make deploy"
    setup_migration
    run_migration
    check "移行の終了コード 0" [ "$RC" -eq 0 ]
    RC=0
    OUT="$(run_make "$MIG_REPO" "$MIG_HOME" deploy 2>&1)" || RC=$?
    check "deploy の終了コード 0" [ "$RC" -eq 0 ]
    check "~/.claude に状態が残っている" has_state "$MIG_HOME/.claude"
    check "項目ごとのリンクが張られる" links_to "$MIG_HOME/.claude/settings.json" "$MIG_REPO/claude/settings.json"
}

# prepare_abort CASE: 途中で止まるべき状態を作る
prepare_abort() {
    local other="$MIG_HOME/other"
    case "$1" in
        old-makefile)
            grep -v 'list-not-deployed\|NOT_DEPLOYED' "$DOTPATH/Makefile" > "$MIG_REPO/Makefile" ;;
        links-claude)
            sed 's/^DOTFILES := /&.claude /' "$DOTPATH/Makefile" > "$MIG_REPO/Makefile" ;;
        not-link)
            rm "$MIG_HOME/.claude"
            mkdir "$MIG_HOME/.claude"
            echo "new" > "$MIG_HOME/.claude/history.jsonl" ;;
        src-link)
            mv "$MIG_REPO/.claude" "$other"
            ln -s "$other" "$MIG_REPO/.claude" ;;
        src-empty)
            mv "$MIG_REPO/.claude" "$other"
            mkdir "$MIG_REPO/.claude" ;;
        elsewhere)
            mkdir "$other"
            rm "$MIG_HOME/.claude"
            ln -s "$other" "$MIG_HOME/.claude" ;;
        broken)
            rm "$MIG_HOME/.claude"
            ln -s "$MIG_HOME/none" "$MIG_HOME/.claude" ;;
    esac
}

test_aborts() {
    e_header "中止の経路: 何も変更しない"
    local name message before
    while IFS='|' read -r name message; do
        setup_migration
        prepare_abort "$name"
        before="$(snapshot)"
        run_migration
        if [ "$RC" -eq 1 ] && contains "$OUT" "中止: " && contains "$OUT" "$message" \
            && contains "$OUT" "ここまでに変更したもの: なし" && [ "$before" = "$(snapshot)" ]; then
            ok "$name: $message"
        else
            ng "$name: 期待どおりに止まらない（終了コード ${RC}）"
            diff <(printf '%s\n' "$before") <(snapshot) | e_indent
        fi
    done <<'CASES'
old-makefile|Makefile が旧版です
links-claude|~/.claude をリンク対象にしています
not-link|~/.claude はリンクではありません
src-link|実ディレクトリではありません
src-empty|移行するものがありません
elsewhere|想定外の場所を指しています
broken|リンク先を確認できません
CASES
}

# set_failing CMD: スクリプトから呼ばれる CMD を必ず失敗させる
set_failing() {
    printf '#!/bin/bash\nexit 1\n' > "$MIG_BIN/$1"
    chmod +x "$MIG_BIN/$1"
}

test_failures() {
    e_header "途中の失敗: 状態を失わない"
    setup_migration
    set_failing cp
    run_migration
    check "コピーの失敗で終了コード 1" [ "$RC" -eq 1 ]
    check "コピーの失敗と表示される" contains "$OUT" "バックアップのコピーに失敗しました"
    check "~/.claude のリンクが変わらない" links_to "$MIG_HOME/.claude" "$MIG_REPO/.claude"
    check "移行元の状態が残っている" has_state "$MIG_REPO/.claude"

    setup_migration
    set_failing mv
    run_migration
    check "移動の失敗で終了コード 1" [ "$RC" -eq 1 ]
    check "リンクを削除済みと表示される" contains "$OUT" "~/.claude のリンクの削除"
    check "移行元の状態が残っている" has_state "$MIG_REPO/.claude"
}

main() {
    local sh ver done_vers=" "
    extract_script
    if [ "$(tail -n 1 "$SCRIPT")" != "BASH" ]; then
        ng "README.md から移行スクリプトを取り出せない"
        exit 1
    fi
    # テストを実行している bash と、/bin/bash（macOS では 3.2）の両方で確かめる
    for sh in "$BASH" /bin/bash; do
        [ -x "$sh" ] || continue
        ver="$("$sh" -c "echo \"\$BASH_VERSION\"")"
        case "$done_vers" in *" $ver "*) continue ;; esac
        done_vers="$done_vers$ver "
        MIG_SHELL="$sh"
        e_header "移行スクリプトを実行する bash: $sh $ver"
        test_success "home"
        test_success "home dir"
        test_deploy_after
        test_aborts
        test_failures
    done

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての移行テストが成功しました"
    else
        e_failure "一部の移行テストが失敗しました"
    fi
}

main
exit "$ERR"
