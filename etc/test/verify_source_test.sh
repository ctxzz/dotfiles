#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh
. "$DOTPATH"/etc/lib/verify_source.sh
. "$DOTPATH"/etc/test/shellcheck_targets.sh

ERR=0
export ERR
#
# -- END

# 取得したものの検証（etc/lib/verify_source.sh）のテスト。番号は docs/design/05b-sources.md 8 章に対応する。
# 本物の gpg と、その場で作る使い捨ての鍵を使う。ネットワークには接続しない。
# 初期化のスクリプトの流れは、gpg のスタブを使って init_linux_test.sh で確かめる。

# 呼び出し元の鍵束を使わない
unset GNUPGHOME

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }

TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME
# 鍵を作るときの GNUPGHOME。gpg-agent のソケットのパスには約 100 文字の上限があるため、TMPDIR の下に置かない
KEY_HOME="$(mktemp -d /tmp/dfkeys.XXXXXXXX)" || exit 1
readonly KEY_HOME

cleanup_verify_source_test() {
    if has gpgconf; then GNUPGHOME="$KEY_HOME" gpgconf --kill all >/dev/null 2>&1 || true; fi
    unlock_left
    rm -rf "${KEY_HOME:?}" "${TEST_HOME:?}"
}
# unlock_left: VS-14 が書き込めなくしたディレクトリを、書き込めるように戻す。GNUPGHOME の分は /tmp の
# 直下にあるので、ここで消す。もとの権限は umask で変わるため、決まった値にせず、外した u+w だけを戻す
unlock_left() {
    local dir
    [ -f "$TEST_HOME/locked" ] || return 0
    while IFS= read -r dir; do
        if [ -d "$dir/locked" ]; then chmod u+w "$dir/locked"; fi
        case "$dir" in /tmp/dotfiles-gpg.*) rm -rf "$dir" ;; esac
    done < "$TEST_HOME/locked"
    rm -f "$TEST_HOME/locked"
}
trap cleanup_verify_source_test EXIT

# 利用者の HOME の代わり。~/.gnupg には、変わったことが分かるように、目印だけを置く
HOME="$TEST_HOME/home"
export HOME
mkdir -m 0700 "$HOME" "$HOME/.gnupg"
echo "sentinel" > "$HOME/.gnupg/gpg.conf"

WORK="$TEST_HOME/work"
mkdir "$WORK"

# key_gpg ARGS...: 使い捨ての鍵束で gpg を実行する
key_gpg() {
    GNUPGHOME="$KEY_HOME" command gpg --no-options --batch --quiet --pinentry-mode loopback --passphrase '' \
        "$@" < /dev/null 2>> "$WORK/key-gpg.log"
}

# make_key NAME EXPIRE [GPG_OPTION...]: 鍵を作り、公開鍵を WORK/NAME.asc に書き出し、指紋を FPR に入れる
FPR=""
make_key() {
    local name="$1" expire="$2"; shift 2
    key_gpg "$@" --quick-generate-key "$name <$name@example.invalid>" ed25519 sign "$expire" || return 1
    FPR="$(key_gpg --with-colons --list-keys "$name@example.invalid" | awk -F: '$1 == "fpr" { print $10; exit }')"
    [ -n "$FPR" ] || return 1
    key_gpg --armor --output "$WORK/$name.asc" --export "$FPR"
}

