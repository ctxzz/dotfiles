#!/bin/bash

# nvim/lua/core/lazy.lua が、lazy.nvim を lazy-lock.json の版で取得することのテスト。
# ネットワークを使わない。取得元は、一時ディレクトリに作ったリポジトリに置き換える。
# HOME と XDG の変数は、すべて一時ディレクトリに向ける。nvim が無ければスキップする。
#
# 関数の多くは、check の引数として呼ばれる。ShellCheck には呼び出しが見えない
# shellcheck disable=SC2329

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

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
cleanup_bootstrap_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_bootstrap_test EXIT

URL="https://github.com/folke/lazy.nvim.git"
RC=0
OUT=""
UPSTREAM=""     # 取得元のリポジトリ
PINNED=""       # 固定する版。main にも stable にも指されていない、途中のコミット
STABLE=""
BOX=""          # 1 つの場面で使う HOME
LAZY=""         # lazy.nvim が入る場所
LOCK=""

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }
check() {
    local name="$1"; shift
    if "$@"; then ok "$name"; else ng "$name"; printf '%s\n' "$OUT" | e_indent; fi
}
not() { ! "$@"; }

up() { git -C "$UPSTREAM" -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false -c tag.gpgSign=false "$@"; }
# release NAME: 読み込まれたら NAME を記録する lazy.nvim を、コミットする
release() {
    echo "return { setup = function() vim.fn.writefile({ \"$1\" }, vim.env.HOME .. \"/loaded\") end }" \
        > "$UPSTREAM/lua/lazy/init.lua"
    up add -A
    up commit -q -m "$1"
}
make_upstream() {
    new_tmp_dir; UPSTREAM="$NEW_DIR/up stream"
    mkdir -p "$UPSTREAM/lua/lazy"
    git init -q "$UPSTREAM"
    up symbolic-ref HEAD refs/heads/main
    # GitHub と同じく、--filter と、コミットやファイルを指定した取得を許す
    up config uploadpack.allowFilter true
    up config uploadpack.allowAnySHA1InWant true
    release pinned; PINNED="$(up rev-parse HEAD)"
    release stable; STABLE="$(up rev-parse HEAD)"
    up tag stable
    release main
}

new_box() {
    new_tmp_dir; BOX="$NEW_DIR"
    LAZY="$BOX/data/nvim/lazy/lazy.nvim"; LOCK="$BOX/config/nvim/lazy-lock.json"
    mkdir -p "$BOX/config/nvim" "$BOX/bin"
    printf '[url "file://%s"]\n\tinsteadOf = %s\n' "$UPSTREAM" "$URL" > "$BOX/.gitconfig"
    # 呼ばれたことを記録してから、本物の git を実行する
    printf '#!/bin/bash\necho "$*" >> %q\nexec %q "$@"\n' "$BOX/git.log" "$(command -v git)" > "$BOX/bin/git"
    chmod 0755 "$BOX/bin/git"
}
lock() { printf '{\n  "a.nvim": { "branch": "main", "commit": "1" },\n  "lazy.nvim": %s\n}\n' "$1" > "$LOCK"; }
pin() { lock "{ \"branch\": \"main\", \"commit\": \"$1\" }"; }

# start: lazy.lua だけを読み込んで、Neovim を起動する。失敗のときのキー入力の待ちは省く
start() {
    rm -f "$BOX/loaded" "$BOX/git.log"
    RC=0
    OUT="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u NVIM_APPNAME HOME="$BOX" PATH="$BOX/bin:$PATH" \
        XDG_CONFIG_HOME="$BOX/config" XDG_DATA_HOME="$BOX/data" XDG_STATE_HOME="$BOX/state" \
        XDG_CACHE_HOME="$BOX/cache" GIT_CONFIG_NOSYSTEM=1 LAZY_LUA="$DOTPATH/nvim/lua/core/lazy.lua" \
        nvim --headless -u NONE -i NONE --cmd 'lua vim.fn.getchar = function() return 0 end' \
        -c 'lua dofile(vim.env.LAZY_LUA)' -c 'qall!' < /dev/null 2>&1)" || RC=$?
}
loaded() { [ "$(cat "$BOX/loaded" 2>/dev/null)" = "$1" ]; }
head_is() { [ "$(git -C "$LAZY" rev-parse HEAD 2>/dev/null)" = "$1" ]; }
# only NAMES: プラグインのディレクトリに、NAMES のほかに何も無い（隠しファイルを含む）
only() { [ "$(ls -A "$BOX/data/nvim/lazy" 2>/dev/null)" = "$1" ]; }

