#!/bin/bash
# 単独で実行する: 途中で止めたときの動き、プロセスが残らないこと、時間切れを確かめるため（IN-05、IN-09、RS-04、PT-01 〜 PT-04）

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh

ERR=0
export ERR
#
# -- END

# run_integration_test.sh の、負荷によって結果が変わりうる検査。残りは、run_integration_test.sh がほかのファイルと並行に実行する
bash "$DOTPATH/etc/test/run_integration_test.sh" in05 in09 rs04 pt01 || ERR=1

if [ "$ERR" -eq 0 ]; then
    e_success "すべての検査が成功しました"
else
    e_failure "一部の検査が失敗しました"
fi
exit "$ERR"