prepare() {
    PAST="20200101T000000!"
    make_key good never || return 1; GOOD="$FPR"
    make_key other never || return 1; OTHER="$FPR"
    make_key expired 1y --faked-system-time "$PAST" || return 1; EXPIRED="$FPR"
    key_gpg --armor --output "$WORK/two.asc" --export "$GOOD" "$OTHER" || return 1

    # 途中で切れたファイルが、内容の途中で切れるように、ある程度の長さにする
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do echo "echo $i $RANDOM $RANDOM $RANDOM $RANDOM $RANDOM"; done > "$WORK/plain"
    key_gpg --local-user "$GOOD" --output "$WORK/good.sig" --sign "$WORK/plain" || return 1
    key_gpg --local-user "$OTHER" --output "$WORK/other.sig" --sign "$WORK/plain" || return 1
    key_gpg --faked-system-time "$PAST" --local-user "$EXPIRED" --output "$WORK/expired.sig" \
        --sign "$WORK/plain" || return 1
    key_gpg --output "$WORK/unsigned.pgp" --store "$WORK/plain" || return 1
    head -c "$(($(wc -c < "$WORK/good.sig") / 2))" "$WORK/good.sig" > "$WORK/truncated.sig"
    : > "$WORK/empty"
    # 圧縮せずに署名し、内容の途中の 1 バイトだけを変える
    local size
    key_gpg --compress-algo none --local-user "$GOOD" --output "$WORK/raw.sig" --sign "$WORK/plain" || return 1
    size="$(($(wc -c < "$WORK/raw.sig") / 2))"
    { head -c "$size" "$WORK/raw.sig"; printf 'X'; tail -c "+$((size + 2))" "$WORK/raw.sig"; } > "$WORK/tampered.sig"
    cat "$WORK/good.sig" "$WORK/unsigned.pgp" > "$WORK/appended.pgp"
    cat "$WORK/unsigned.pgp" "$WORK/good.sig" > "$WORK/prepended.pgp"
}

# expect_verify LABEL WANT KEY FINGERPRINT SIGNED [DIR]: WANT は ok か、期待する VERIFY_ERROR（| で区切って
# 複数）。DIR は、一時ディレクトリの名前
expect_verify() {
    local label="$1" want="$2" key="$3" fpr="$4" signed="$5" tmp got=ok left
    new_tmp_dir; tmp="$NEW_DIR/${6:-t m p}"   # 空白を含む場所でも動くこと
    mkdir "$tmp"
    verify_signed_file "$key" "$fpr" "$signed" "$tmp" out || got="$VERIFY_ERROR"
    case "|$want|" in
        *"|$got|"*) ok "$label: $got" ;;
        *) ng "$label: 期待 $want / 実際 ${got}（${VERIFY_MESSAGE}）" ;;
    esac
    left="$(ls -A "$tmp")"
    if [ "$want" = ok ]; then
        if cmp -s "$tmp/out" "$WORK/plain"; then ok "$label: 中身が取り出される"; else ng "$label: 中身が違う"; fi
        if [ "$left" = out ]; then ok "$label: 作業用のファイルが残らない"; else ng "$label: 残っている: $left"; fi
    else
        if [ -z "$left" ]; then ok "$label: 中身も作業用のファイルも残らない"; else ng "$label: 残っている: $left"; fi
        if [ -n "$VERIFY_MESSAGE" ]; then ok "$label: 理由がある"; else ng "$label: 理由が無い"; fi
    fi
}

vs01() {
    e_header "VS-01: 署名の検証"
    expect_verify "正しい署名" ok "$WORK/good.asc" "$GOOD" "$WORK/good.sig"
    expect_verify "署名の無い OpenPGP のファイル" not_signed "$WORK/good.asc" "$GOOD" "$WORK/unsigned.pgp"
    expect_verify "別の鍵の署名（鍵束に無い）" wrong_signer "$WORK/good.asc" "$GOOD" "$WORK/other.sig"
    expect_verify "ただのテキスト" not_signed "$WORK/good.asc" "$GOOD" "$WORK/plain"
    expect_verify "空のファイル" "not_signed|gpg_failed" "$WORK/good.asc" "$GOOD" "$WORK/empty"
    expect_verify "途中で切れたファイル" "not_signed|gpg_failed" "$WORK/good.asc" "$GOOD" "$WORK/truncated.sig"
    expect_verify "改変したファイル" bad_signature "$WORK/good.asc" "$GOOD" "$WORK/tampered.sig"
    expect_verify "期限の切れた鍵の署名" key_expired "$WORK/expired.asc" "$EXPIRED" "$WORK/expired.sig"
    expect_verify "無いファイル" "not_signed|gpg_failed" "$WORK/good.asc" "$GOOD" "$WORK/missing"
}

