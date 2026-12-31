#!/bin/bash
# 外部から取得したものを、実行や配置の前に検証する関数。source して使う。
# 設計: docs/design/05b-sources.md
#
# - 取得したファイルと取り出した中身は、呼び出し元が渡した一時ディレクトリ TMP の中にだけ置く。
# - 利用者の ~/.gnupg は使わない。gpg は、鍵の一覧を出すだけでも、鍵束の置き場所を作る。そのため、
#   どの呼び出しでも、一時的な GNUPGHOME（権限 0700）を使う。これだけは TMP の中ではなく、/tmp の
#   直下に作る。gpg はソケットを GNUPGHOME に置き、そのパスには約 100 文字の上限があるため、
#   TMP のパスが長いと、正しい鍵も取り込めない。
# - どちらも、関数を抜けるときに片付ける。途中で中断された場合に備えて、読み込む側の EXIT trap でも
#   verify_end を呼ぶ。
# - 鍵サーバーには問い合わせない。
# - 失敗すると 1 を返し、VERIFY_ERROR に理由の識別子、VERIFY_MESSAGE に利用者向けの説明を入れる。
#   結果を変数で返すため、コマンド置換やサブシェルの中では呼ばない。
#
# VERIFY_ERROR の値:
#   no_gpg          gpg が無い
#   tmp             一時ディレクトリか、出力の場所を使えない
#   bad_key_file    公開鍵のファイルを読めない
#   key_mismatch    公開鍵のファイルの主鍵が、期待と違う（取り込む前に分かる）
#   not_signed      署名が無いか、OpenPGP のファイルではない
#   wrong_signer    期待した鍵の署名ではない
#   key_expired     鍵の期限が切れている
#   key_revoked     鍵が失効している
#   bad_signature   署名が内容と合わないか、署名の期限が切れている
#   gpg_failed      上のどれでもない gpg の失敗（途中で切れたファイルなど）
#
# 結果の変数と GitHub CLI の鍵の指紋は、読み込む側が使う
# shellcheck disable=SC2034

VERIFY_ERROR=""
VERIFY_MESSAGE=""
# key_fingerprints が見つけた主鍵の指紋（1 行に 1 つ）
KEY_FINGERPRINTS=""

# GitHub CLI の apt の署名鍵の指紋。配布されている鍵のファイルには、主鍵が 2 つ入っている。
# 出どころは cli/cli の docs/install_linux.md（2026-12-30 に確認）
#   https://github.com/cli/cli/blob/trunk/docs/install_linux.md
# いまの apt のリポジトリの署名に使われている鍵。期限なし。
# make doctor がこの指紋をバイト列として grep で探すため、00 と 0A のバイトを含む鍵には使えない
# （VS-13 が確かめる）
GH_APT_KEY_CURRENT="7F38BBB59D064DBCB3D84D725612B36462313325"
# 以前の鍵。2026-09-05 に期限が切れた
GH_APT_KEY_OLD="2C6106201985B60E6C7AC87323F3D4EA75716059"

verify_fail() {
    VERIFY_ERROR="$1"
    VERIFY_MESSAGE="$2"
    return 1
}

# verify_gpg GNUPGHOME ARGS...: 利用者の設定、鍵サーバー、常駐するプロセスを使わずに gpg を実行する
verify_gpg() {
    local home="$1"; shift
    env LC_ALL=C GNUPGHOME="$home" gpg --no-options --batch --no-tty --no-autostart \
        --disable-dirmngr --no-auto-key-retrieve "$@" < /dev/null
}

