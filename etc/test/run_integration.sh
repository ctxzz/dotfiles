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

DOTPATH="$(cd "$(dirname "$0")"/../.. && pwd)" || exit 1
IMAGE_NAME="localhost/dotfiles-integration"
DEFINITION="etc/test/integration/Containerfile"
LOG=""

fail() {
    printf 'error: %s\n' "$1" >&2
    exit "${2:-1}"
}

# run_logged CMD...: CMD の出力を、画面と LOG の両方に出す。CMD の終了コードを返す
run_logged() {
    local status
    "$@" 2>&1 | tee -a "$LOG"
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

# remove_old_images: 前の実行が残したイメージを消し、今回のものだけを残す。
# 消すのは IMAGE_NAME のタグだけである。強制はしないので、別の実行のコンテナが使っているものは残る。
# 失敗しても、統合テストの結果は変えない
remove_old_images() {
    local names name
    if ! names="$(podman image ls --format '{{.Repository}}:{{.Tag}}' 2> /dev/null)"; then
        echo "古いイメージを調べられませんでした（統合テストの結果には影響しません）"
        return 0
    fi
    while IFS= read -r name; do
        case "$name" in
            "$IMAGE" | "$IMAGE_NAME:<none>") continue ;;
            "$IMAGE_NAME":*) ;;
            *) continue ;;
        esac
        if podman image rm "$name" > /dev/null 2>&1 < /dev/null; then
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
trap 'context_cleanup || exit 1' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

context_prepare "$DOTPATH" || exit 1
context_check_file "$CONTEXT_DIR" "$DEFINITION" || exit 1
# 同時に実行しても、別のコミットのイメージを使わない
IMAGE="$IMAGE_NAME:$CONTEXT_COMMIT"

log_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-integration.XXXXXXXX")" || fail "一時ディレクトリを作れません"
LOG="$log_dir/integration.log"

run_logged printf 'コミットのハッシュ: %s\n\n==> イメージをビルド中...\n' "$CONTEXT_COMMIT" || exit 1
rc=0
run_logged podman build --http-proxy=false -t "$IMAGE" -f "$CONTEXT_DIR/$DEFINITION" "$CONTEXT_DIR" || rc=$?
[ "$rc" -eq 0 ] || finish_failed "イメージを作れませんでした" "$rc"

run_logged printf '\n==> 統合テストを実行中...\n' || exit 1
# ビルドの出力を結果と取り違えないよう、ここから後だけを判定に使う
built="$(wc -c < "$LOG")" || exit 1
# --pull=never: イメージが無くなっていたら、取得しようとせずに失敗する
run_logged podman run --rm --pull=never --http-proxy=false --name "dotfiles-integration-$$" "$IMAGE" || rc=$?
last="$(tail -c "+$((built + 1))" "$LOG" | grep '^統合テストの結果: ' | tail -n 1)"
echo ""
run_logged remove_old_images || :
[ "$rc" -eq 0 ] || finish_failed "統合テストは失敗しました" "$rc"
# コンテナが、確認を最後まで行わずに 0 で終わった場合を、成功にしない
[ "$last" = "統合テストの結果: 成功" ] || finish_failed "統合テストは失敗しました。最後まで実行されていません" 1

printf '\n統合テストは成功しました\n出力の全体: %s\n' "$LOG"
