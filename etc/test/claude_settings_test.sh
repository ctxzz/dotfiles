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

# claude/settings.json の permissions と sandbox の静的な検査。
# 番号（ST-NN）は docs/design/02a-claude-settings.md 4.2 節に対応する。
#
# 規則や sandbox の設定を意図して変えるときは、下の一覧も同じ PR で変える。
# このファイルは Claude Code を実行しないため、規則が実際にどう判定されるかは確かめない。

test_require jq "claude_settings_test.sh 全体" || exit "$ERR"

SETTINGS="$DOTPATH/claude/settings.json"

ok() { e_success "$1"; }
ng() { e_failure "$1"; ERR=1; }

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
Bash(op run --env-file=$HOME/.claude/ai.env -- python3 $HOME/.claude/skills/gen-image/gen_image.py *)
Bash(op run --env-file=$HOME/.claude/ai.env -- python3 $HOME/.claude/skills/review-image/describe_image.py *)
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

expected_deny_read() {
    cat <<'LIST'
~/.aws/credentials
~/.ssh
~/.gnupg
~/.netrc
~/.kube/config
~/.config/op
~/.docker/config.json
~/.zsh_history
LIST
}

expected_domains() {
    cat <<'LIST'
github.com
api.github.com
*.githubusercontent.com
*.npmjs.org
registry.yarnpkg.com
pypi.org
files.pythonhosted.org
generativelanguage.googleapis.com
openrouter.ai
LIST
}

# to_array: 標準入力の各行を要素とする、並べ替えた JSON の配列を出力する
to_array() {
    jq -Rn '[inputs] | sort'
}

# same_list EXPECTED_FUNC PATH: PATH の配列が、期待する一覧と過不足なく一致する（順序は問わない）
same_list() {
    local want got
    want="$("$1" | to_array)" || return 1
    got="$(jq "$2 | sort" "$SETTINGS")" || return 1
    if [ "$want" != "$got" ]; then
        # < が期待、> が実際
        diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | grep '^[<>]' | e_indent
        return 1
    fi
}

# is_true FILTER: settings.json に対する FILTER の結果が true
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

# check が名前で呼ぶ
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

e_header "ST-01: JSON として正しい"
check "単一の JSON オブジェクトである" is_single_object
if [ "$ERR" -ne 0 ]; then
    e_failure "settings.json を読めないため、残りの検査は実行しません"
    exit "$ERR"
fi

e_header "ST-02: permissions.allow"
check "allow が期待する 31 件と一致する" same_list expected_allow .permissions.allow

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

e_header "ST-06: sandbox の範囲"
check "filesystem.denyRead が期待する一覧と一致する" same_list expected_deny_read .sandbox.filesystem.denyRead
check "network.allowedDomains が期待する一覧と一致する" same_list expected_domains .sandbox.network.allowedDomains

if [ "$ERR" -eq 0 ]; then
    e_success "すべての権限設定のテストが成功しました"
else
    e_failure "一部の権限設定のテストが失敗しました"
fi
exit "$ERR"