vs02() {
    e_header "VS-02: 別の鍵が鍵束にあっても、その鍵の署名では通らない"
    # 取り込む前の確認があるため、ふつうは別の鍵が鍵束に入らない。入った場合を作り、署名者の確認を単独で確かめる
    # shellcheck disable=SC2329
    gpg() {
        command gpg "$@" || return
        case " $* " in *" --import "*)
            command gpg --no-options --batch --no-tty --no-autostart --disable-dirmngr --no-auto-key-retrieve \
                --quiet --import "$WORK/other.asc" ;;
        esac
    }
    expect_verify "別の鍵の署名（鍵束にある）" wrong_signer "$WORK/good.asc" "$GOOD" "$WORK/other.sig"
    unset -f gpg
}

vs03() {
    e_header "VS-03: 署名が正しくても、gpg の終了コードが 0 でなければ失敗する"
    # shellcheck disable=SC2329
    gpg() {
        command gpg "$@" || return
        case " $* " in *" --decrypt "*) return 2 ;; esac
    }
    expect_verify "終了コード 2" gpg_failed "$WORK/good.asc" "$GOOD" "$WORK/good.sig"
    unset -f gpg
}

vs04() {
    e_header "VS-04: 公開鍵のファイルが期待と違えば、取り込む前に失敗する"
    # shellcheck disable=SC2329
    gpg() {
        case " $* " in *" --import "*) echo import >> "$WORK/imported" ;; esac
        command gpg "$@"
    }
    expect_verify "指紋が違う" key_mismatch "$WORK/other.asc" "$GOOD" "$WORK/good.sig"
    expect_verify "主鍵が 2 つある" key_mismatch "$WORK/two.asc" "$GOOD" "$WORK/good.sig"
    expect_verify "鍵のファイルではない" bad_key_file "$WORK/plain" "$GOOD" "$WORK/good.sig"
    expect_verify "鍵のファイルが無い" bad_key_file "$WORK/missing" "$GOOD" "$WORK/good.sig"
    if [ ! -e "$WORK/imported" ]; then ok "取り込みは行われない"; else ng "取り込みが行われた"; fi
    expect_verify "正しい鍵（記録の確認）" ok "$WORK/good.asc" "$GOOD" "$WORK/good.sig"
    if [ -e "$WORK/imported" ]; then ok "正しい鍵なら、取り込みが記録される"; else ng "取り込みが記録されない"; fi
    unset -f gpg
}

vs05() {
    e_header "VS-05: 署名の無い内容を足しても、署名された内容しか取り出さない"
    expect_verify "後ろに足す" "ok" "$WORK/good.asc" "$GOOD" "$WORK/appended.pgp"
    expect_verify "前に足す" "not_signed|gpg_failed" "$WORK/good.asc" "$GOOD" "$WORK/prepended.pgp"
}

vs06() {
    e_header "VS-06: 取り出す場所の確認"
    local tmp name other
    new_tmp_dir; other="$NEW_DIR"
    new_tmp_dir; tmp="$NEW_DIR"
    ln -s "$other" "$tmp/alias"
    for name in "" . .. / "../${other##*/}/a" alias/b "$other/c" ./d; do
        if verify_signed_file "$WORK/good.asc" "$GOOD" "$WORK/good.sig" "$tmp" "$name"; then
            ng "ファイルの名前ではないのに取り出した: '$name'"
        elif [ "$VERIFY_ERROR" = tmp ] && [ -z "$(ls -A "$other")" ] && [ "$(ls -A "$tmp")" = alias ]; then
            ok "ファイルの名前以外は受け付けない: '$name'"
        else
            ng "理由が違うか、ファイルが作られた: '$name' ($VERIFY_ERROR)"
        fi
    done
    if verify_signed_file "$WORK/good.asc" "$GOOD" "$WORK/good.sig" "$tmp" alias; then
        ng "すでにあるリンクを置き換えた"
    elif [ -L "$tmp/alias" ] && [ -z "$(ls -A "$other")" ]; then
        ok "すでにあるリンクの先に書かない"
    else
        ng "すでにあるリンクか、その先が変わった"
    fi
    echo old > "$tmp/out"
    if verify_signed_file "$WORK/good.asc" "$GOOD" "$WORK/good.sig" "$tmp" out; then
        ng "すでにあるファイルを上書きした"
    elif has_content "$tmp/out" old; then
        ok "すでにあるファイルは上書きしない"
    else
        ng "すでにあるファイルが変わった"
    fi
}

