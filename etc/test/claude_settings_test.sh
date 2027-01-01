#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh

ERR=0
export ERR
#
# -- END

# claude/settings.json の permissions と sandbox、画像 skill のコマンド例の静的な検査。
# 番号（ST-NN）は docs/design/02a-claude-settings.md 4.2 節に対応する。
#
# 規則や sandbox の設定を意図して変えるときは、下の一覧も同じ PR で変える。
# このファイルは Claude Code を実行しないため、規則が実際にどう判定されるかは確かめない。

test_require jq "claude_settings_test.sh 全体" || exit "$ERR"

SETTINGS="$DOTPATH/claude/settings.json"

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }

# ここから下の SC2329（呼ばれない関数）の抑制は、check や same_list に名前を渡して呼ぶ関数と、
# それらの関数からだけ呼ばれる関数に付けている。ShellCheck は、この呼び方を認識できない。
# shellcheck disable=SC2329
expected_allow() {
    cat <<'LIST'
Agent
Bash(brew info *)
Bash(brew list *)
Bash(brew outdated *)
Bash(cat *)
Bash(cd *)
Bash(diff *)
Bash(echo *)
Bash(git add *)
Bash(git commit *)
Bash(git fetch)
Bash(git fetch --prune)
Bash(git fetch origin)
Bash(grep *)
Bash(ls *)
Bash(make doctor)
Bash(make help)
Bash(make list-links)
Bash(make test)
Bash(mkdir *)
Bash(readlink *)
Bash(shellcheck *)
Bash(test *)
Bash(which *)
Glob
Grep
Read
Skill
WebSearch
LIST
}

# shellcheck disable=SC2329
expected_ask() {
    cat <<'LIST'
Bash(git clean *)
Bash(git push *)
Bash(git reset --hard *)
Bash(make install *)
Bash(make uninstall *)
Edit(**/claude/hooks/**)
Edit(**/claude/settings.json)
Edit(**/claude/skills/gen-image/gen_image.py)
Edit(**/claude/skills/review-image/describe_image.py)
LIST
}

