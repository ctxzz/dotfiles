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

# run_check PYTHON LABEL: skills_image_check.py を PYTHON で実行する（DOTPATH を環境変数で受け取る）
run_check() {
    export DOTPATH
    if PYTHONDONTWRITEBYTECODE=1 "$1" "$DOTPATH/etc/test/skills_image_check.py"; then
        e_success "$2が成功しました"
    else
        e_failure "$2が失敗しました"
        ERR=1
    fi
}

# 画像スキル（gen-image / review-image）のスモークテスト
unit1() {
    e_header "画像スキルのスモークテスト"

    test_require python3 "画像スキルのスモークテスト" || return 0
    run_check python3 "画像スキルのスモークテスト"
}

# macOS に付属の Python（古い版）でも動くことを確かめる。Command Line Tools が無いと、
# /usr/bin/python3 は導入を促す画面を出すので、入っている場合だけ実行する
unit2() {
    [ "$(uname)" = Darwin ] || return 0
    e_header "画像スキルのスモークテスト（/usr/bin/python3）"

    if ! xcode-select -p >/dev/null 2>&1; then
        test_skip "画像スキル（/usr/bin/python3）" "Command Line Tools がありません"
        return 0
    fi
    /usr/bin/python3 --version
    run_check /usr/bin/python3 "画像スキルのスモークテスト（/usr/bin/python3）"
}

# テストの実行
main() {
    unit1
    unit2

    if [ "$ERR" -eq 0 ]; then
        e_success "すべての画像スキルテストが成功しました"
    else
        e_failure "一部の画像スキルテストが失敗しました"
    fi
}

main
exit "$ERR"
