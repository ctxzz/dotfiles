#!/bin/bash

# etc/test/integration/snapshot.py（状態の一覧の作成と比較）のテスト。
# 一時ディレクトリの中だけで行う。dpkg-query はスタブに替えるので、どの OS でも実行できる。
# 設計: docs/design/03c-integration-tests.md 3.5、3.6 節
#
# 関数の多くは、check の引数として呼ばれる。detects に渡す操作は、あとで展開するために展開せずに書く。
# どちらも ShellCheck には見えない
# shellcheck disable=SC2016,SC2329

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

SNAPSHOT="$DOTPATH/etc/test/integration/snapshot.py"

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
cleanup_snapshot_test() {
    unlock_dir
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_snapshot_test EXIT

NL=$'\n'
RC=0
OUT=""
BOX=""      # 1 つの場面で使うディレクトリ。中に home、out、bin を置く
H=""        # 一覧の対象にする HOME。リポジトリは $H/.dotfiles

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }
check() {
    local name="$1"; shift
    if "$@"; then ok "$name"; else ng "$name"; printf '%s\n' "$OUT" | e_indent; fi
}
not() { ! "$@"; }

# new_box: 一覧の対象を新しく作る
new_box() {
    new_tmp_dir; BOX="$NEW_DIR"; H="$BOX/ho me"
    mkdir -p "$H/.config/app" "$H/.cache/mise" "$H/.cache/mise-backup" "$H/.dotfiles/nvim" "$BOX/out" "$BOX/bin" "$BOX/etc"
    echo one > "$H/.config/app/conf"
    # 権限の変化を確かめるので、利用者の umask に左右されないようにする
    chmod 0644 "$H/.config/app/conf"
    chmod 0755 "$H/.config/app"
    echo cache > "$H/.cache/mise/data"
    echo backup > "$H/.cache/mise-backup/data"
    echo lock > "$H/.dotfiles/nvim/lazy-lock.json"
    ln -s .config/app/conf "$H/link"
    echo list > "$BOX/etc/list"
    printf 'zsh:amd64\t5.9-6\tinstall ok installed\ntmux:amd64\t3.4\tinstall ok installed\n' > "$BOX/packages"
    printf '#!/bin/bash\ncat "${0%%/*}/../packages"\n[ ! -f "$0.fail" ] || exit 2\n' > "$BOX/bin/dpkg-query"
    chmod 0755 "$BOX/bin/dpkg-query"
    : > "$BOX/exclude"
}

# snap NAME: 一覧を $BOX/out/NAME に作り、結果を RC と OUT に入れる
snap() {
    RC=0
    OUT="$(PATH="$BOX/bin:$PATH" python3 -I "$SNAPSHOT" create --home "$H" --repo "$H/.dotfiles" \
        --file "$BOX/etc/list" --file "$BOX/etc/none" --output "$BOX/out/$1" 2>&1)" || RC=$?
}
# compare [ARGS...]: a と b を比べる
compare() {
    RC=0
    OUT="$(python3 -I "$SNAPSHOT" compare --exclude "$BOX/exclude" ${1+"$@"} "$BOX/out/a" "$BOX/out/b" 2>&1)" || RC=$?
}

# detects NAME EXPECTED CMD...: 一覧 a のあとに CMD を実行し、差として EXPECTED が出ることを確かめる
detects() {
    local name="$1" expected="$2"; shift 2
    new_box
    snap a
    check "$name: 1 つ目の一覧を作れる" [ "$RC" -eq 0 ]
    "$@"
    snap b
    check "$name: 2 つ目の一覧を作れる" [ "$RC" -eq 0 ]
    compare
    check "$name: 差があると判定する" [ "$RC" -eq 1 ]
    check "$name: 差の内容が出る（${expected}）" contains "$OUT" "$expected"
    check "$name: 差は 1 件だけ" contains "$OUT" "差: 1 件"
}