# expect_key_set LABEL WANT FILE: 「other」を以前の鍵、「good」をいまの鍵とみなして確かめる
expect_key_set() {
    local got=ok
    new_tmp_dir
    verify_key_set "$3" "$NEW_DIR" "$GOOD" "$OTHER" || got="$VERIFY_ERROR"
    if [ "$got" = "$2" ]; then ok "$1: $got"; else ng "$1: 期待 $2 / 実際 ${got}（${VERIFY_MESSAGE}）"; fi
    if [ -z "$(ls -A "$NEW_DIR")" ]; then ok "$1: 作業用のファイルが残らない"; else ng "$1: 作業用のファイルが残っている"; fi
}

vs07() {
    e_header "VS-07: GitHub CLI の鍵の条件（許可した鍵だけで、いまの鍵を含む）"
    key_gpg --output "$WORK/three.gpg" --export "$GOOD" "$OTHER" "$EXPIRED"
    key_gpg --output "$WORK/good-unknown.gpg" --export "$GOOD" "$EXPIRED"
    expect_key_set "2 つとも正しい" ok "$WORK/two.asc"
    expect_key_set "いまの鍵だけ" ok "$WORK/good.asc"
    expect_key_set "いまの鍵が無い" key_mismatch "$WORK/other.asc"
    expect_key_set "一覧に無い鍵が混ざる（2 つに加えて）" key_mismatch "$WORK/three.gpg"
    expect_key_set "一覧に無い鍵が混ざる（いまの鍵に加えて）" key_mismatch "$WORK/good-unknown.gpg"
    expect_key_set "鍵のファイルではない" bad_key_file "$WORK/plain"
}

vs08() {
    e_header "VS-08: リポジトリに置いた mise の公開鍵"
    local want script="$DOTPATH/etc/init/linux/20_mise.sh"
    want="$(sed -n 's/^MISE_KEY_FINGERPRINT="\([0-9A-F]\{40\}\)"$/\1/p' "$script")"
    new_tmp_dir
    if key_fingerprints "$DOTPATH/etc/init/linux/keys/mise-release.asc" "$NEW_DIR" \
        && [ -n "$want" ] && [ "$KEY_FINGERPRINTS" = "$want" ]; then
        ok "主鍵は 1 つで、20_mise.sh の指紋と一致する: $want"
    else
        ng "一致しない: 20_mise.sh は ${want:-無し}、鍵は ${KEY_FINGERPRINTS:-${VERIFY_MESSAGE}}"
    fi
    if grep -q "$want" "$DOTPATH/etc/init/linux/keys/README.md"; then
        ok "keys/README.md にも同じ指紋がある"
    else
        ng "keys/README.md の指紋が違う"
    fi
}

vs09() {
    e_header "VS-09: gpg が無い"
    local tmp empty got=ok saved="$PATH"
    new_tmp_dir; empty="$NEW_DIR"
    new_tmp_dir; tmp="$NEW_DIR"
    PATH="$empty"
    hash -r
    verify_signed_file "$WORK/good.asc" "$GOOD" "$WORK/good.sig" "$tmp" out || got="$VERIFY_ERROR"
    PATH="$saved"
    hash -r
    if [ "$got" = no_gpg ] && [ -z "$(ls -A "$tmp")" ]; then
        ok "gpg が無いことを理由に失敗する"
    else
        ng "期待 no_gpg / 実際 $got"
    fi
}