# verify_begin TMP: gpg があることを確かめ、作業用のディレクトリを VERIFY_WORK に、GNUPGHOME にする
# ディレクトリを VERIFY_HOME に入れる
VERIFY_WORK=""
VERIFY_HOME=""
verify_begin() {
    VERIFY_ERROR=""
    VERIFY_MESSAGE=""
    VERIFY_WORK=""
    VERIFY_HOME=""
    if ! has gpg; then
        verify_fail no_gpg "gpg が見つからないため、検証できません"
        return 1
    fi
    # mktemp -d は、権限 0700 で作る
    if ! VERIFY_WORK="$(mktemp -d "$1/verify.XXXXXXXX")"; then
        verify_end
        verify_fail tmp "検証に使う一時ディレクトリを作れません: $1"
        return 1
    fi
    if ! VERIFY_HOME="$(mktemp -d /tmp/dotfiles-gpg.XXXXXXXX)"; then
        verify_end
        verify_fail tmp "gpg が使う一時ディレクトリを作れません: /tmp"
        return 1
    fi
}

# verify_end: 作業用のディレクトリを片付ける。常に 0 を返し、検証の結果も変えない。
# 残るのは、公開鍵だけの鍵束と、取得したファイルで、秘密は無い。そのため、消せなくても、警告にとどめる
verify_end() {
    local dir
    for dir in "$VERIFY_WORK" "$VERIFY_HOME"; do
        if [ -n "$dir" ] && ! rm -rf "$dir" 2>/dev/null; then
            e_warning "検証に使った一時ディレクトリを消せませんでした: $dir" || :
        fi
    done
    VERIFY_WORK=""
    VERIFY_HOME=""
    return 0
}

# read_fingerprints KEYFILE: KEY_FINGERPRINTS に、KEYFILE の主鍵の指紋を入れる（鍵束には取り込まない）。
# 主鍵の指紋は、pub の直後の fpr の行にある。副鍵（sub）の fpr は含めない
read_fingerprints() {
    local listing
    KEY_FINGERPRINTS=""
    if ! listing="$(verify_gpg "$VERIFY_HOME" --show-keys --with-colons "$1" 2>/dev/null)" \
        || ! KEY_FINGERPRINTS="$(printf '%s\n' "$listing" | awk -F: '
            $1 == "pub" || $1 == "sec" { primary = 1; next }
            $1 == "fpr" && primary { print $10 }
            { primary = 0 }')" \
        || [ -z "$KEY_FINGERPRINTS" ]; then
        KEY_FINGERPRINTS=""
        verify_fail bad_key_file "公開鍵のファイルを読めません: $1"
        return 1
    fi
}

# key_fingerprints KEYFILE TMP: KEYFILE にあるすべての主鍵の指紋を、KEY_FINGERPRINTS に入れる
key_fingerprints() {
    local rc=0
    KEY_FINGERPRINTS=""
    verify_begin "$2" || return 1
    read_fingerprints "$1" || rc=1
    verify_end
    return "$rc"
}

# verify_key_set KEYFILE TMP REQUIRED [ALLOWED...]: KEYFILE の主鍵に REQUIRED があり、ほかの主鍵も
# すべて ALLOWED にあれば 0。ファイルのハッシュで固定しないのは、許可した鍵の組み合わせの変化
# （期限の切れた鍵が除かれるなど）で失敗させないためである
verify_key_set() {
    local file="$1" tmp="$2" required="$3" fpr allowed known found=0
    shift 2
    key_fingerprints "$file" "$tmp" || return 1
    while IFS= read -r fpr; do
        known=0
        for allowed in "$@"; do
            if [ "$fpr" = "$allowed" ]; then known=1; fi
        done
        if [ "$known" -eq 0 ]; then
            verify_fail key_mismatch "許可していない鍵が入っています: $fpr"
            return 1
        fi
        if [ "$fpr" = "$required" ]; then found=1; fi
    done < <(printf '%s\n' "$KEY_FINGERPRINTS")
    if [ "$found" -eq 0 ]; then
        verify_fail key_mismatch "必要な鍵が入っていません: $required"
        return 1
    fi
}

