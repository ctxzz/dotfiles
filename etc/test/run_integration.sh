#!/bin/bash
# 冪等性と起動の統合テストの入口（make test-integration）。
# 使い捨てのコンテナの中で make deploy と make init を 2 回実行し、zsh と Neovim を起動する。
# 設計: docs/design/03c-integration-tests.md
#
# - 対象は、HEAD のコミット済みの内容である（container_context.sh）。
# - 引数は無い。Podman が要る。ネットワークに接続する。
# - ホストの環境変数（トークンとプロキシを含む）、ファイル、権限を、コンテナに渡さない。
#   --env、--volume、--mount、--privileged などを足さないこと。podman は、既定でプロキシの
#   環境変数を引き継ぐので、build と run の両方に --http-proxy=false を付ける。
# - 出力は、画面と、ホストの一時ディレクトリのファイルの両方に出す。

set -u

DOTPATH="$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)" || exit 1
IMAGE_NAME="localhost/dotfiles-integration"
DEFINITION="etc/test/integration/Containerfile"
# 同じ利用者の実行どうしで共有するので、TMPDIR には置かない
LOCK_DIR="/tmp/dotfiles-integration-lock.$UID"
LOCK_WAIT=""  # 排他を待っている perl の番号
CLOCK_LIMIT=60  # 許す時計のずれ（秒）
LOG=""

fail() {
    printf 'error: %s\n' "$1" >&2
    exit "${2:-1}"
}

# run_logged CMD...: CMD の出力を、画面と LOG の両方に出す。CMD の終了コードを返す。
# 9 番（lock_images）は渡さない。入口が強制終了されたあとに残った podman が、排他を持ち続けないようにする
run_logged() {
    local status
    "$@" 2>&1 9>&- | tee -a "$LOG" 9>&-
    status=("${PIPESTATUS[@]}")
    [ "${status[0]}" -eq 0 ] || return "${status[0]}"
    # 出力を保存できなかったときも、成功にしない
    [ "${status[1]}" -eq 0 ] || return 1
}

finish_failed() {
    printf '\n%s（終了コード %s）\n' "$1" "$2"
    printf '出力の全体: %s\n' "$LOG"
    exit "$2"
}

# lock_images: イメージのビルドから片付けの終わりまでを、同時に 1 つの実行だけにする。
# 重なると、互いのイメージを消して 1 つも残らないことや、始める前のイメージが消えることがある。
# macOS には flock コマンドが無いので、perl で 9 番にロックを掛ける。ロックは 9 番を開いている間だけ有効で、
# 入口が終われば（強制終了でも）外れる。片付けの途中なら、片付けが終わったときに外れる
lock_images() {
    command -v perl > /dev/null 2>&1 || fail "perl がありません。同時の実行を排他にするために使います"
    mkdir -m 0700 "$LOCK_DIR" 2> /dev/null || :
    # /tmp は誰でも書けるので、ほかの利用者が先に作ったものやリンクは使わない
    if [ -L "$LOCK_DIR" ] || [ ! -d "$LOCK_DIR" ] || [ ! -O "$LOCK_DIR" ]; then
        fail "排他のためのディレクトリを使えません: $LOCK_DIR"
    fi
    exec 9>> "$LOCK_DIR/lock" || fail "排他のためのファイルを開けません: $LOCK_DIR/lock"
    # 2 は LOCK_EX、4 は LOCK_NB
    if env LC_ALL=C perl -e 'open(my $l, ">>&=", 9) or exit 1; exit(flock($l, 2 | 4) ? 0 : 1)'; then
        return 0
    fi
    echo "別の統合テストが実行中です。終わるのを待ちます（Ctrl-C で中止できます）"
    # 裏で待つのは、待っているあいだもシグナルを受け取るためである
    env LC_ALL=C perl -e 'open(my $l, ">>&=", 9) or exit 1; exit(flock($l, 2) ? 0 : 1)' &
    LOCK_WAIT=$!
    wait "$LOCK_WAIT" || fail "排他のロックを取れませんでした"
    LOCK_WAIT=""
}

# is_time VALUE: VALUE が、計算に使える UNIX の時刻（秒）である
is_time() {
    case "$1" in
        "" | 0* | *[!0123456789]*) return 1 ;;
    esac
    [ "${#1}" -le 12 ]
}

# readable_time SECONDS: 60 秒以上の長さを、読みやすい形で出力する。分より下は四捨五入する
readable_time() {
    local minutes=$((($1 + 30) / 60)) text="約"
    [ "$minutes" -lt 1440 ] || text="$text $((minutes / 1440)) 日"
    [ "$((minutes % 1440 / 60))" -eq 0 ] || text="$text $((minutes % 1440 / 60)) 時間"
    [ "$((minutes % 60))" -eq 0 ] || text="$text $((minutes % 60)) 分"
    printf '%s\n' "$text"
}