vs11() {
    e_header "VS-11: 一時ディレクトリのパスが長い"
    local long="long directory name for the socket path limit "
    long="$long$long${long}end"
    expect_verify "100 文字以上で、空白を含む" ok "$WORK/good.asc" "$GOOD" "$WORK/good.sig" "$long"
    new_tmp_dir; mkdir "$NEW_DIR/$long"
    if verify_key_set "$WORK/two.asc" "$NEW_DIR/$long" "$GOOD" "$OTHER"; then
        ok "鍵の一覧も読める"
    else
        ng "鍵の一覧を読めない: $VERIFY_MESSAGE"
    fi
}

# vs12: 検証の関数が作った GNUPGHOME を調べる。ほかの実行のものと混ざらないよう、gpg に渡った値を記録する
vs12() {
    e_header "VS-12: 一時的な GNUPGHOME"
    local got=ok home mode
    # shellcheck disable=SC2329
    gpg() {
        printf '%s %s\n' "$(ls -ld "$GNUPGHOME" | cut -c1-10)" "$GNUPGHOME" >> "$WORK/homes"
        command gpg "$@"
    }
    expect_verify "成功" ok "$WORK/good.asc" "$GOOD" "$WORK/good.sig"
    expect_verify "失敗" wrong_signer "$WORK/good.asc" "$GOOD" "$WORK/other.sig"
    expect_key_set "鍵の一覧" ok "$WORK/two.asc"
    unset -f gpg
    [ -s "$WORK/homes" ] || got="記録が無い"
    while read -r mode home; do
        case "$home" in /tmp/dotfiles-gpg.*) ;; *) got="場所が違う: $home" ;; esac
        if [ "$mode" != "drwx------" ]; then got="権限が違う: $mode"; fi
        if [ -e "$home" ]; then got="残っている: $home"; fi
    done < "$WORK/homes"
    if [ "$got" = ok ]; then ok "権限は 0700 で、使ったあとに残らない"; else ng "$got"; fi

    # shellcheck disable=SC2329
    mktemp() { case "$*" in *dotfiles-gpg*) return 1 ;; *) command mktemp "$@" ;; esac; }
    expect_verify "短い場所を作れない" tmp "$WORK/good.asc" "$GOOD" "$WORK/good.sig"
    unset -f mktemp
}

vs13() {
    e_header "VS-13: make doctor が探せる指紋である（00 と 0A のバイトを含まない）"
    local hex="$GH_APT_KEY_CURRENT" bad=""
    if [ "${#hex}" -ne 40 ]; then bad="長さが 40 ではない"; fi
    while [ -n "$hex" ]; do
        case "${hex:0:2}" in 00|0A) bad="${hex:0:2} を含む" ;; esac
        hex="${hex:2}"
    done
    if [ -z "$bad" ]; then ok "$GH_APT_KEY_CURRENT"; else ng "${GH_APT_KEY_CURRENT}: $bad"; fi
}

# caller.sh CASE LOCK...: 呼び出し側（20_mise.sh など）と同じく、set -eu、ERR の trap、EXIT での片付けを使って
# 検証する。LOCK（work、home）のディレクトリを、検証の途中で消せなくする。
# CASE は、good（検証に成功）、bad（失敗）、stop（途中で、終了コード 3 で終わる）。
# bash 3.2 は、コマンド置換の中の case を正しく読めないので、先にファイルに書く
write_caller() {
    cat > "$WORK/caller.sh" <<'END'
trap 'echo "ERR trap"; exit 1' ERR INT
set -eu
. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/lib/verify_source.sh
trap 'verify_end; echo "片付けのあと"' EXIT
case_name="$1"; shift
locks="$*"
gpg_path="$(command -v gpg)"
lock_dirs() {
    local name dir
    for name in $locks; do
        case "$name" in work) dir="$VERIFY_WORK" ;; home) dir="$VERIFY_HOME" ;; esac
        mkdir "$dir/locked"
        : > "$dir/locked/file"
        echo "$dir" >> "$LOCKED"
        chmod u-w "$dir/locked"
    done
}
gpg() {
    case " $* " in *" --decrypt "*)
        lock_dirs
        echo "作業: $VERIFY_WORK"
        echo "鍵束: $VERIFY_HOME" ;;
    esac >&4
    # bash 3.2 は、set -e のもとで command が失敗すると、呼び出し元が || で受けていても止まるので、パスで呼ぶ
    "$gpg_path" "$@"
}
exec 4>&1
if [ "$case_name" = stop ]; then
    verify_begin "$TMP"
    lock_dirs
    echo "作業: $VERIFY_WORK"
    echo "鍵束: $VERIFY_HOME"
    exit 3
