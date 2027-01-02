#!/bin/bash
# dotfiles: make deploy が張るリンクとリポジトリの状態（01-doctor.md 12.2 節）

# DOT-07: ~/.claude の状態。引数は claude_home_state の結果
dotfiles_claude_home() {
    local phys
    phys="$(cd -P "$HOME/.claude" 2>/dev/null && pwd -P)" || phys=""
    phys="$(doc_tilde "$phys")"
    case "$1" in
        dir) doc_pass "~/.claude" "実ディレクトリ" ;;
        absent) doc_skip "~/.claude" "Claude Code が未使用" ;;
        inside)
            doc_warn "~/.claude がリポジトリ内を指しています" "$phys" \
                "Claude Code の状態がリポジトリの中にあります。docs/migration-claude-dir.md の「~/.claude の移行」を参照してください"
            ;;
        outside)
            doc_pass "~/.claude" "リポジトリ外へのリンク"
            doc_info "~/.claude のリンク先" "$phys"
            ;;
        *)
            doc_warn "~/.claude が壊れたリンク、またはディレクトリではありません" "" \
                "~/.claude のリンク先を確認してください"
            ;;
    esac
}

# DOT-08: ~/.claude/hooks の状態。引数は claude_hooks_state の結果
# 無いときは、hook のリンクの判定（DOT-03）が make deploy を案内する。
dotfiles_claude_hooks() {
    local title
    case "$1" in
        dir) doc_pass "~/.claude/hooks" "実ディレクトリ"; return 0 ;;
        absent) return 0 ;;
        link) title="~/.claude/hooks がリンクです" ;;
        *) title="~/.claude/hooks がディレクトリではありません" ;;
    esac
    doc_warn "$title" "" \
        "この状態では hook のスクリプトが配置されず、Claude Code の hook は何も実行しません。実ディレクトリに変えてから make deploy を実行してください"
}

# DOT-02, DOT-03
# 引数は claude_home_state と claude_hooks_state の結果。
# inside と broken では make deploy が ~/.claude/ 配下のリンクを張らないため、その判定
# （と DOT-04、DOT-08）を 1 件の SKIP にまとめる。
# ~/.claude/hooks がリンクなどのときも hook のリンクは張られないため、DOT-08 だけで報告する。
dotfiles_links() {
    local claude_state="$1" hooks_state="$2" links rc=0 kind src dst state shown total=0 ok=0 fails=0 skill_conflicts=0
    links="$(make -s --no-print-directory -C "$DOTPATH" list-links 2>/dev/null)" || rc=$?
    if [ "$rc" -ne 0 ] || [ -z "$links" ]; then
        doc_fail "リンク対象の一覧を取得できません（make list-links）" "" "make が必要です"
        doc_skip "リンク" "リンク対象の一覧がないため確認できません"
        return 0
    fi

    while IFS=$'\t' read -r kind src dst; do
        case "$claude_state:$dst" in
            "inside:$HOME/.claude/"*|"broken:$HOME/.claude/"*) continue ;;
        esac
        case "$hooks_state:$dst" in
            "link:$HOME/.claude/hooks/"*|"other:$HOME/.claude/hooks/"*) continue ;;
        esac
        total=$((total + 1))
        shown="$(doc_tilde "$dst")"
        state="$(link_state "$src" "$dst")"
        case "$state" in
            ok)
                ok=$((ok + 1))
                doc_info "リンク" "$shown"
                ;;
            missing)
                fails=$((fails + 1))
                doc_fail "リンクがありません" "$shown" "make deploy"
                ;;
            broken)
                fails=$((fails + 1))
                doc_fail "リンクが壊れています" "$shown" "make deploy（リンクを張り直します）"
                ;;
            foreign)
                fails=$((fails + 1))
                doc_fail "リンク先が異なります" "$shown -> $(doc_tilde "$(readlink "$dst")")" \
                    "別の場所を指しています。意図したものでなければ make deploy"
                ;;
            conflict)
                if [ "$kind" = "skill" ]; then
                    # make deploy は同名の実ディレクトリがあればリンクしないため、
                    # リポジトリ側の skill が使われないままになる
                    skill_conflicts=$((skill_conflicts + 1))
                    doc_warn "リポジトリの skill が使われていません" "$shown" \
                        "同名の実ディレクトリがあります。不要なら削除して make deploy"
                else
                    fails=$((fails + 1))
                    doc_fail "リンクではなく実ファイルがあります" "$shown" \
                        "make deploy（既存のファイルは .bak.<timestamp> に退避されます）"
                fi
                ;;
            *)
                fails=$((fails + 1))
                doc_fail "リンク元がありません" "$(doc_tilde "$src")" "リポジトリ側のファイルがありません"
                ;;
        esac
    done < <(printf '%s\n' "$links")

    if [ "$fails" -gt 0 ]; then
        doc_info "リンク" "$total 件中 $ok 件が正常"
    elif [ "$skill_conflicts" -gt 0 ]; then
        doc_pass "リンク" "$total 件中 $ok 件が正常"
    else
        doc_pass "リンク" "$total 件すべて正常"
    fi
}

