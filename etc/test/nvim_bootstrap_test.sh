#!/bin/bash

# nvim/lua/core/lazy.lua が、lazy.nvim を lazy-lock.json の版で取得することのテスト。
# ネットワークを使わない。取得元は、一時ディレクトリに作ったリポジトリに置き換える。
# HOME と XDG の変数は、すべて一時ディレクトリに向ける。
# nvim が無ければ、テスト自身の隔離の確認（NB-05、NB-09）のほかはスキップし、CI では失敗にする。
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

# 利用者の HOME と Git の設定から切り離す。Git の環境変数は、名前を列挙せずにすべて消す。
# 取得元の置き換えが効かなくても、ネットワークには接続させない
unset "${!GIT_@}" XDG_CONFIG_HOME
export HOME="$TEST_HOME/home"
mkdir "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file

# 参照先のリポジトリやインデックスを変える、Git の環境変数
REPO_VARS="GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES"

URL="https://github.com/folke/lazy.nvim.git"
RC=0
OUT=""
UPSTREAM=""     # 取得元のリポジトリ
PINNED=""       # 固定する版。main にも stable にも指されていない、途中のコミット
STABLE=""
BOX=""          # 1 つの場面で使う HOME
LAZY=""         # lazy.nvim が入る場所
LOCK=""
VICTIM=""       # 変えられてはならない、別のリポジトリ
EXTRA=()        # start が Neovim に足す環境変数
LUA_FILE="$DOTPATH/nvim/lua/core/lazy.lua"

# lazy.lua を読み込む側。Lua のエラーは、続く qall! で終了コード 0 になるので、ここで失敗に変える。
# 終わるときの環境変数を記録する。失敗のときのキー入力の待ちは省く
DRIVER="$TEST_HOME/driver.lua"
cat > "$DRIVER" <<'LUA'
local exit = os.exit
local function record()
  local lines = {}
  for name in vim.env.REPO_VARS:gmatch("%S+") do
    lines[#lines + 1] = name .. "=" .. (vim.env[name] or "")
  end
  vim.fn.writefile(lines, vim.env.HOME .. "/env")
end
os.exit = function(code)
  record()
  exit(code)
end
vim.fn.getchar = function()
  return 0
end
local ok, err = pcall(dofile, vim.env.LUA_FILE)
record()
if not ok then
  io.stderr:write("Lua error: " .. tostring(err) .. "\n")
  exit(3)
end
LUA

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
    mkdir -p "$BOX/config/nvim" "$BOX/bin" "$BOX/tmp"
    mkdir -m 0700 "$BOX/run"
    printf '[url "file://%s"]\n\tinsteadOf = %s\n' "$UPSTREAM" "$URL" > "$BOX/.gitconfig"
    # 呼ばれたことを記録してから、本物の git を実行する
    printf '#!/bin/bash\necho "$*" >> %q\nexec %q "$@"\n' "$BOX/git.log" "$(command -v git)" > "$BOX/bin/git"
    chmod 0755 "$BOX/bin/git"
}
lock() { printf '{\n  "a.nvim": { "branch": "main", "commit": "1" },\n  "lazy.nvim": %s\n}\n' "$1" > "$LOCK"; }
pin() { lock "{ \"branch\": \"main\", \"commit\": \"$1\" }"; }

# start: lazy.lua だけを読み込んで、Neovim を起動する
start() {
    rm -f "$BOX/loaded" "$BOX/git.log" "$BOX/env"
    RC=0
    OUT="$(env -u NVIM_APPNAME HOME="$BOX" PATH="$BOX/bin:$PATH" \
        XDG_CONFIG_HOME="$BOX/config" XDG_DATA_HOME="$BOX/data" XDG_STATE_HOME="$BOX/state" \
        XDG_CACHE_HOME="$BOX/cache" XDG_RUNTIME_DIR="$BOX/run" TMPDIR="$BOX/tmp" \
        DRIVER="$DRIVER" LUA_FILE="$LUA_FILE" REPO_VARS="$REPO_VARS" \
        ${EXTRA[@]+"${EXTRA[@]}"} \
        nvim --headless -u NONE -i NONE -c 'lua dofile(vim.env.DRIVER)' -c 'qall!' < /dev/null 2>&1)" || RC=$?
}
loaded() { [ "$(cat "$BOX/loaded" 2>/dev/null)" = "$1" ]; }
head_is() { [ "$(git -C "$LAZY" rev-parse HEAD 2>/dev/null)" = "$1" ]; }
# only NAMES: プラグインのディレクトリに、NAMES のほかに何も無い（隠しファイルを含む）
only() { [ "$(ls -A "$BOX/data/nvim/lazy" 2>/dev/null)" = "$1" ]; }