fi
sig="$GOOD_SIG"
if [ "$case_name" = bad ]; then sig="$BAD_SIG"; fi
if verify_signed_file "$KEY" "$WANT" "$sig" "$TMP" out; then echo "結果: 成功"; else echo "結果: $VERIFY_ERROR"; fi
echo "変数: [$VERIFY_WORK][$VERIFY_HOME]"
END
}
# caller CASE LOCK...: caller.sh の出力を CALLER_OUT、終了コードを CALLER_RC に入れる
CALLER_OUT=""
CALLER_RC=0
caller() {
    new_tmp_dir
    CALLER_RC=0
    CALLER_OUT="$(LOCKED="$TEST_HOME/locked" TMP="$NEW_DIR" KEY="$WORK/good.asc" WANT="$GOOD" \
        GOOD_SIG="$WORK/good.sig" BAD_SIG="$WORK/other.sig" bash "$WORK/caller.sh" "$@" 2>&1)" || CALLER_RC=$?
}
# caller_line LABEL: CALLER_OUT のうち、「LABEL: 」に続く値
caller_line() { printf '%s\n' "$CALLER_OUT" | sed -n "s/^$1: //p"; }

vs14() {
    e_header "VS-14: 検証に使ったディレクトリを消せなくても、検証の結果を変えない"
    local name locks want work home expected label dir left
    new_tmp_dir
    chmod u-w "$NEW_DIR"
    if ( : > "$NEW_DIR/file" ) 2>/dev/null; then
        chmod u+w "$NEW_DIR"
        test_skip "VS-14" "権限を外しても書き込める（root など）ため確認できない"
        return 0
    fi
    chmod u+w "$NEW_DIR"
    write_caller
    for name in good bad stop; do
        for locks in work home "work home"; do
            label="${name}（${locks}）"
            # shellcheck disable=SC2086
            caller "$name" $locks
            work="$(caller_line 作業)"
            home="$(caller_line 鍵束)"
            case "$name" in
                good) want="0 成功 [][]" ;;
                bad) want="0 wrong_signer [][]" ;;
                stop) want="3  " ;;
            esac
            if [ "$CALLER_RC $(caller_line 結果) $(caller_line 変数)" = "$want" ]; then
                ok "$label: 結果と終了コードが変わらず、変数が空になる"
            else
                ng "$label: 期待「${want}」と違う: $CALLER_RC / $CALLER_OUT"
            fi
            expected=""
            case "$locks" in *work*) expected="$work" ;; esac
            case "$locks" in *home*) expected="${expected:+$expected$'\n'}$home" ;; esac
            if [ -n "$work" ] && [ -n "$home" ] \
                && [ "$(printf '%s\n' "$CALLER_OUT" | sed -n 's/.*消せませんでした: //p')" = "$expected" ]; then
                ok "$label: 残った場所だけを、1 行ずつ警告する"
            else
                ng "$label: 警告が違う: $CALLER_OUT"
            fi
            left=""
            for dir in "$work" "$home"; do
                if [ -e "$dir" ]; then left="${left:+$left$'\n'}$dir"; fi
            done
            if [ "$left" = "$expected" ]; then
                ok "$label: 消せるほうは消す"
            else
                ng "$label: 残ったものが違う（作業: ${work}、鍵束: ${home}）"
            fi
            case "$CALLER_OUT" in
                *"ERR trap"*) ng "$label: ERR の trap が動いた: $CALLER_OUT" ;;
                *片付けのあと) ok "$label: 呼び出し側の片付けが、最後まで進む" ;;
                *) ng "$label: 呼び出し側の片付けが止まった: $CALLER_OUT" ;;
            esac
            unlock_left
        done
    done
}