# create_fails NAME REASON: 一覧の作成が失敗し、理由が出て、一覧のファイルが残らない
create_fails() {
    echo stale > "$BOX/out/b"
    snap b
    check "$1: 一覧の作成が失敗する" [ "$RC" -eq 2 ]
    check "$1: 理由が出る" contains "$OUT" "$2"
    check "$1: 前の一覧も、途中の一覧も残らない" [ -z "$(ls -A "$BOX/out")" ]
}

# --- 差の検出 -------------------------------------------------------------------

same() {
    e_header "同じ状態なら、差が無い"
    new_box
    snap a
    check "一覧を作れる" [ "$RC" -eq 0 ]
    touch -t 200001010000 "$H/.config/app/conf"
    rm "$H/link"; ln -s .config/app/conf "$H/link"
    snap b
    compare
    check "更新時刻と、同じリンクの作り直しは、差にしない" [ "$RC" -eq 0 ]
    check "比べた件数が出る" contains "$OUT" "差はありません"
}

to_dir() { rm "$H/.config/app/conf"; mkdir "$H/.config/app/conf"; }
to_link() { rm "$H/link"; ln -s "$1" "$H/link"; }
pkg() { printf 'zsh:amd64\t%s\t%s\ntmux:amd64\t3.4\tinstall ok installed\n' "$1" "$2" > "$BOX/packages"; }
write() { echo "$2" > "$1"; }

changes() {
    e_header "変化を、種類ごとに検出する"
    detects "追加" "追加 ~/.config/app/new" eval 'write "$H/.config/app/new" x'
    detects "削除" "削除 ~/.config/app/conf" eval 'rm "$H/.config/app/conf"'
    detects "内容（同じ大きさ）" "変更 ~/.config/app/conf: 内容" eval 'write "$H/.config/app/conf" two'
    check "内容（同じ大きさ）: 大きさは変わったと言わない" not contains "$OUT" "大きさ"
    check "内容（同じ大きさ）: ファイルの内容を出さない" not contains "$OUT" "two"
    detects "大きさ" "大きさ 4 -> 7" eval 'write "$H/.config/app/conf" longer'
    detects "権限" "変更 ~/.config/app/conf: 権限 0644 -> 0600" eval 'chmod 0600 "$H/.config/app/conf"'
    detects "ディレクトリの権限" "変更 ~/.config/app: 権限" eval 'chmod 0700 "$H/.config/app"'
    detects "HOME の権限" "変更 ~: 権限" eval 'chmod 0711 "$H"'
    detects "リンク先" "変更 ~/link: リンク先" to_link .config/app/other
    detects "種類" "種類 file -> dir" to_dir
    detects "パッケージの版" "変更 パッケージ zsh:amd64: 版 5.9-6 -> 5.9-7" pkg 5.9-7 "install ok installed"
    detects "パッケージの状態" "変更 パッケージ zsh:amd64: 状態" pkg 5.9-6 "deinstall ok config-files"
}

# HOME の外のファイルは、BOX が決まってから名前が分かるので、個別に確かめる
system_files() {
    e_header "HOME の外のファイルの変化を検出する"
    new_box
    snap a
    echo new > "$BOX/etc/none"
    echo tsil > "$BOX/etc/list"
    snap b
    compare
    check "差があると判定する" [ "$RC" -eq 1 ]
    check "内容の変化が出る" contains "$OUT" "変更 $BOX/etc/list: 内容"
    check "無かったファイルが作られたことが出る" contains "$OUT" "変更 $BOX/etc/none: 種類 absent -> file"
}

owner() {
    e_header "所有者の変化を検出する"
    if [ "$(id -u)" -ne 0 ]; then
        test_skip "所有者の変化の検出" "root でないため、所有者を変えられません"
        return 0
    fi
    detects "UID" "変更 ~/.config/app/conf: UID $(id -u) -> 12345" eval 'chown 12345 "$H/.config/app/conf"'
    detects "GID" "変更 ~/link: GID $(id -g) -> 12345" eval 'chgrp -h 12345 "$H/link"'
}

