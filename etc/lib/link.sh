#!/bin/bash
# リンクの状態を判定する関数（etc/doctor と etc/test で共有）。source して使う。

# link_state SRC DST
# DST が SRC へのリンクとしてどの状態にあるかを 1 語で標準出力に返す。
# ファイルシステムは変更しない。戻り値は常に 0。
#   src_missing  SRC が存在しない
#   ok           DST は SRC へのリンク
#   broken       DST はリンクだが、リンク先が存在しない
#   foreign      DST はリンクだが、別の場所を指している
#   conflict     DST はリンクでない実ファイルまたは実ディレクトリ
#   missing      DST が存在しない
link_state() {
    local src="$1" dst="$2"

    if [ ! -e "$src" ]; then
        echo "src_missing"
    elif [ -L "$dst" ]; then
        # -ef は、DOTPATH がリンク経由のパス（macOS の /tmp など）で文字列が
        # 一致しなくても、実体が同じなら正常とみなすために使う
        if [ "$(readlink "$dst")" = "$src" ] || [ "$dst" -ef "$src" ]; then
            echo "ok"
        elif [ ! -e "$dst" ]; then
            echo "broken"
        else
            echo "foreign"
        fi
    elif [ -e "$dst" ]; then
        echo "conflict"
    else
        echo "missing"
    fi
    return 0
}