# check_clock: コンテナの時計を、ホストの時計と比べる。CLOCK_LIMIT 秒を超えてずれていたら、ここで終わる。
# Mac がスリープすると、Podman の仮想マシンの時計が遅れたままになることがある。そのまま実行すると、
# 証明書の検証などが、時計とは分かりにくい形で失敗する。時計を直す処理は、ここでは行わない。
# 読めなかったときは、警告だけにして続ける
check_clock() {
    local before now after rc=0 skew=0 direction="遅れています"
    # 時刻を出力してから失敗した場合も、その時刻は使わない（空にして、読めなかったものとして扱う）
    before="$(date -u +%s)" || before=""
    # 読んだ値だけを使うよう、podman の警告などは LOG にだけ書く。9 番（排他）は渡さない
    now="$(podman run --rm --pull=never --http-proxy=false --name "dotfiles-integration-clock-$$" \
        "$IMAGE" date -u +%s 2>> "$LOG" 9>&-)" || rc=$?
    after="$(date -u +%s)" || after=""
    printf 'コンテナの時計: %s（ホスト: %s から %s、終了コード %s）\n' "$now" "$before" "$after" "$rc" >> "$LOG" || exit 1
    if [ "$rc" -ne 0 ] || ! is_time "$now" || ! is_time "$before" || ! is_time "$after"; then
        run_logged echo "警告: コンテナの時計を読めませんでした。時計を確かめずに続けます（統合テストの結果には影響しません）" || exit 1
        return 0
    fi
    # podman の呼び出しにかかった時間をずれと取り違えないよう、呼び出しの前から後までの間なら、ずれは 0 とする
    if [ "$now" -lt "$before" ]; then
        skew=$((before - now))
    elif [ "$now" -gt "$after" ]; then
        skew=$((now - after)); direction="進んでいます"
    fi
    if [ "$skew" -le "$CLOCK_LIMIT" ]; then
        run_logged echo "コンテナの時計を確かめました（ホストとのずれ: $skew 秒）" || exit 1
        return 0
    fi
    run_logged cat <<END || exit 1

コンテナの時計が、ホストの時計より $skew 秒（$(readable_time "$skew")）${direction}
直し方（macOS）: podman machine stop のあとに podman machine start を実行してから、もう一度実行してください
詳しくは、docs/troubleshooting.md の「統合テストが時計のずれで止まったとき」を見てください
END
    finish_failed "コンテナの時計がずれているので、統合テストを実行しませんでした" 1
}

# remove_old_images: 前の実行が残したイメージを消し、今回のものだけを残す。
# 消すのは IMAGE_NAME のタグだけである。強制はしないので、コンテナが使っているものは残る。
# 失敗しても、統合テストの結果は変えない。9 番（排他）は、この関数だけが持ち、podman には渡さない
remove_old_images() {
    local names name
    if ! names="$(podman image ls --format '{{.Repository}}:{{.Tag}}' 2> /dev/null 9>&-)"; then
        echo "古いイメージを調べられませんでした（統合テストの結果には影響しません）"
        return 0
    fi
    while IFS= read -r name; do
        case "$name" in
            "$IMAGE" | "$IMAGE_NAME:<none>") continue ;;
            "$IMAGE_NAME":*) ;;
            *) continue ;;
        esac
        if podman image rm "$name" > /dev/null 2>&1 < /dev/null 9>&-; then
            echo "古いイメージを消しました: $name"
        else
            echo "古いイメージを消せませんでした（統合テストの結果には影響しません）: $name"
        fi
    done <<< "$names"
}

[ "$#" -eq 0 ] || fail "引数は使えません: $*"

if ! command -v podman > /dev/null 2>&1; then
    fail "podman がありません。Podman を導入してから、make test-integration を実行してください"
fi
if ! podman info > /dev/null 2>&1; then
    echo "macOS では、podman machine start で Podman machine を起動してください。" >&2
    fail "podman を使えません（podman info が失敗しました）"
fi

# シグナルにも trap を置くのは、実行中の podman が終わるのを待ってから、一時ディレクトリを消すためである
. "$DOTPATH/etc/test/container_context.sh"
trap '[ -z "$LOCK_WAIT" ] || kill "$LOCK_WAIT" 2> /dev/null; context_cleanup || exit 1' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

context_prepare "$DOTPATH" || exit 1
context_check_file "$CONTEXT_DIR" "$DEFINITION" || exit 1
# 同時に実行しても、別のコミットのイメージを使わない
IMAGE="$IMAGE_NAME:$CONTEXT_COMMIT"
lock_images

log_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-integration.XXXXXXXX")" || fail "一時ディレクトリを作れません"
LOG="$log_dir/integration.log"

run_logged printf 'コミットのハッシュ: %s\n\n==> イメージをビルド中...\n' "$CONTEXT_COMMIT" || exit 1
rc=0
run_logged podman build --http-proxy=false -t "$IMAGE" -f "$CONTEXT_DIR/$DEFINITION" "$CONTEXT_DIR" || rc=$?
[ "$rc" -eq 0 ] || finish_failed "イメージを作れませんでした" "$rc"
check_clock

run_logged printf '\n==> 統合テストを実行中...\n' || exit 1
# ビルドの出力を結果と取り違えないよう、ここから後だけを判定に使う
built="$(wc -c < "$LOG")" || exit 1
# --pull=never: イメージが無くなっていたら、取得しようとせずに失敗する
run_logged podman run --rm --pull=never --http-proxy=false --name "dotfiles-integration-$$" "$IMAGE" || rc=$?
last="$(tail -c "+$((built + 1))" "$LOG" | grep '^統合テストの結果: ' | tail -n 1)"
echo ""
# run_logged と違い、片付けには 9 番（排他）を渡す。入口だけが強制終了されても、片付けが終わるまで排他を保つ
remove_old_images 2>&1 | tee -a "$LOG" 9>&- || :
[ "$rc" -eq 0 ] || finish_failed "統合テストは失敗しました" "$rc"
# コンテナが、確認を最後まで行わずに 0 で終わった場合を、成功にしない
[ "$last" = "統合テストの結果: 成功" ] || finish_failed "統合テストは失敗しました。最後まで実行されていません" 1

printf '\n統合テストは成功しました\n出力の全体: %s\n' "$LOG"