# new_victim: 取得元と同じコミットを持つ別のリポジトリを、ブランチ keep で作る
new_victim() {
    new_tmp_dir; VICTIM="$NEW_DIR/vic tim"
    git clone -q "$UPSTREAM" "$VICTIM" 2>/dev/null
    git -C "$VICTIM" checkout -q -b keep
    git -C "$VICTIM" tag -d stable > /dev/null
    echo keep > "$VICTIM/untracked"
    cp -R "$VICTIM" "$NEW_DIR/before"
}
# victim_unchanged: HEAD、作業ツリー、タグ、設定、インデックスを含めて、1 バイトも変わっていない
victim_unchanged() { diff -r "$VICTIM/../before" "$VICTIM" > /dev/null 2>&1; }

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

nb05() {
    local arg child
    e_header "NB-05: このテストは、呼び出し元の Git の環境と設定に左右されない"
    new_victim
    set -- prepare
    if has nvim; then set -- nb01 nb03 nb04; fi
    child=0
    # 失敗しても、記録はこの検査の結果にだけ残す
    OUT="$(TEST_SKIP_LOG="" GIT_DIR="$VICTIM/.git" GIT_WORK_TREE="$VICTIM" GIT_INDEX_FILE="$VICTIM/.git/index" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_DEFAULT_HASH=sha256 bash "$DOTPATH/etc/test/nvim_bootstrap_test.sh" "$@" 2>&1)" || child=$?
    for arg in "$@"; do
        check "別のリポジトリを指す環境でも成功する: $arg" [ "$child" -eq 0 ]
    done
    check "別のリポジトリを変えない" victim_unchanged
    # 効いていなくても外に出ないよう、つながらないプロキシを指定する
    RC=0
    OUT="$(https_proxy=http://127.0.0.1:9 git ls-remote "$URL" 2>&1)" || RC=$?
    check "取得元を置き換えなければ、https の取得は失敗する" [ "$RC" -ne 0 ]
    check "https を使わせない" contains "$OUT" "transport 'https' not allowed"
}

# hijacked NAME: 別のリポジトリなどを指す EXTRA で起動し、影響が無いことを確かめる
hijacked() {
    local name="$1" pair want=""
    start
    check "$name: 成功する" [ "$RC" -eq 0 ]
    check "$name: 固定した版が読み込まれる" loaded pinned
    check "$name: HEAD が、固定したコミットである" head_is "$PINNED"
    check "$name: 作業ツリーに変更が無い" [ -z "$(git -C "$LAZY" status --porcelain 2>&1)" ]
    check "$name: オブジェクトがそろっている" git -C "$LAZY" cat-file -e "$PINNED:lua/lazy/init.lua"
    check "$name: 取得の途中のものが残らない" only lazy.nvim
    check "$name: 別のリポジトリを変えない" victim_unchanged
    check "$name: 外にファイルを作らない" is_absent "$BOX/outside"
    for pair in "${EXTRA[@]}"; do
        grep -qxF "$pair" "$BOX/env" 2>/dev/null || want="$pair"
    done
    check "$name: Neovim の環境変数を元に戻す" [ -z "$want" ]
}

