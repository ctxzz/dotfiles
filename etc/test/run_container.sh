#!/bin/bash
# Podman を使って dotfiles のコンテナテストを実行するスクリプト
#
# 使い方:
#   run_container.sh [OS] [--init]
#
# OS は、- で始まらない最初の引数である。オプションとの順序は問わない。
# 知らないオプションと、2 つ目の OS は、エラーにする。
#
# OS 引数:
#   ubuntu   (default) Ubuntu 24.04
#   fedora             Fedora 39
#   arch               Arch Linux
#   macos              macOS 擬似テスト (uname=Darwin / brew モック)
#   windows            Windows 擬似テスト (uname=MSYS_NT / pwsh によるPS構文チェック)
#
# オプション:
#   --init   make init (パッケージインストール) も実行する
#
# イメージに写すのは、HEAD のコミット済みの内容だけである (container_context.sh)。
# 未コミットの変更と、追跡していないファイルは含まれない。

set -eu

DOTPATH="$(unset CDPATH; cd "$(dirname "$0")"/../.. && pwd)"
OS=""
OS_GIVEN="false"
RUN_INIT="false"
MOCK_OS=""
DISTRO=""

# 引数のパース
for arg in "$@"; do
    case "$arg" in
        --init) RUN_INIT="true" ;;
        -*)
            echo "Error: 不明なオプション: '$arg'" >&2
            exit 1
            ;;
        *)
            if [ "$OS_GIVEN" = "true" ]; then
                echo "Error: 余分な引数: '$arg'" >&2
                exit 1
            fi
            OS="$arg"
            OS_GIVEN="true"
            ;;
    esac
done
OS="${OS:-ubuntu}"

# OS → ベースイメージ / DISTRO / モック のマッピング
case "$OS" in
    ubuntu)
        BASE_IMAGE="ubuntu:24.04"
        DISTRO="ubuntu"
        ;;
    fedora)
        BASE_IMAGE="fedora:39"
        DISTRO="fedora"
        ;;
    arch)
        BASE_IMAGE="archlinux:latest"
        DISTRO="arch"
        ;;
    macos|darwin)
        BASE_IMAGE="ubuntu:24.04"
        DISTRO="ubuntu"
        MOCK_OS="macos"
        ;;
    windows|win)
        BASE_IMAGE="ubuntu:24.04"
        DISTRO="ubuntu"
        MOCK_OS="windows"
        ;;
    *)
        echo "Error: 不明な OS 指定: '$OS'"
        echo "  使用可能: ubuntu, fedora, arch, macos, windows"
        exit 1
        ;;
esac

IMAGE_NAME="dotfiles-test-${OS}"

# Podman のインストール確認
if ! command -v podman > /dev/null 2>&1; then
    echo "Error: podman がインストールされていません。"
    echo "  macOS: brew install podman"
    echo "  Ubuntu/Debian: sudo apt install podman"
    echo "  Fedora: sudo dnf install podman"
    exit 1
fi

# Podman machine の起動確認 (macOS ホストのみ)
if [[ "$(uname)" == "Darwin" ]]; then
    if ! podman info > /dev/null 2>&1; then
        echo "==> Podman machine を起動しています..."
        podman machine start
    fi
fi

# イメージに写すファイルを、一時ディレクトリに用意する。どの終わり方でも消す。
# シグナルにも trap を置くのは、実行中の podman が終わるのを待ってから消すためである
. "$DOTPATH/etc/test/container_context.sh"
trap 'context_cleanup || exit 1' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

echo "=================================================="
if [ -n "$MOCK_OS" ]; then
    echo " OS: $OS  [擬似テスト / MOCK_OS=$MOCK_OS]"
    echo " ベースイメージ: $BASE_IMAGE (Linux コンテナ内で OS をモック)"
else
    echo " OS: $OS  ($BASE_IMAGE)"
fi
echo " RUN_INIT: $RUN_INIT"
echo "=================================================="
context_prepare "$DOTPATH" || exit 1
context_check_file "$CONTEXT_DIR" Containerfile || exit 1
echo ""

echo "==> イメージをビルド中..."
podman build \
    --format docker \
    --build-arg BASE_IMAGE="$BASE_IMAGE" \
    --build-arg DISTRO="$DISTRO" \
    --build-arg RUN_INIT="$RUN_INIT" \
    --build-arg MOCK_OS="$MOCK_OS" \
    -t "$IMAGE_NAME" \
    -f "$CONTEXT_DIR/Containerfile" \
    "$CONTEXT_DIR"

echo ""
echo "==> コンテナテストを実行中..."
podman run --rm \
    --name "dotfiles-test-${OS}-$$" \
    "$IMAGE_NAME"

echo ""
echo "==> テスト完了 ($OS)"