# DOT-04
dotfiles_skills_dir() {
    if [ -d "$HOME/.claude/skills" ] && [ ! -L "$HOME/.claude/skills" ]; then
        doc_pass "~/.claude/skills" "実ディレクトリ"
    else
        doc_warn "~/.claude/skills が実ディレクトリではありません" "" \
            "~/.claude/skills は実ディレクトリである必要があります（make deploy は個別の skill だけをリンクします）"
    fi
}

# DOT-05
dotfiles_submodules() {
    local out rc=0 line path repo
    repo="$(doc_tilde "$DOTPATH")"
    out="$(GIT_OPTIONAL_LOCKS=0 git -C "$DOTPATH" submodule status 2>/dev/null)" || rc=$?
    if [ "$rc" -ne 0 ]; then
        doc_skip "submodule" "状態を取得できません"
        return 0
    fi
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        # 形式: <記号><コミット> <パス> [(describe)]
        path="${line#?}"
        path="${path#* }"
        path="${path%% (*}"
        case "$line" in
            " "*) doc_pass "submodule" "$path" ;;
            -*)   doc_warn "submodule が初期化されていません" "$path" "git -C $repo submodule update --init" ;;
            *)    doc_warn "submodule が記録と一致しません" "$path" \
                    "記録されたコミットと異なります。git -C $repo submodule update で戻せます" ;;
        esac
    done < <(printf '%s\n' "$out")
}

# DOT-06
dotfiles_repo_info() {
    local branch hash changes state="未コミットの変更なし"
    branch="$(GIT_OPTIONAL_LOCKS=0 git -C "$DOTPATH" rev-parse --abbrev-ref HEAD 2>/dev/null)" || branch="?"
    hash="$(GIT_OPTIONAL_LOCKS=0 git -C "$DOTPATH" rev-parse --short HEAD 2>/dev/null)" || hash="?"
    if ! changes="$(GIT_OPTIONAL_LOCKS=0 git -C "$DOTPATH" status --porcelain 2>/dev/null)"; then
        state="変更の有無は不明"
    elif [ -n "$changes" ]; then
        state="未コミットの変更あり"
    fi
    doc_info "リポジトリ" "$(doc_tilde "$DOTPATH")（${branch} ${hash}、${state}）"
}

check_dotfiles() {
    local claude_state hooks_state
    if is_win; then
        doc_skip "リンク" "Windows ネイティブの deploy は未対応"
    else
        claude_state="$(claude_home_state "$HOME/.claude" "$DOTPATH")"
        dotfiles_claude_home "$claude_state"
        hooks_state="$(claude_hooks_state "$HOME/.claude/hooks")"
        dotfiles_links "$claude_state" "$hooks_state"
        case "$claude_state" in
            inside|broken) doc_skip "~/.claude/ 配下のリンク" "~/.claude の状態を先に解消してください" ;;
            *)
                dotfiles_skills_dir
                dotfiles_claude_hooks "$hooks_state"
                ;;
        esac
    fi

    if [ ! -e "$DOTPATH/.git" ]; then
        doc_skip "submodule、リポジトリの状態" ".git がありません"
    elif ! has git; then
        doc_skip "submodule、リポジトリの状態" "git がありません"
    else
        dotfiles_submodules
        doc_is_verbose && dotfiles_repo_info
    fi
    return 0
}