# listed_files FILE START END: FILE の、START で始まる行から END で始まる行までの表の、1 列目のファイル名
listed_files() {
    awk -v start="$2" -v end="$3" '
        index($0, start) == 1 { on = 1; next }
        on && index($0, end) == 1 { exit }
        on && /^ *\| `[^`]*` \|/ { split($0, part, "`"); print part[2] }' "$DOTPATH/$1" | LC_ALL=C sort
}

# files_with FINGERPRINT: 指紋を含むファイル
files_with() {
    local file
    while IFS= read -r file; do
        if [ -f "$DOTPATH/$file" ] && grep -qF -e "$1" "$DOTPATH/$file"; then echo "$file"; fi
    done < <(printf '%s\n' "$REPO_FILES") | LC_ALL=C sort
}

vs15() {
    e_header "VS-15: 鍵を替えるときに直すファイルの一覧が、実際と同じである"
    local REPO_FILES mise listed key
    if ! REPO_FILES="$(list_repo_files)"; then ng "リポジトリのファイルの一覧を作れない"; return 0; fi
    mise="$(sed -n 's/^MISE_KEY_FINGERPRINT="\([0-9A-F]\{40\}\)"$/\1/p' "$DOTPATH/etc/init/linux/20_mise.sh")"
    listed="$(listed_files etc/init/linux/keys/README.md '8. ' '9. ')"
    if [ -n "$mise" ] && [ -n "$listed" ] && [ "$listed" = "$(files_with "$mise")" ]; then
        ok "mise（keys/README.md の手順 8）"
    else
        ng "mise（keys/README.md の手順 8）: 一覧は ${listed//$'\n'/ } / 実際は $(files_with "$mise" | tr '\n' ' ')"
    fi
    listed="$(listed_files docs/design/05b-sources.md '4. 公式の文書と一致した場合だけ' '5. ')"
    for key in "$GH_APT_KEY_CURRENT" "$GH_APT_KEY_OLD"; do
        if [ -n "$listed" ] && [ "$listed" = "$(files_with "$key")" ]; then
            ok "GitHub CLI（05b-sources.md の 5 章）: $key"
        else
            ng "GitHub CLI（05b-sources.md の 5 章）: $key: 一覧は ${listed//$'\n'/ } / 実際は $(files_with "$key" | tr '\n' ' ')"
        fi
    done
}

# vs10: ほかのテストをすべて終えてから呼ぶ
vs10() {
    e_header "VS-10: 利用者の鍵束に触れない"
    local env_home
    new_tmp_dir; env_home="$NEW_DIR"
    GNUPGHOME="$env_home"
    export GNUPGHOME
    expect_verify "GNUPGHOME がある環境" ok "$WORK/good.asc" "$GOOD" "$WORK/good.sig"
    unset GNUPGHOME
    if [ -z "$(ls -A "$env_home")" ]; then ok "GNUPGHOME の場所に書かない"; else ng "GNUPGHOME の場所に書いた"; fi
    if [ "$(ls -A "$HOME")" = .gnupg ] && [ "$(ls -A "$HOME/.gnupg")" = gpg.conf ] \
        && has_content "$HOME/.gnupg/gpg.conf" sentinel; then
        ok "~/.gnupg が変わらない"
    else
        ng "~/.gnupg が変わった: $(ls -A "$HOME/.gnupg")"
    fi
}

main() {
    test_require gpg "取得したものの検証のテスト" || return 0
    if ! prepare; then
        ng "使い捨ての鍵を作れません"
        e_indent < "$WORK/key-gpg.log"
        return 0
    fi
    vs01
    vs02
    vs03
    vs04
    vs05
    vs06
    vs07
    vs08
    vs09
    vs11
    vs12
    vs13
    vs14
    vs15
    vs10
    if [ "$ERR" -eq 0 ]; then
        e_success "すべての取得元の検証のテストが成功しました"
    else
        e_failure "一部の取得元の検証のテストが失敗しました"
    fi
}

main
exit "$ERR"
