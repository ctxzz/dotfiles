#!/bin/bash

# -- START sh test
#

. "$DOTPATH"/etc/lib/vital.sh
. "$DOTPATH"/etc/test/deploy_helpers.sh

ERR=0
export ERR

# Set up error trap after ERR variable is defined
trap 'echo Error: $0: stopped; exit 1' ERR INT
#
# -- END

# ws_setup.sh を、一時 HOME に対して実行するテスト。
# ws_setup.sh の存在と構文は etc/test/init_static_test.sh が確かめる。
# 削除の対象は、あとから変わらない専用の変数で持つ（deploy_test.sh と同じ形）。
TEST_HOME="$(make_test_home)" || exit 1
readonly TEST_HOME

cleanup_workspace_test() {
    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi
}
trap cleanup_workspace_test EXIT

# Helper function to display script output on failure
show_output_on_failure() {
    local output="$1"
    echo "Script output:" >&2
    echo "$output" >&2
}

# ワークスペースディレクトリ構造のテスト（モック環境）
unit3() {
    e_header "ワークスペースディレクトリ構造のテスト（モック環境）"
    
    # テスト用の一時ディレクトリを作成
    local test_home
    new_tmp_dir; test_home="$NEW_DIR"
    
    # モック環境でスクリプトを実行
    e_header "モック環境でスクリプトを実行中..."
    local output
    if output=$(HOME="$test_home" bash "$DOTPATH/etc/init/ws_setup.sh" 2>&1); then
        e_success "スクリプトが正常に実行されました"
        
        # 基本ディレクトリの確認
        if [ -d "$test_home/ws/local" ]; then
            e_success "~/ws/local が作成されました"
        else
            e_failure "~/ws/local が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi
        
        if [ -d "$test_home/ws/local/sandbox" ]; then
            e_success "~/ws/local/sandbox が作成されました"
        else
            e_failure "~/ws/local/sandbox が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi

        if [ -d "$test_home/ws/local/assets" ]; then
            e_success "~/ws/local/assets が作成されました"
        else
            e_failure "~/ws/local/assets が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi

        if [ -d "$test_home/ws/local/work" ]; then
            e_success "~/ws/local/work が作成されました"
        else
            e_failure "~/ws/local/work が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi

        if [ -d "$test_home/ws/local/work/hama-med" ]; then
            e_success "~/ws/local/work/hama-med が作成されました"
        else
            e_failure "~/ws/local/work/hama-med が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi

        if [ -d "$test_home/ws/local/work/shizuoka" ]; then
            e_success "~/ws/local/work/shizuoka が作成されました"
        else
            e_failure "~/ws/local/work/shizuoka が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi

        if [ -L "$test_home/ws/assets" ]; then
            local target
            target=$(readlink "$test_home/ws/assets")
            local expected="$test_home/ws/local/assets"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/assets シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/assets のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/assets シンボリックリンクが作成されていません"
            ERR=1
        fi

        if [ -L "$test_home/ws/hama-med" ]; then
            local target
            target=$(readlink "$test_home/ws/hama-med")
            local expected="$test_home/ws/local/work/hama-med"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/hama-med シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/hama-med のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/hama-med シンボリックリンクが作成されていません"
            ERR=1
        fi

        if [ -L "$test_home/ws/sandbox" ]; then
            local target
            target=$(readlink "$test_home/ws/sandbox")
            local expected="$test_home/ws/local/sandbox"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/sandbox シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/sandbox のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/sandbox シンボリックリンクが作成されていません"
            ERR=1
        fi

        if [ -L "$test_home/ws/shizuoka" ]; then
            local target
            target=$(readlink "$test_home/ws/shizuoka")
            local expected="$test_home/ws/local/work/shizuoka"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/shizuoka シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/shizuoka のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/shizuoka シンボリックリンクが作成されていません"
            ERR=1
        fi

        if [ -d "$test_home/Cloud" ]; then
            e_success "~/Cloud が作成されました"
        else
            e_failure "~/Cloud が作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi
    else
        e_failure "スクリプトの実行に失敗しました"
        show_output_on_failure "$output"
        ERR=1
    fi
}