repository() {
    e_header "リポジトリの部分だけを比べる"
    new_box
    snap a
    echo changed > "$H/.config/app/conf"
    snap b
    compare --only repo
    check "HOME の変化は対象にしない" [ "$RC" -eq 0 ]
    echo kcol > "$H/.dotfiles/nvim/lazy-lock.json"
    snap b
    compare --only repo
    check "リポジトリの変化を検出する" [ "$RC" -eq 1 ]
    check "リポジトリのパスだと分かる" contains "$OUT" "変更 リポジトリ/nvim/lazy-lock.json: 内容"
    check "HOME の変化は出ない" not contains "$OUT" "conf"
    compare
    check "全体の比較では、両方の変化が出る" contains "$OUT" "差: 2 件"
}

nested() {
    e_header "追加されたディレクトリの中身は、件数にまとめる"
    new_box
    snap a
    mkdir -p "$H/.config/new/deep"
    : > "$H/.config/new/x"
    : > "$H/.config/new/deep/y"
    snap b
    compare
    check "総数は、中身も数える" contains "$OUT" "差: 4 件"
    check "1 行にまとめる" contains "$OUT" "追加 ~/.config/new（dir、中に 3 件）"
    check "中身を並べない" not contains "$OUT" "deep"
}

names() {
    e_header "空白、改行、日本語、UTF-8 でない名前を扱える"
    new_box
    snap a
    : > "$H/sp ace"
    : > "$H/new${NL}line"
    : > "$H/日本語"
    snap b
    check "一覧を作れる" [ "$RC" -eq 0 ]
    compare
    check "3 件とも検出する" contains "$OUT" "差: 3 件"
    check "空白を含む名前が出る" contains "$OUT" "追加 ~/sp ace（"
    check "改行を含む名前が、1 行で出る" contains "$OUT" "追加 ~/new\\nline（"
    check "日本語の名前が出る" contains "$OUT" "追加 ~/日本語（"
    # macOS のファイルシステムは、UTF-8 でない名前を作れない
    if ! { : > "$H/"$'\xff'; } 2>/dev/null; then
        test_skip "UTF-8 でない名前" "このファイルシステムでは作れません"
        return 0
    fi
    snap b
    compare
    check "UTF-8 でない名前が出る" contains "$OUT" '追加 ~/\xff（'
}

special() {
    e_header "FIFO を開かず、リンクをたどらない"
    new_box
    mkfifo "$H/fifo"
    ln -s / "$H/root"
    ln -s nowhere "$H/dangling"
    snap a
    check "一覧を作れる（FIFO で止まらない）" [ "$RC" -eq 0 ]
    rm "$H/fifo"; : > "$H/fifo"
    snap b
    compare
    check "種類の変化として検出する" contains "$OUT" "変更 ~/fifo: 種類 fifo -> file"
    check "差は 1 件だけ" contains "$OUT" "差: 1 件"
}

# --- 失敗を成功にしない -----------------------------------------------------------

