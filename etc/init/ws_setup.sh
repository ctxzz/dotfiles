#!/bin/bash
set -eu

###############################################################################
# ws / Cloud セットアップスクリプト
# - Google Drive（メールアドレス秘匿）
# - iCloud（Obsidian）
# - ws/local（ローカル専用）
###############################################################################

# Load vital library for logging
if [ -n "${DOTPATH:-}" ] && [ -f "$DOTPATH/etc/lib/vital.sh" ]; then
    . "$DOTPATH/etc/lib/vital.sh"
else
    # Fallback log functions if vital.sh is not available
    e_header() { printf "\n==> %s\n" "$*"; }
    e_success() { printf "✓ %s\n" "$*"; }
    e_failure() { printf "✗ %s\n" "$*" >&2; }
    e_warning() { printf "! %s\n" "$*"; }
fi

# リポジトリの中に書き込まないための判定（is_inside_repo）。DOTPATH が無い単独の実行でも
# 使えるよう、このスクリプトの場所から探す
REPO="$(unset CDPATH; cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO/etc/lib/config_file.sh"

# Set up error trap after e_failure is defined
trap 'e_failure "An error occurred. Exiting."; exit 1' ERR INT

# ===== 設定 =====
GD_PREFIX="GoogleDrive-omata"   # ここまでなら公開OK
WS_DIR="$HOME/ws"
CLOUD_DIR="$HOME/Cloud"

ICLOUD_ROOT="$HOME/Library/Mobile Documents"
OBSIDIAN_REAL="$ICLOUD_ROOT/iCloud~md~obsidian/Documents"

GD_MYDRIVE_REL="My Drive"
GD_DOCUMENT_REL="01document"
GD_SLIDE_REL="03slide"
GD_PAPER_REL="02thesis"
GD_NOTE_REL="06note"

LOCAL_DIR="$WS_DIR/local"
LOCAL_ASSETS_DIR="$LOCAL_DIR/assets"
LOCAL_SANDBOX_DIR="$LOCAL_DIR/sandbox"
LOCAL_WORK_DIR="$LOCAL_DIR/work"
LOCAL_WORK_HAMA_MED_DIR="$LOCAL_WORK_DIR/hama-med"
LOCAL_WORK_SHIZUOKA_DIR="$LOCAL_WORK_DIR/shizuoka"
# =================

# Track skipped symlinks for reporting
SKIPPED_SYMLINKS=()

die() { 
    e_failure "$*"
    exit 1
}

ensure_dir() {
    if [ ! -d "$1" ]; then
        if is_inside_repo "$1" "$REPO"; then
            e_warning "$1 はリポジトリの中を指しているか、場所を確認できないため、作成しません"
            return 0
        fi
        mkdir -p "$1"
        e_success "Created directory: $1"
    fi
}

# same_directory A B: A と B がどちらもディレクトリとして存在し、物理的な場所が同じなら 0
same_directory() {
    local a b
    a="$(unset CDPATH; cd -P "$1" 2>/dev/null && pwd -P)" || return 1
    b="$(unset CDPATH; cd -P "$2" 2>/dev/null && pwd -P)" || return 1
    [ "$a" = "$b" ]
}

ensure_symlink() {
    local target="$1"
    local linkpath="$2"

    if [ -L "$linkpath" ]; then
        # Already a symlink - check if it points to the correct target
        local current_target
        current_target="$(readlink "$linkpath")"
        # 相対パスのリンクなど、文字列が違っても同じ場所を指していれば正しいリンクとみなす
        if [ "$current_target" = "$target" ] || same_directory "$linkpath" "$target"; then
            e_success "Symlink already exists: $linkpath -> $current_target"
        else
            e_warning "Symlink exists but points to different target: $linkpath -> $current_target"
            e_warning "Expected: $target"
        fi
        return
    fi
    
    if [ -e "$linkpath" ]; then
        die "Path exists but is not a symlink: $linkpath"
    fi
    
    if is_inside_repo "${linkpath%/*}" "$REPO"; then
        e_warning "${linkpath%/*} はリポジトリの中を指しているか、場所を確認できないため、リンクを作成しません: $linkpath"
        return 0
    fi

    # Check if target exists before creating symlink
    if [ ! -e "$target" ]; then
        e_warning "Target does not exist, skipping symlink creation: $target"
        SKIPPED_SYMLINKS+=("$linkpath (target: $target)")
        return 1
    fi
    
    ln -s "$target" "$linkpath"
    e_success "Created symlink: $linkpath -> $target"
    return 0
}

detect_google_drive_root() {
    local first_match

    # Find first matching directory
    # * だけを引用符の外に出す（HOME に空白があっても分割されない）。一致するものが
    # 無ければパターンの文字列がそのまま残るが、ディレクトリではないため、見つからない扱いになる
    for first_match in "$HOME/Library/CloudStorage/${GD_PREFIX}"*; do
        if [ -d "$first_match" ]; then
            printf '%s' "$first_match"
            return 0
        fi
    done

    # Not found
    return 1
}