# Google Drive検出関数のテスト（モック環境）
# check_google_drive ID HOME_NAME: HOME_NAME という名前の一時 HOME で確かめる。
# TMPDIR に空白があるかどうかに頼らず、空白を含む HOME を確かめるためである。
check_google_drive() {
    e_header "$1: Google Drive検出関数のテスト（モック環境、HOME の名前は「$2」）"
    
    # Google Drive detection pattern (matches the pattern in ws_setup.sh)
    local gd_pattern="GoogleDrive-omata"
    local test_email="${gd_pattern}@example.com"
    
    # テスト用の一時ディレクトリを作成
    local test_home
    new_tmp_dir; test_home="$NEW_DIR/$2"
    mkdir -p "$test_home/Library/CloudStorage/${test_email}/My Drive/01document"
    mkdir -p "$test_home/Library/CloudStorage/${test_email}/My Drive/03slide"
    mkdir -p "$test_home/Library/CloudStorage/${test_email}/My Drive/02thesis"
    mkdir -p "$test_home/Library/CloudStorage/${test_email}/My Drive/06note"
    mkdir -p "$test_home/Library/Mobile Documents/iCloud~md~obsidian/Documents"
    
    # Google Driveがある環境でスクリプトを実行
    e_header "Google Driveモック環境でスクリプトを実行中..."
    local output
    if output=$(HOME="$test_home" bash "$DOTPATH/etc/init/ws_setup.sh" 2>&1); then
        e_success "Google Drive環境でスクリプトが正常に実行されました"
        
        # シンボリックリンクの存在と正しいターゲットの確認
        if [ -L "$test_home/Cloud/GoogleDrive" ]; then
            local target
            target=$(readlink "$test_home/Cloud/GoogleDrive")
            local expected="$test_home/Library/CloudStorage/${test_email}"
            if [ "$target" = "$expected" ]; then
                e_success "~/Cloud/GoogleDrive シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/Cloud/GoogleDrive のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/Cloud/GoogleDrive シンボリックリンクが作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi
        
        if [ -L "$test_home/ws/document" ]; then
            local target
            target=$(readlink "$test_home/ws/document")
            local expected="$test_home/Cloud/GoogleDrive/My Drive/01document"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/document シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/document のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/document シンボリックリンクが作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi

        # iCloud symlink check
        if [ -L "$test_home/Cloud/iCloud" ]; then
            local target
            target=$(readlink "$test_home/Cloud/iCloud")
            local expected="$test_home/Library/Mobile Documents"
            if [ "$target" = "$expected" ]; then
                e_success "~/Cloud/iCloud シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/Cloud/iCloud のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/Cloud/iCloud シンボリックリンクが作成されていません"
            ERR=1
        fi
        
        if [ -L "$test_home/ws/slide" ]; then
            local target
            target=$(readlink "$test_home/ws/slide")
            local expected="$test_home/Cloud/GoogleDrive/My Drive/03slide"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/slide シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/slide のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/slide シンボリックリンクが作成されていません"
            show_output_on_failure "$output"
            ERR=1
        fi
        
        # Obsidian symlink check
        if [ -L "$test_home/ws/obsidian" ]; then
            local target
            target=$(readlink "$test_home/ws/obsidian")
            local expected="$test_home/Library/Mobile Documents/iCloud~md~obsidian/Documents"
            if [ "$target" = "$expected" ]; then
                e_success "~/ws/obsidian シンボリックリンクが正しいターゲットを指しています"
            else
                e_failure "~/ws/obsidian のターゲットが不正です: $target (期待値: $expected)"
                ERR=1
            fi
        else
            e_failure "~/ws/obsidian シンボリックリンクが作成されていません"
            ERR=1
        fi
    else
        e_failure "Google Drive環境でスクリプトの実行に失敗しました"
        show_output_on_failure "$output"
        ERR=1
    fi
}

unit4() {
    check_google_drive WS-01 "home dir"
    check_google_drive WS-02 "home"
}

# 冪等性のテスト（複数回実行）
unit5() {
    e_header "冪等性のテスト（複数回実行）"
    
    # テスト用の一時ディレクトリを作成
    local test_home
    new_tmp_dir; test_home="$NEW_DIR"
    
    # 1回目の実行
    if HOME="$test_home" bash "$DOTPATH/etc/init/ws_setup.sh" >/dev/null 2>&1; then
        e_success "1回目の実行が成功しました"
    else
        e_failure "1回目の実行に失敗しました"
        ERR=1
        return
    fi
    
    # 2回目の実行（冪等性の確認）
    if HOME="$test_home" bash "$DOTPATH/etc/init/ws_setup.sh" >/dev/null 2>&1; then
        e_success "2回目の実行が成功しました（冪等性が確認されました）"
    else
        e_failure "2回目の実行に失敗しました（冪等性がありません）"
        ERR=1
    fi
}

# check_existing_link ID LINK WARNS: ~/ws/assets が LINK を指すリンクとして既にある場合。
# WARNS が yes なら警告が出て、no なら出ない。どちらもリンクは変わらない。
check_existing_link() {
    e_header "$1: ~/ws/assets が、$2 へのリンクとして既にある"
    local test_home output warned=no
    new_tmp_dir; test_home="$NEW_DIR"
    mkdir -p "$test_home/ws/other"
    ln -s "$2" "$test_home/ws/assets"

    if ! output=$(HOME="$test_home" bash "$DOTPATH/etc/init/ws_setup.sh" 2>&1); then
        e_failure "スクリプトの実行に失敗しました"
        show_output_on_failure "$output"
        ERR=1
        return
    fi
    case "$output" in
        *"points to different target: $test_home/ws/assets "*) warned=yes ;;
    esac
    if [ "$warned" = "$3" ]; then
        e_success "リンク先が違うという警告: $3"
    else
        e_failure "リンク先が違うという警告: 期待 $3 / 実際 $warned"
        show_output_on_failure "$output"
        ERR=1
    fi
    if [ "$(readlink "$test_home/ws/assets")" = "$2" ]; then
        e_success "リンクが変わらない"
    else
        e_failure "リンクが変わった: $(readlink "$test_home/ws/assets")"
        ERR=1
    fi
}

unit6() {
    check_existing_link WS-03 "local/assets/" no
    check_existing_link WS-04 "other" yes
}

# メイン処理
main() {
    unit3
    unit4
    unit5
    unit6
    
    if [ "$ERR" -eq 0 ]; then
        e_success "すべてのワークスペーステストが成功しました"
    else
        e_failure "一部のワークスペーステストが失敗しました"
    fi
}

# メイン処理の実行
main
cleanup_workspace_test
exit "$ERR"
