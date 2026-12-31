#!/bin/bash
# 単独で実行する: 応答しないコマンドを打ち切る時間の、上限を確かめるため（T-20、T-30）

# -- START sh test
#
trap 'echo Error: $0: stopped; exit 1' ERR INT

. "$DOTPATH"/etc/lib/vital.sh

ERR=0
export ERR
#
# -- END

# doctor_test.sh の、時間の上限を確かめる検査。残りは、doctor_test.sh がほかのファイルと並行に実行する
bash "$DOTPATH/etc/test/doctor_test.sh" unit20 unit30 || ERR=1
# T-30 は、HOME も make も使わない
bash "$DOTPATH/etc/test/doctor_makeflags_test.sh" unit20 || ERR=1

if [ "$ERR" -eq 0 ]; then
    e_success "すべての検査が成功しました"
else
    e_failure "一部の検査が失敗しました"
fi
exit "$ERR"