nb01() {
    e_header "NB-01: lazy-lock.json の版を取得する"
    new_box
    pin "$PINNED"
    cp "$LOCK" "$BOX/before"
    start
    check "成功する" [ "$RC" -eq 0 ]
    check "固定した版が読み込まれる" loaded pinned
    check "HEAD が、固定したコミットである" head_is "$PINNED"
    check "作業ツリーに変更が無い" [ -z "$(git -C "$LAZY" status --porcelain 2>&1)" ]
    # lazy.nvim は、ブランチに居なければ origin/HEAD を見て、lockfile の branch を書く
    check "特定のブランチに居ない" [ "$(git -C "$LAZY" rev-parse --abbrev-ref HEAD 2>&1)" = HEAD ]
    check "既定のブランチが main と分かる" [ "$(git -C "$LAZY" symbolic-ref refs/remotes/origin/HEAD 2>&1)" = refs/remotes/origin/main ]
    check "取得元は、lazy.nvim が期待する URL である" [ "$(git -C "$LAZY" config remote.origin.url 2>&1)" = "$URL" ]
    check "取得の途中のものが残らない" only lazy.nvim
    check "lazy-lock.json を書き換えない" cmp -s "$LOCK" "$BOX/before"
}

nb02() {
    e_header "NB-02: 固定した版が分からなければ、stable を取得する"
    local value
    new_box
    start
    check "lazy-lock.json が無い" loaded stable
    check "HEAD が stable である" head_is "$STABLE"
    check "成功する" [ "$RC" -eq 0 ]
    check "取得の途中のものが残らない" only lazy.nvim
    new_box; mkdir "$LOCK"; start
    check "lazy-lock.json を読めない（ディレクトリ）" loaded stable
    for value in "" "{" "null" "[]" '"text"' '{ "other.nvim": { "commit": "1" } }'; do
        new_box; printf '%s' "$value" > "$LOCK"; start
        check "lazy-lock.json の内容が [$value]" loaded stable
        check "エラーにしない [$value]" [ "$RC" -eq 0 ]
    done
    for value in null '"text"' '{}' '{ "commit": null }' '{ "commit": 1 }' '{ "commit": {} }' \
        "{ \"commit\": \"${PINNED%?}\" }" "{ \"commit\": \"${PINNED}0\" }" "{ \"commit\": \"${PINNED%?}g\" }" \
        "{ \"commit\": \"${PINNED}\\n\" }" '{ "commit": "main" }' '{ "commit": "--upload-pack=touch-0123456789012345678" }'; do
        new_box; lock "$value"; start
        check "lazy.nvim の行が $value" loaded stable
        check "エラーにしない: $value" [ "$RC" -eq 0 ]
    done
}

nb03() {
    e_header "NB-03: 固定した版を取り出せなければ、何も残さずに終わる"
    new_box
    mkdir -p "$BOX/data/nvim/lazy/other.nvim"
    pin 0123456789012345678901234567890123456789
    start
    check "終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "メッセージを出す" contains "$OUT" "Failed to clone lazy.nvim"
    check "lazy.nvim を読み込まない" is_absent "$BOX/loaded"
    check "取得したものを残さず、ほかのプラグインは消さない" only other.nvim
    start
    check "次の起動でも、別の版を使わずに失敗する" [ "$RC" -eq 1 ]
    check "次の起動でも、lazy.nvim を読み込まない" is_absent "$BOX/loaded"
    pin "$PINNED"
    start
    check "固定が正しくなれば、取得できる" loaded pinned

    e_header "NB-03: 取得に失敗したとき"
    new_box
    pin "$PINNED"
    printf '[url "file://%s/none"]\n\tinsteadOf = %s\n' "$BOX" "$URL" > "$BOX/.gitconfig"
    start
    check "固定した版: 終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "固定した版: 何も残さない" only ""
    rm "$LOCK"
    start
    check "stable: 終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "stable: 何も残さない" only ""
    check "メッセージを出す" contains "$OUT" "Failed to clone lazy.nvim"
}

nb04() {
    e_header "NB-04: lazy.nvim が既にあれば、取得しない"
    new_box
    pin "$PINNED"
    mkdir -p "$LAZY/lua/lazy"
    echo 'return { setup = function() vim.fn.writefile({ "existing" }, vim.env.HOME .. "/loaded") end }' > "$LAZY/lua/lazy/init.lua"
    start
    check "成功する" [ "$RC" -eq 0 ]
    check "既にあるものが読み込まれる" loaded existing
    check "git を呼ばない" is_absent "$BOX/git.log"
}

main() {
    local name
    test_require git "nvim_bootstrap_test.sh 全体" || return 0
    if ! has nvim; then
        test_skip "nvim_bootstrap_test.sh 全体" "nvim がありません"
        return 0
    fi
    make_upstream
    [ "$#" -gt 0 ] || set -- nb01 nb02 nb03 nb04
    for name in "$@"; do
        "$name"
    done
    if [ "$ERR" -eq 0 ]; then
        e_success "すべての lazy.nvim の取得のテストが成功しました"
    else
        e_failure "一部の lazy.nvim の取得のテストが失敗しました"
    fi
}

main "$@"
cleanup_bootstrap_test
exit "$ERR"