main() {
    e_header "Setting up workspace (ws) and cloud directories"
    
    # Create base directories
    ensure_dir "$LOCAL_DIR"
    ensure_dir "$LOCAL_ASSETS_DIR"
    ensure_dir "$LOCAL_SANDBOX_DIR"
    ensure_dir "$LOCAL_WORK_DIR"
    ensure_dir "$LOCAL_WORK_HAMA_MED_DIR"
    ensure_dir "$LOCAL_WORK_SHIZUOKA_DIR"
    ensure_dir "$CLOUD_DIR"

    # Setup local workspace links
    # （保護のためにリンク先を作らなかった場合は、リンクも作らずに続ける）
    [ ! -d "$LOCAL_ASSETS_DIR" ] || ensure_symlink "$LOCAL_ASSETS_DIR" "$WS_DIR/assets"
    [ ! -d "$LOCAL_SANDBOX_DIR" ] || ensure_symlink "$LOCAL_SANDBOX_DIR" "$WS_DIR/sandbox"
    [ ! -d "$LOCAL_WORK_HAMA_MED_DIR" ] || ensure_symlink "$LOCAL_WORK_HAMA_MED_DIR" "$WS_DIR/hama-med"
    [ ! -d "$LOCAL_WORK_SHIZUOKA_DIR" ] || ensure_symlink "$LOCAL_WORK_SHIZUOKA_DIR" "$WS_DIR/shizuoka"
    
    # Detect and link Google Drive
    local gd_root=""
    if gd_root="$(detect_google_drive_root)"; then
        e_success "Detected Google Drive: $gd_root"
        ensure_symlink "$gd_root" "$CLOUD_DIR/GoogleDrive" || true
        
        # Setup Google Drive workspace links
        local gd_mydrive="$CLOUD_DIR/GoogleDrive/$GD_MYDRIVE_REL"
        if [ -d "$gd_mydrive" ]; then
            ensure_symlink "$gd_mydrive/$GD_DOCUMENT_REL" "$WS_DIR/document" || true
            ensure_symlink "$gd_mydrive/$GD_SLIDE_REL" "$WS_DIR/slide" || true
            ensure_symlink "$gd_mydrive/$GD_PAPER_REL" "$WS_DIR/paper" || true
            ensure_symlink "$gd_mydrive/$GD_NOTE_REL"  "$WS_DIR/note" || true
        else
            e_warning "Google Drive 'My Drive' not found: $gd_mydrive"
            e_warning "Files may still be downloading. Run this script again after sync completes."
        fi
    else
        e_warning "Google Drive for Desktop is not installed or not syncing yet"
        e_warning "This is normal for initial setup. After installing Google Drive:"
        e_warning "  1. Install: https://www.google.com/drive/download/"
        e_warning "  2. Sign in and wait for initial sync to complete"
        e_warning "  3. Re-run: bash ~/.dotfiles/etc/init/ws_setup.sh"
    fi
    
    # Setup iCloud symlink
    if [ -d "$ICLOUD_ROOT" ]; then
        ensure_symlink "$ICLOUD_ROOT" "$CLOUD_DIR/iCloud" || true
        
        # Setup Obsidian (iCloud)
        if [ -d "$OBSIDIAN_REAL" ]; then
            ensure_symlink "$OBSIDIAN_REAL" "$WS_DIR/obsidian" || true
        else
            e_warning "Obsidian iCloud directory not found: $OBSIDIAN_REAL"
            e_warning "This is normal if Obsidian is not installed yet. After installing:"
            e_warning "  1. Install Obsidian: https://obsidian.md/"
            e_warning "  2. Enable iCloud sync in Obsidian settings"
            e_warning "  3. Re-run: bash ~/.dotfiles/etc/init/ws_setup.sh"
        fi
    else
        e_warning "iCloud root directory not found: $ICLOUD_ROOT"
        e_warning "This is normal if iCloud Drive is not enabled. After enabling:"
        e_warning "  1. Enable iCloud Drive in System Settings → Apple ID → iCloud"
        e_warning "  2. Re-run: bash ~/.dotfiles/etc/init/ws_setup.sh"
    fi
    
    e_success "Workspace setup completed!"
    echo ""
    e_header "Workspace structure:"
    echo "  ~/ws/               # Main workspace (entry point)"
    echo "  ~/ws/document       # Google Drive - documents"
    echo "  ~/ws/slide          # Google Drive - slides"
    echo "  ~/ws/paper          # Google Drive - papers/thesis"
    echo "  ~/ws/note           # Google Drive - notes"
    echo "  ~/ws/obsidian       # iCloud - Obsidian vault"
    echo "  ~/ws/local/         # Local-only (not synced)"
    echo "  ~/ws/local/sandbox  # Experiments and temporary work"
    echo "  ~/ws/local/work     # Local work files"
    echo "  ~/ws/assets         # -> ~/ws/local/assets"
    echo "  ~/ws/sandbox        # -> ~/ws/local/sandbox"
    echo "  ~/ws/hama-med       # -> ~/ws/local/work/hama-med"
    echo "  ~/ws/shizuoka       # -> ~/ws/local/work/shizuoka"
    
    # Show summary of what needs to be done if cloud services are missing
    if [ -z "${gd_root:-}" ] || [ ! -d "$ICLOUD_ROOT" ] || [ ! -d "$OBSIDIAN_REAL" ] || [ "${#SKIPPED_SYMLINKS[@]}" -gt 0 ]; then
        echo ""
        e_header "Note: Some cloud services are not available yet"
        if [ -z "${gd_root:-}" ]; then
            echo "  - Google Drive: Install and sync, then re-run setup"
        fi
        if [ ! -d "$ICLOUD_ROOT" ]; then
            echo "  - iCloud Drive: Enable in System Settings, then re-run setup"
        fi
        if [ ! -d "$OBSIDIAN_REAL" ]; then
            echo "  - Obsidian (iCloud): Install and enable iCloud, then re-run setup"
        fi
        if [ "${#SKIPPED_SYMLINKS[@]}" -gt 0 ]; then
            echo ""
            echo "Skipped symlinks (targets do not exist yet):"
            for skipped in "${SKIPPED_SYMLINKS[@]}"; do
                printf '  - %s\n' "$skipped"
            done
        fi
        echo ""
        echo "You can continue using ~/ws/local for now and set up cloud sync later."
        echo "Re-run this script after cloud services are installed and synced:"
        echo "  bash ~/.dotfiles/etc/init/ws_setup.sh"
    fi
}

main "$@"