nb06() {
    e_header "NB-06: 別のリポジトリを指す環境変数があっても、lazy.nvim だけを取得する"
    local name
    for name in $REPO_VARS "GIT_DIR と GIT_WORK_TREE"; do
        new_victim; new_box; pin "$PINNED"
        case "$name" in
            GIT_DIR | GIT_COMMON_DIR) EXTRA=("$name=$VICTIM/.git") ;;
            GIT_WORK_TREE) EXTRA=("$name=$VICTIM") ;;
            GIT_INDEX_FILE | GIT_OBJECT_DIRECTORY) EXTRA=("$name=$BOX/outside") ;;
            GIT_ALTERNATE_OBJECT_DIRECTORIES) EXTRA=("$name=$VICTIM/.git/objects") ;;
            *) EXTRA=("GIT_DIR=$VICTIM/.git" "GIT_WORK_TREE=$VICTIM") ;;
        esac
        hijacked "$name"
    done

    new_victim; new_box
    EXTRA=("GIT_DIR=$VICTIM/.git" "GIT_WORK_TREE=$VICTIM")
    start
    check "固定が無いとき: stable が読み込まれる" loaded stable
    check "固定が無いとき: 別のリポジトリを変えない" victim_unchanged
    new_box; pin 0123456789012345678901234567890123456789
    start
    check "取り出しに失敗したとき: 終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "取り出しに失敗したとき: 何も残さない" only ""
    check "取り出しに失敗したとき: 別のリポジトリを変えない" victim_unchanged
    check "取り出しに失敗したとき: 環境変数を元に戻す" grep -qxF "GIT_DIR=$VICTIM/.git" "$BOX/env"
    EXTRA=()
}

nb07() {
    e_header "NB-07: プラグインのディレクトリを作れなければ、取得の失敗として終わる"
    new_box; pin "$PINNED"
    mkdir -p "$BOX/data/nvim"
    echo keep > "$BOX/data/nvim/lazy"
    start
    check "終了コード 1 で終わる" [ "$RC" -eq 1 ]
    check "メッセージを出す" contains "$OUT" "Failed to clone lazy.nvim"
    check "既にあるファイルを変えない" [ "$(cat "$BOX/data/nvim/lazy" 2>&1)" = keep ]
}

nb08() {
    e_header "NB-08: 想定外の Lua のエラーを、成功と数えない"
    new_box
    echo 'error("unexpected")' > "$BOX/broken.lua"
    LUA_FILE="$BOX/broken.lua"
    start
    LUA_FILE="$DOTPATH/nvim/lua/core/lazy.lua"
    check "終了コード 3 で終わる" [ "$RC" -eq 3 ]
    check "エラーを出す" contains "$OUT" "unexpected"
}

nb09() {
    e_header "NB-09: Neovim の一時ファイルを、テスト用のディレクトリの下に作らせる"
    local outer
    new_box
    # 渡された場所を記録するスタブ
    printf '#!/bin/bash\nprintf "%%s\\n" "$TMPDIR" "$XDG_RUNTIME_DIR" > "$HOME/dirs"\n' > "$BOX/bin/nvim"
    chmod 0755 "$BOX/bin/nvim"
    start
    check "TMPDIR と XDG_RUNTIME_DIR が、BOX の下を指す" [ "$(cat "$BOX/dirs" 2>&1)" = "$BOX/tmp
$BOX/run" ]
    check "TMPDIR がある" [ -d "$BOX/tmp" ]
    check "XDG_RUNTIME_DIR は、本人だけが使える" [ -n "$(find "$BOX/run" -prune -type d -perm 0700 2>/dev/null)" ]
    has nvim || return 0
    # 本物の Neovim が、呼び出し元の一時ディレクトリに何も残さない
    new_box; pin "$PINNED"
    new_tmp_dir; outer="$NEW_DIR"
    OUT="$(export TMPDIR="$outer"; unset XDG_RUNTIME_DIR; start; echo "$OUT"; exit "$RC")" || ng "Neovim の起動に失敗しました"
    check "呼び出し元の TMPDIR に、何も残さない" [ -z "$(ls -A "$outer")" ]
}

main() {
    local name
    test_require git "nvim_bootstrap_test.sh 全体" || return 0
    make_upstream
    # prepare: 準備だけをする（NB-05 が、別のリポジトリを変えないことの確認に使う）
    [ "${1:-}" != prepare ] || return 0
    if ! has nvim; then
        nb05
        nb09
    fi
    test_require nvim "NB-01 〜 04、NB-06 〜 08: lazy.lua の実行" || return 0
    [ "$#" -gt 0 ] || set -- nb01 nb02 nb03 nb04 nb05 nb06 nb07 nb08 nb09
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