# has_status NAME...: gpg の状態の出力に、NAME のどれかの行がある
has_status() {
    local name
    for name in "$@"; do
        if grep -q "^\[GNUPG:\] $name " "$VERIFY_WORK/status"; then return 0; fi
    done
    return 1
}

# verify_signed_file KEYFILE FINGERPRINT SIGNED TMP NAME
# 署名付きのファイル SIGNED を、KEYFILE の公開鍵で検証し、中身を TMP/NAME に取り出す。
# NAME は、まだ無いファイルの名前だけにする（パスは渡せない）。検証に通らなければ、何も作らない。
verify_signed_file() {
    local rc=0
    verify_begin "$4" || return 1
    check_signed_file "$@" || rc=1
    verify_end
    return "$rc"
}

# check_signed_file: verify_signed_file の本体（引数は同じ）
check_signed_file() {
    local key="$1" want="$2" signed="$3" out="$4/$5" rc=0 signers
    # .. やリンクを経由して TMP の外に書かないよう、TMP の直下の名前だけを受け付ける
    case "$5" in
        ""|.|..|*/*) verify_fail tmp "取り出すファイルの名前が正しくありません: $5"; return 1 ;;
    esac
    if [ -e "$out" ] || [ -L "$out" ]; then
        verify_fail tmp "取り出す場所に、すでにファイルがあります: $out"
        return 1
    fi

    # 取り込む前に、公開鍵のファイルの主鍵が、期待した 1 つだけであることを確かめる
    read_fingerprints "$key" || return 1
    if [ "$KEY_FINGERPRINTS" != "$want" ]; then
        verify_fail key_mismatch "公開鍵のファイルの指紋が、期待（${want}）と違います: ${KEY_FINGERPRINTS//$'\n'/ }"
        return 1
    fi
    if ! verify_gpg "$VERIFY_HOME" --quiet --import "$key" > /dev/null 2>&1; then
        verify_fail bad_key_file "公開鍵を取り込めません: $key"
        return 1
    fi

    # 終了コードだけでは判定できない。署名の無いファイルや、期限の切れた鍵の署名でも 0 になる。
    # また、失敗しても出力のファイルは作られる。そのため、作業用の場所に書き、すべての条件を
    # 満たしたときだけ OUT に移す
    verify_gpg "$VERIFY_HOME" --status-fd 3 --output "$VERIFY_WORK/content" --decrypt "$signed" \
        3> "$VERIFY_WORK/status" > /dev/null 2>&1 || rc=$?
    if ! signers="$(awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" { print $NF }' "$VERIFY_WORK/status")"; then
        verify_fail gpg_failed "gpg の出力を読めません"
        return 1
    fi

    if has_status EXPKEYSIG; then
        verify_fail key_expired "署名に使われた鍵の期限が切れています: $want"
    elif has_status REVKEYSIG; then
        verify_fail key_revoked "署名に使われた鍵が失効しています: $want"
    elif has_status BADSIG EXPSIG; then
        verify_fail bad_signature "署名が内容と合わないか、署名の期限が切れています"
    elif has_status ERRSIG; then
        verify_fail wrong_signer "期待した鍵（${want}）の署名ではありません"
    elif ! has_status GOODSIG VALIDSIG; then
        if [ "$rc" -eq 0 ] || has_status NODATA; then
            verify_fail not_signed "署名がありません"
        else
            verify_fail gpg_failed "署名付きのファイルを読めません（gpg の終了コード ${rc}）"
        fi
    elif ! has_status GOODSIG || [ "$signers" != "$want" ]; then
        verify_fail wrong_signer "期待した鍵（${want}）の署名ではありません: ${signers//$'\n'/ }"
    elif [ "$rc" -ne 0 ]; then
        verify_fail gpg_failed "検証の途中で gpg が失敗しました（終了コード ${rc}）"
    elif ! mv "$VERIFY_WORK/content" "$out"; then
        verify_fail tmp "検証した内容を移せません: $out"
    else
        return 0
    fi
    return 1
}
