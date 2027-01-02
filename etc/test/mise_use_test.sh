#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

# DOTPATHが未設定の場合はスクリプトのパスから推測
if [ -z "$DOTPATH" ]; then
    DOTPATH=$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)
    export DOTPATH
fi

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# mig と mise-quick-install が、リポジトリの設定を書き換える `mise use --global` を使わず、
# この機械の設定ファイルを --path で渡すことを確かめる。本物の mise は呼ばない。

test_require zsh "mise use のテスト" || exit "$ERR"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/mise-use-test.XXXXXX")" || exit 1
trap 'rm -rf "${TMP:?}"' EXIT
mkdir -p "$TMP/bin" "$TMP/home dir"
H="$TMP/home dir"

# mise の代役: 引数を 1 つずつ <> で囲んで記録する。install は MISE_FAKE_INSTALL_RC を返す
cat > "$TMP/bin/mise" <<'EOF'
#!/bin/sh
for arg in "$@"; do printf '<%s>' "$arg"; done >> "$MISE_FAKE_LOG"
echo >> "$MISE_FAKE_LOG"
[ "$1" != install ] || exit "${MISE_FAKE_INSTALL_RC:-0}"
EOF
chmod +x "$TMP/bin/mise"

# run COMMAND [NAME=VALUE...]: 環境を空にして COMMAND を zsh で実行し、mise に渡った引数を出力する
run() {
    local command="$1"
    shift
    : > "$TMP/log"
    # 別名は、読み込んだあとで解釈させるため eval で実行する
    # shellcheck disable=SC2016
    env -i HOME="$H" PATH="$TMP/bin:$PATH" MISE_FAKE_LOG="$TMP/log" "$@" \
        zsh -f -c 'source "$1"; source "$2"; eval "$3"' _ \
        "$DOTPATH/.zsh/10_functions.zsh" "$DOTPATH/.zsh/40_alias.zsh" "$command" > /dev/null 2>&1 || :
    cat "$TMP/log"
}

check() {
    if [ "$2" = "$3" ]; then
        e_success "$1"
    else
        e_failure "$1（期待: ${3}、実際: ${2}）"
        ERR=1
    fi
}

unit1() {
    e_header "mig と mise-quick-install は、自分の設定を --path で渡す"
    local config="$H/.config/mise/config.toml"
    check "mig" "$(run 'mig bun@1.4.0')" "<use><--path><$config><bun@1.4.0>"
    check "mig に複数のツール" "$(run 'mig bun shfmt')" "<use><--path><$config><bun><shfmt>"
    check "mise-quick-install" "$(run 'mise-quick-install bun@1.4.0')" \
        "$(printf '%s\n' "<install><bun@1.4.0>" "<use><--path><$config><bun@1.4.0>")"
    check "導入に失敗したら、設定に書かない" \
        "$(run 'mise-quick-install bun@1.4.0' MISE_FAKE_INSTALL_RC=1)" "<install><bun@1.4.0>"
}

# check_path DESC PATH NAME=VALUE...: 渡る設定ファイルの場所を確かめる
check_path() {
    local desc="$1" want="$2"
    shift 2
    check "$desc" "$(run 'mig bun' "$@")" "<use><--path><$want><bun>"
}

# 期待する場所は、本物の mise use --global の書き込み先と突き合わせて決めた（mise 2027.1.0）
unit2() {
    e_header "設定ファイルの場所を、mise と同じ順で決める"
    check_path "XDG_CONFIG_HOME" "$TMP/x dg/mise/config.toml" XDG_CONFIG_HOME="$TMP/x dg"
    check_path "MISE_CONFIG_DIR" "$TMP/m/config.toml" MISE_CONFIG_DIR="$TMP/m"
    check_path "MISE_CONFIG_DIR は XDG_CONFIG_HOME より優先" "$TMP/m/config.toml" \
        XDG_CONFIG_HOME="$TMP/x" MISE_CONFIG_DIR="$TMP/m"
    check_path "MISE_GLOBAL_CONFIG_FILE は MISE_CONFIG_DIR より優先" "$TMP/one.toml" \
        MISE_CONFIG_DIR="$TMP/m" MISE_GLOBAL_CONFIG_FILE="$TMP/one.toml"
    check_path "空の値は、設定が無いものとして扱う" "$H/.config/mise/config.toml" \
        XDG_CONFIG_HOME= MISE_CONFIG_DIR= MISE_GLOBAL_CONFIG_FILE=
    # shellcheck disable=SC2088
    check_path "先頭の ~ を HOME に直す" "$H/m/config.toml" MISE_CONFIG_DIR='~/m'
}

unit1
unit2

if [ "$ERR" -eq 0 ]; then
    e_success "すべての mise use のテストが成功しました"
else
    e_failure "一部の mise use のテストが失敗しました"
fi
exit "$ERR"