failures() {
    e_header "dpkg-query の失敗で、一覧の作成が失敗する"
    new_box
    : > "$BOX/bin/dpkg-query.fail"
    create_fails "途中まで出力して失敗" "dpkg-query が失敗しました"
    rm "$BOX/bin/dpkg-query.fail"
    : > "$BOX/packages"
    create_fails "出力が空" "dpkg-query の出力が空"
    echo 'broken line' > "$BOX/packages"
    create_fails "読めない行" "dpkg-query の出力を読めません"
    printf 'zsh:amd64\t1\tinstall ok installed\nzsh:amd64\t2\tinstall ok installed\n' > "$BOX/packages"
    create_fails "同じ名前が 2 度出る" "dpkg-query"

    e_header "場所の誤りで、一覧の作成が失敗する"
    new_box
    mv "$H/.dotfiles" "$BOX/elsewhere"
    create_fails "リポジトリが無い" ".dotfiles"
    ln -s "$BOX/elsewhere" "$H/.dotfiles"
    create_fails "リポジトリがリンク" "ディレクトリではありません"
    new_box
    echo keep > "$H/snapshot"
    RC=0
    OUT="$(PATH="$BOX/bin:$PATH" python3 -I "$SNAPSHOT" create --home "$H" --repo "$H/.dotfiles" \
        --file "$BOX/etc/list" --output "$H/snapshot" 2>&1)" || RC=$?
    check "HOME の中には、一覧を保存しない" [ "$RC" -eq 2 ]
    check "HOME の中のファイルを、書き換えも削除もしない" has_content "$H/snapshot" keep

    e_header "読めないもので、一覧の作成が失敗する"
    if [ "$(id -u)" -eq 0 ]; then
        unreadable_as_root
        return 0
    fi
    new_box
    chmod 0000 "$H/.config/app/conf"
    create_fails "読めないファイル" "~/.config/app/conf"
    chmod 0644 "$H/.config/app/conf"
    lock_dir 0000 "$H/.config/app"
    create_fails "列挙できないディレクトリ" "~/.config/app"
    unlock_dir
}

# root はどのファイルも読めるので、Python の関数を失敗するものに替えて確かめる
unreadable_as_root() {
    local kind
    for kind in open scandir; do
        new_box
        cat > "$BOX/fail.py" <<'END'
import errno, os, runpy, sys
kind, script = sys.argv[1:3]
sys.argv = sys.argv[2:]
real = getattr(os, kind)
def fail(path, *args, **kwargs):
    if os.fsdecode(path).endswith("/app/conf" if kind == "open" else "/app"):
        raise PermissionError(errno.EACCES, "Permission denied", path)
    return real(path, *args, **kwargs)
setattr(os, kind, fail)
runpy.run_path(script, run_name="__main__")
END
        RC=0
        OUT="$(PATH="$BOX/bin:$PATH" python3 -I "$BOX/fail.py" "$kind" "$SNAPSHOT" create --home "$H" \
            --repo "$H/.dotfiles" --file "$BOX/etc/list" --output "$BOX/out/b" 2>&1)" || RC=$?
        check "$kind の失敗: 一覧の作成が失敗する" [ "$RC" -eq 2 ]
        check "$kind の失敗: 理由が出る" contains "$OUT" "~/.config/app"
        check "$kind の失敗: 一覧が残らない" [ -z "$(ls -A "$BOX/out")" ]
    done
}

# broken NAME PY: 一覧 b の JSON を Python の式で壊し、比較が 2 で終わることを確かめる
broken() {
    snap a; snap b
    python3 -I -c 'import json, sys
p = sys.argv[1]
d = json.load(open(p))
exec(sys.argv[2])
json.dump(d, open(p, "w"))' "$BOX/out/b" "$2"
    [ "${3:-}" != both ] || cp "$BOX/out/b" "$BOX/out/a"
    compare
    check "$1: 差が無いことにしない" [ "$RC" -eq 2 ]
}

incomplete() {
    e_header "不完全な一覧や、空の一覧どうしを、差が無いことにしない"
    new_box
    snap a
    compare
    check "片方が無い" [ "$RC" -eq 2 ]
    : > "$BOX/out/a"; : > "$BOX/out/b"
    compare
    check "0 バイトのファイルどうし" [ "$RC" -eq 2 ]
    echo '{}' > "$BOX/out/a"; echo '{}' > "$BOX/out/b"
    compare
    check "空の JSON どうし" [ "$RC" -eq 2 ]
    broken "HOME が空の一覧どうし" 'd["home"] = {}' both
    broken "HOME の中に何も無い一覧どうし" 'd["home"] = {".": d["home"]["."]}' both
    broken "リポジトリの中に何も無い一覧どうし" 'd["repo"] = {".": d["repo"]["."]}' both
    broken "パッケージが空の一覧どうし" 'd["packages"] = {}' both
    broken "HOME の外のファイルが空の一覧どうし" 'd["files"] = {}' both
    broken "部分が欠けた一覧" 'del d["packages"]'
    broken "形式の版が違う一覧" 'd["format"] = "other"'
    snap a; snap b
    head -c 200 "$BOX/out/a" > "$BOX/out/b"
    compare
    check "途中で切れた一覧" [ "$RC" -eq 2 ]
}