# 減らしてはならない deny の規則
# shellcheck disable=SC2329
expected_deny() {
    cat <<'LIST'
Bash(sudo *)
Bash(rm -rf *)
Bash(curl *)
Bash(wget *)
Bash(chmod 777 *)
Read(~/.aws/credentials)
Read(~/.ssh/**)
Read(~/.gnupg/**)
Read(~/.netrc)
Read(~/.kube/config)
Read(~/.config/op/**)
Read(~/.docker/config.json)
Read(~/.zsh_history)
Read(./.env)
Read(./.env.*)
Read(.env*)
Read(./secrets/**)
Read(./config/credentials.json)
Read(**/*.pem)
Read(**/*.key)
Read(*.pem)
Read(id_rsa*)
Read(id_ed25519*)
Read(*.key)
Edit(.env*)
Edit(id_rsa*)
Edit(id_ed25519*)
LIST
}

# master@877c070 の .sandbox と同じ内容。知らないキーが足されても検出できるよう、全体を比べる
# shellcheck disable=SC2329
expected_sandbox() {
    cat <<'JSON'
{
  "enabled": true,
  "allowUnsandboxedCommands": false,
  "filesystem": {
    "denyRead": [
      "~/.aws/credentials",
      "~/.ssh",
      "~/.gnupg",
      "~/.netrc",
      "~/.kube/config",
      "~/.config/op",
      "~/.docker/config.json",
      "~/.zsh_history"
    ]
  },
  "network": {
    "allowedDomains": [
      "github.com",
      "api.github.com",
      "*.githubusercontent.com",
      "*.npmjs.org",
      "registry.yarnpkg.com",
      "pypi.org",
      "files.pythonhosted.org",
      "generativelanguage.googleapis.com",
      "openrouter.ai"
    ]
  }
}
JSON
}

# to_array: 標準入力の各行を要素とする、並べ替えた JSON の配列を出力する
# shellcheck disable=SC2329
to_array() {
    jq -Rn '[inputs] | sort'
}

# same_text WANT GOT: 一致しなければ、違う行を表示して 1 を返す（< が期待、> が実際）
# shellcheck disable=SC2329
same_text() {
    [ "$1" = "$2" ] && return 0
    diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | grep '^[<>]' | e_indent
    return 1
}

# same_list EXPECTED_FUNC PATH: PATH の配列が、期待する一覧と過不足なく一致する（順序は問わない）
# shellcheck disable=SC2329
same_list() {
    local want got
    want="$("$1" | to_array)" || return 1
    got="$(jq "$2 | sort" "$SETTINGS")" || return 1
    same_text "$want" "$got"
}

# is_true FILTER: settings.json に対する FILTER の結果が true
# shellcheck disable=SC2329
is_true() {
    jq -e "$1" "$SETTINGS" >/dev/null
}

# check DESCRIPTION CMD...: CMD が成功すれば合格
check() {
    local desc="$1"
    shift
    if "$@"; then
        ok "$desc"
    else
        ng "$desc: 満たされていない"
    fi
}

# shellcheck disable=SC2329
is_single_object() {
    jq -e -s 'length == 1 and (.[0] | type == "object")' "$SETTINGS" >/dev/null
}

# shellcheck disable=SC2329
has_all_deny() {
    local missing
    missing="$(expected_deny | to_array | jq -r --slurpfile s "$SETTINGS" '. - $s[0].permissions.deny | .[]')" || return 1
    [ -z "$missing" ] || {
        printf '足りない規則: %s\n' "$missing" | e_indent
        return 1
    }
}

# shellcheck disable=SC2329
same_sandbox() {
    local want got
    want="$(expected_sandbox | jq -S .)" || return 1
    got="$(jq -S .sandbox "$SETTINGS")" || return 1
    same_text "$want" "$got"
}

# op_run_lines SKILL: SKILL.md の行のうち、「op run」で始まるものを出力する。
# 字下げと、Claude Code の入力欄で付ける先頭の「! 」は除く
# shellcheck disable=SC2329
op_run_lines() {
    sed -n 's/^[[:space:]]*\(! \)\{0,1\}\(op run.*\)$/\2/p' "$DOTPATH/claude/skills/$1/SKILL.md"
}

# expected_examples SKILL: SKILL.md にあるべき op run のコマンド例
# 利用者がそのまま貼り付けて、sandbox の外で実行する。次の形から外れたら気付けるよう、行全体を比べる。
#   1 行で完結する。python3 に -I を付ける。固定の部分の $HOME は二重引用符で、
#   Claude が埋める値はいつも単一引用符で囲む。出力先（-o）を省略しない。
# shellcheck disable=SC2329
expected_examples() {
    case "$1" in
        gen-image) cat <<'LIST'
op run --env-file="$HOME/.claude/ai.env" -- python3 -I "$HOME/.claude/skills/gen-image/gen_image.py" '<prompt>' -o '<output.png>'
op run --env-file="$HOME/.claude/ai.env" -- python3 -I "$HOME/.claude/skills/gen-image/gen_image.py" 'make the sky purple' -i '<input.png>' -o '<output.png>'
op run --env-file="$HOME/.claude/ai.env" -- python3 -I "$HOME/.claude/skills/gen-image/gen_image.py" '<prompt>' -o '<output.png>' --backend 'openrouter' -m 'black-forest-labs/flux.2-pro'
LIST
            ;;
        review-image) cat <<'LIST'
op run --env-file="$HOME/.claude/ai.env" -- python3 -I "$HOME/.claude/skills/review-image/describe_image.py" '<image.png>' -p 'Critique this UI'\''s accessibility and visual hierarchy'
op run --env-file="$HOME/.claude/ai.env" -- python3 -I "$HOME/.claude/skills/review-image/describe_image.py" '<image.png>' --backend 'openrouter' -m 'anthropic/claude-sonnet-4.5'
LIST
            ;;
    esac
}

# same_examples SKILL: コマンド例が、期待する行と順序も含めて一致する
# shellcheck disable=SC2329
same_examples() {
    same_text "$(expected_examples "$1")" "$(op_run_lines "$1")"
}

e_header "ST-01: JSON として正しい"
check "単一の JSON オブジェクトである" is_single_object
if [ "$ERR" -ne 0 ]; then
    e_failure "settings.json を読めないため、残りの検査は実行しません"
    exit "$ERR"
fi

e_header "ST-02: permissions.allow"
check "allow が期待する 29 件と一致する" same_list expected_allow .permissions.allow

e_header "ST-03: permissions.ask"
check "ask が期待する 9 件と一致する" same_list expected_ask .permissions.ask

e_header "ST-04: permissions.deny"
check "deny の規則が 1 件も減っていない" has_all_deny
# パスを指定した Write(...) は照合に使われない。Edit(...) と書く
check "Write( で始まる規則が無い" is_true \
    '[.permissions | (.allow, .ask, .deny)[] | select(startswith("Write("))] == []'

e_header "ST-05: sandbox の有効化"
check "sandbox.enabled が true" is_true '.sandbox.enabled == true'
check "sandbox.allowUnsandboxedCommands が false" is_true '.sandbox.allowUnsandboxedCommands == false'
check "sandbox.autoAllowBashIfSandboxed が未設定か false" is_true \
    '.sandbox.autoAllowBashIfSandboxed | . == null or . == false'

e_header "ST-06: sandbox 全体"
check "sandbox が期待する内容と完全に一致する" same_sandbox

# コマンド例を変えるときは、expected_examples も同じ PR で変える
e_header "ST-07: SKILL.md の op run のコマンド例"
check "gen-image のコマンド例 3 件が期待する内容と一致する" same_examples gen-image
check "review-image のコマンド例 2 件が期待する内容と一致する" same_examples review-image

# defaultMode や additionalDirectories のように、許可の範囲を変えるキーが足されたら気付けるようにする。
# 意図して足すときは、この一覧も同じ PR で変える
e_header "ST-08: permissions のキー"
check "permissions に想定外のキーが無い" is_true '(.permissions | keys) == ["allow", "ask", "deny"]'

# 実機の確認では、op は sandbox の中で自分の設定を読めずに失敗した。利用者が自分で実行する（02a-claude-settings.md 6.8 節）
e_header "ST-09: op run の規則"
check "op run を含む Bash の規則が無い" is_true \
    '[.permissions | (.allow, .ask, .deny)[] | select(startswith("Bash(") and contains("op run"))] == []'

if [ "$ERR" -eq 0 ]; then
    e_success "すべての権限設定のテストが成功しました"
else
    e_failure "一部の権限設定のテストが失敗しました"
fi
exit "$ERR"
