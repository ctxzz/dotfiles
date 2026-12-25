#!/bin/bash

# -- START sh test
#
trap 'echo Error: $0: $LINENO: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/test_lib.sh
. "$DOTPATH"/etc/test/shellcheck_lib.sh
. "$DOTPATH"/etc/test/shellcheck_targets.sh

ERR=0
export ERR
#
# -- END

# シェルチェックの実行
unit1() {
    test_require shellcheck "ShellCheck による静的解析" || return 0

    # チェック対象のファイル（etc/test/shellcheck_targets.sh で定義）
    # （macOS 標準の bash 3.2 には mapfile が無いため read で読む）
    local files=() f
    while IFS= read -r f; do files+=("$f"); done < <(list_shellcheck_targets)

    e_header "シェルスクリプトのチェックを開始します"

    local total_files=0
    local error_files=0
    local warning_files=0

    for file in "${files[@]}"; do
        if [ ! -f "$file" ]; then
            continue
        fi

        total_files=$((total_files + 1))
        # 標準エラーの指摘を先に、判定の 1 語を最後に受け取る
        local output verdict nl=$'\n'
        output="$(shellcheck_judge "$file" 2>&1)" || output=""
        verdict="${output##*"$nl"}"
        case "$verdict" in
            ok)
                e_success "$file" | e_indent
                continue
                ;;
            warning)
                e_warning "$file" | e_indent
                warning_files=$((warning_files + 1))
                ;;
            error)
                e_failure "$file" | e_indent
                error_files=$((error_files + 1))
                ERR=1
                ;;
            *)
                e_failure "${file}（ShellCheck が正常に終了しませんでした: ${verdict:-判定なし}）" | e_indent
                error_files=$((error_files + 1))
                ERR=1
                ;;
        esac
        # 指摘の詳細を表示（最後の行は判定）
        printf '%s\n' "${output%"$verdict"}" | e_indent 8
    done

    # 結果の集計
    e_header "チェック結果の集計"
    echo "総ファイル数: $total_files"
    echo "エラーファイル数: $error_files"
    echo "警告ファイル数: $warning_files"

    if [ "$error_files" -eq 0 ] && [ "$warning_files" -eq 0 ]; then
        e_success "すべてのファイルが問題ありません"
    else
        if [ "$error_files" -gt 0 ]; then
            e_failure "$error_files 個のファイルにエラーがあります"
        fi
        if [ "$warning_files" -gt 0 ]; then
            e_warning "$warning_files 個のファイルに警告があります"
        fi
    fi
}

# zsh スクリプトの構文チェック（ShellCheck は zsh 非対応のため zsh -n を使う）
unit2() {
    test_require zsh "zsh スクリプトの構文チェック" || return 0

    e_header "zsh スクリプトの構文チェックを開始します"

    local file output
    while IFS= read -r file; do
        if output=$(zsh -n "$file" 2>&1); then
            e_success "$file" | e_indent
        else
            e_failure "$file" | e_indent
            echo "$output" | e_indent 8
            ERR=1
        fi
    done < <(list_zsh_targets)
}

# 自動修正（ソースを書き換える）は make lint-fix（etc/test/shellcheck_fix.sh）に分離。
# make test は読み取り専用に保つ。

# メイン処理
main() {
    unit1
    unit2
}

# メイン処理の実行
main
exit "$ERR"