# --- 除くもの -------------------------------------------------------------------

exclusion() {
    e_header "除くものは、完全一致か、ディレクトリの単位で効く"
    new_box
    snap a
    echo x > "$H/.cache/mise/data"
    : > "$H/.cache/mise/more"
    echo x > "$H/.cache/mise-backup/data"
    snap b
    compare
    check "0 バイトの exclude.txt では、何も除かない" contains "$OUT" "差: 3 件"
    printf '# 理由\n.cache/mise\n' > "$BOX/exclude"
    compare
    check "似た名前の別のディレクトリは除かない" contains "$OUT" "差: 1 件"
    check "残った差が出る" contains "$OUT" "変更 ~/.cache/mise-backup/data"
    check "除いた差の件数が出る" contains "$OUT" "除いた差: 2 件"
    printf '# 理由 1\n.cache/mise\n# 理由 2\n# 続き\n.cache/mise-backup/data' > "$BOX/exclude"
    compare
    check "完全一致が効く（最後の行に改行が無くてもよい）" [ "$RC" -eq 0 ]
    rm "$BOX/exclude"
    compare
    check "exclude.txt が無ければエラー" [ "$RC" -eq 2 ]
}

# bad_line NAME LINE: その行がエラーになる
bad_line() {
    printf '# 理由\n%s\n' "$2" > "$BOX/exclude"
    compare
    check "$1: エラーにする" [ "$RC" -eq 2 ]
    check "$1: 行の番号が出る" contains "$OUT" "exclude:2:"
}

bad_exclusion() {
    local line
    e_header "不正な行をエラーにする"
    new_box
    snap a; snap b
    bad_line "空の行" ""
    bad_line "/ だけ" "/"
    bad_line "絶対パス" "/home/tester/.cache"
    bad_line ". だけ" "."
    bad_line "途中の ." ".cache/./mise"
    bad_line "先頭の .." "../x"
    bad_line "途中の .." ".cache/../.config"
    bad_line "重なった /" ".cache//mise"
    bad_line "終わりの /" ".cache/mise/"
    bad_line "* を含む" ".cache/*"
    bad_line "前の空白" " .cache/mise"
    bad_line "後の空白" ".cache/mise "
    bad_line "CR" ".cache/mise"$'\r'
    bad_line "~ で始まる" "~/.cache/mise"

    e_header "丸ごとの除外を拒否する"
    for line in .config .local .local/share .local/share/mise .local/share/mise/installs .local/bin .zsh .dotfiles .claude .dotfiles/nvim; do
        bad_line "$line" "$line"
        check "$line: 除けないと伝える" contains "$OUT" "除けません"
    done
    printf '# 理由\n.config/app\n' > "$BOX/exclude"
    compare
    check "その下のディレクトリは除ける" [ "$RC" -eq 0 ]

    e_header "理由の無い行をエラーにする"
    echo '.cache/mise' > "$BOX/exclude"
    compare
    check "理由が無い" [ "$RC" -eq 2 ]
    printf '# 理由\n.cache/mise\n.cache/mise-backup\n' > "$BOX/exclude"
    compare
    check "2 件目に理由が無い" [ "$RC" -eq 2 ]
    printf '#\n.cache/mise\n' > "$BOX/exclude"
    compare
    check "理由が空" [ "$RC" -eq 2 ]
    printf '# 理由\n.cache/mise\n# 理由\n.cache/mise\n' > "$BOX/exclude"
    compare
    check "同じ行が 2 度ある" [ "$RC" -eq 2 ]

    e_header "リポジトリの exclude.txt を読める"
    cp "$DOTPATH/etc/test/integration/exclude.txt" "$BOX/exclude"
    compare
    check "エラーにならない" [ "$RC" -eq 0 ]
    mkdir -p "$H/.npm/_logs" "$H/.npm/_cacache"
    echo log > "$H/.npm/_logs/1-debug-0.log"
    echo cache > "$H/.npm/_cacache/index"
    snap a
    echo log > "$H/.npm/_logs/2-debug-0.log"
    snap b
    compare
    check "npm のログが増えても、差にしない" [ "$RC" -eq 0 ]
    check "除いたことが、件数で分かる" contains "$OUT" "除いた差: 1 件"
    echo changed > "$H/.npm/_cacache/index"
    snap b
    compare
    check "~/.npm のほかのものは除かない" contains "$OUT" "変更 ~/.npm/_cacache/index"
}

# lock_diff [ARGS...]: a と b で変わった lazy-lock.json の、original からの違いを出す
lock_diff() {
    RC=0
    OUT="$(python3 -I "$SNAPSHOT" lock-diff --original "$BOX/original" --current "$H/.dotfiles" \
        ${1+"$@"} "$BOX/out/a" "$BOX/out/b" 2>&1)" || RC=$?
}
# lock_file FILE NAME=DIGIT...: 固定の一覧を作る。commit は、DIGIT を 40 個並べたもの
lock_file() {
    local file="$1" item sep=""; shift
    {
        printf '{'
        for item in "$@"; do
            printf '%s\n  "%s": { "branch": "main", "commit": "%s" }' "$sep" "${item%=*}" "$(commit "${item#*=}")"
            sep=","
        done
        printf '\n}\n'
    } > "$file"
}
commit() { printf '%040d' 0 | tr 0 "$1"; }

# secret_kept NAME: ダミーの秘密情報が、出力に無い
SECRET="dummy-secret-value"
secret_kept() { check "$1" not contains "$OUT" "$SECRET"; }

lock_difference() {
    e_header "lazy-lock.json が変わったら、プラグインの名前と commit だけを出す"
    local repo lock name
    new_box
    repo="$H/.dotfiles"; lock="$repo/nvim/lazy-lock.json"
    mkdir "$repo/claude"
    lock_file "$lock" same.nvim=1 changed.nvim=2 removed.nvim=3
    for name in .gitconfig claude/ai.env other; do echo "old-$SECRET" > "$repo/$name"; done
    cp -R "$repo" "$BOX/original"
    snap a; snap b
    lock_diff
    check "同じなら何も出さず、成功する" [ "$RC:$OUT" = "0:" ]
    for name in .gitconfig claude/ai.env other; do echo "new-$SECRET" > "$repo/$name"; done
    snap b
    lock_diff
    check "ほかのファイルが変わっても、何も出さない" [ "$RC:$OUT" = "0:" ]
    lock_file "$lock" same.nvim=1 changed.nvim=4 added.nvim=5
    snap b
    lock_diff
    check "成功する" [ "$RC" -eq 0 ]
    check "変わったものだけを、名前と commit で出す" [ "$OUT" = "added.nvim: なし -> $(commit 5)
changed.nvim: $(commit 2) -> $(commit 4)
removed.nvim: $(commit 3) -> なし" ]
    sed 's/"branch": "main"/"branch": "'"$SECRET"'"/' "$repo/nvim/lazy-lock.json" > "$BOX/new"; cat "$BOX/new" > "$lock"
    snap b
    lock_diff
    check "commit のほかの項目が変わったことを伝える" contains "$OUT" "same.nvim: commit のほかの項目"
    secret_kept "commit のほかの項目の値は出さない"

    e_header "一覧の形になっていない内容は出さない"
    for name in "$SECRET" "[\"$SECRET\"]" "{\"$SECRET\": 1}" "{\"a\": {\"commit\": \"$SECRET\"}}" \
        "{\"$SECRET = x\": {\"commit\": \"$(commit 1)\"}}" "{\"a\": {\"commit\": [\"$SECRET\"]}}"; do
        printf '%s\n' "$name" > "$lock"
        snap b
        lock_diff
        check "失敗にしない" [ "$RC" -eq 0 ]
        check "理由を出す" contains "$OUT" "lazy-lock.json"
        secret_kept "値を出さない: ${name//$SECRET/…}"
    done
    printf '{"a": "\377"}' > "$lock"
    snap b
    lock_diff
    check "UTF-8 でなければ、理由を出す" contains "$OUT" "lazy-lock.json"
    awk 'BEGIN { for (i = 1; i <= 300000; i++) print "y" }' > "$lock"
    snap b
    lock_diff
    check "大きなファイルは読まない" contains "$OUT" "大きいため"

    e_header "別のファイルの内容を出さない"
    local secret
    secret="$(lock_file /dev/stdout same.nvim=6)"
    printf '%s\n' "$secret" > "$H/.config/secret"
    # 固定の一覧として読める内容にして、読んだかどうかを commit で見分ける
    SECRET="$(commit 6)"
    rm "$lock"; ln "$H/.config/secret" "$lock"
    snap b
    lock_diff
    secret_kept "ほかのファイルのハードリンクなら出さない"
    check "理由を出す" contains "$OUT" "lazy-lock.json"
    rm "$lock"
    lock_file "$lock" same.nvim=1 changed.nvim=4
    snap b
    mkdir "$H/elsewhere"; printf '%s\n' "$secret" > "$H/elsewhere/lazy-lock.json"
    mv "$repo/nvim" "$BOX/nvim"; ln -s "$H/elsewhere" "$repo/nvim"
    lock_diff
    secret_kept "一覧を作ったあとに、親ディレクトリがリンクに替わったら出さない"
    check "理由を出す" contains "$OUT" "lazy-lock.json"
    rm "$repo/nvim"; mkdir "$repo/nvim"; printf '%s\n' "$secret" > "$lock"
    lock_diff
    secret_kept "一覧を作ったあとに、内容が変わったら出さない"
    check "理由を出す" contains "$OUT" "一致しません"
    rm -r "$repo/nvim"; mv "$BOX/nvim" "$repo/nvim"
    lock_diff
    check "元に戻せば出る" contains "$OUT" "changed.nvim: $(commit 2) -> $(commit 4)"
    printf '%s\n' "$secret" > "$BOX/original/nvim/lazy-lock.json"
    lock_diff
    secret_kept "写しの内容が、1 つ目の一覧と違えば出さない"
    SECRET="dummy-secret-value"

    e_header "比べられないときは、理由を出す"
    rm "$BOX/original/nvim/lazy-lock.json"
    lock_diff
    check "写しに無いファイル" contains "$OUT" "lazy-lock.json"
    rm -r "$BOX/original"
    lock_diff
    check "写しが無ければエラー" [ "$RC" -eq 2 ]
}

main() {
    test_require python3 "integration_snapshot_test.sh 全体" || return 0
    local name
    [ "$#" -gt 0 ] || set -- same changes system_files owner repository nested names special \
        failures incomplete exclusion bad_exclusion lock_difference
    for name in "$@"; do
        "$name"
    done
    if [ "$ERR" -eq 0 ]; then
        e_success "すべての状態の一覧のテストが成功しました"
    else
        e_failure "一部の状態の一覧のテストが失敗しました"
    fi
}

main "$@"
cleanup_snapshot_test
exit "$ERR"
