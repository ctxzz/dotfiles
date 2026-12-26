# SketchyBar + AeroSpace Configuration

macOS 用の SketchyBar 設定ファイル。AeroSpace ウィンドウマネージャーと連携します。

## 構成

```
sketchybar/
├── sketchybarrc              # メインエントリポイント
├── bar.sh                    # バー外観設定
├── default.sh                # アイテムのデフォルト値
├── colors.sh                 # Catppuccin Macchiato カラーパレット
├── icons.sh                  # SF Symbols アイコン定義
├── items/
│   ├── spaces.sh             # AeroSpace ワークスペース表示
│   ├── front_app.sh          # フォーカス中のアプリ表示
│   └── widgets.sh            # 右側ウィジェット (時計, 音量, バッテリー, WiFi)
└── plugins/
    ├── aerospace.sh          # ワークスペース切り替えハンドラ
    ├── front_app.sh          # アプリアイコン表示
    ├── icon_map_fn.sh        # アプリ名→アイコンマッピング (sketchybar-app-font)
    ├── calendar.sh           # 時刻と、時間帯に応じたアイコンの表示
    ├── volume.sh             # 音量表示
    ├── battery.sh            # バッテリー状態表示
    └── wifi.sh               # WiFi の接続状態の表示（IP アドレスの有無で判定）
```

## 特徴

- **個別ワークスペースアイテム**: 各ワークスペースが独立したアイテムとして描画され、フォーカス時にハイライト表示
- **exec-on-workspace-change 連携**: AeroSpace が直接 sketchybar にイベントを送信
- **クリックでワークスペース切り替え**: バー上のワークスペース番号をクリックして移動可能
- **Catppuccin Macchiato テーマ**: 統一されたカラーパレット
- **アプリ固有アイコン**: [sketchybar-app-font](https://github.com/kvndrsslr/sketchybar-app-font) によるアプリごとの専用アイコン表示

## インストール

リポジトリのルートで `make init` を実行します。

```bash
make init
```

- SketchyBar、AeroSpace、フォントは、`etc/init/osx/Brewfile` から導入されます。
- 設定ファイルは `~/.config/sketchybar/` にコピーされます。既にあるファイルは、内容が違っていても上書きしません。
- リポジトリの内容にしたい場合は `make init FORCE=1` を実行します。AeroSpace の設定も、あわせて上書きされます。

SketchyBar が起動していなければ、次のコマンドで起動します。AeroSpace の設定からは起動しません。

```bash
brew services start sketchybar
```

## AeroSpace 側の設定

設定ファイルは `~/.config/aerospace/aerospace.toml` です。
このリポジトリの `.config/aerospace/aerospace.toml` を、`make init` が配置します。
手で追加する必要はありません。SketchyBar との連携に関わるのは、次の部分です。

ワークスペースが切り替わると、SketchyBar にイベントを送ります。

```toml
exec-on-workspace-change = [
  '/bin/bash', '-c',
  'sketchybar --trigger aerospace_workspace_change FOCUSED_WORKSPACE=$AEROSPACE_FOCUSED_WORKSPACE'
]
```

ウィンドウを別のワークスペースへ動かすときは、続けてそのワークスペースへ切り替えます。

```toml
[mode.main.binding]
alt-shift-1 = ['move-node-to-workspace 1', 'workspace 1']
```

`after-startup-command` で起動するのは `borders`（ウィンドウの枠線）だけです。

```toml
after-startup-command = [
  'exec-and-forget borders active_color=0xffe1e3e4 inactive_color=0xff494d64 width=8.0'
]
```

## 依存関係

次のものは、`etc/init/osx/Brewfile` で導入されます。

- [SketchyBar](https://github.com/FelixKratz/SketchyBar)
- [AeroSpace](https://github.com/nikitabobko/AeroSpace)
- [sketchybar-app-font](https://github.com/kvndrsslr/sketchybar-app-font)
- `borders`（AeroSpace の設定が起動時に使う）

ほかに SF Pro フォントを使います（文字と SF Symbols のアイコンの表示）。
Brewfile には含まれていません。macOS に標準で入っているかどうかは確かめていないため、
文字やアイコンが正しく表示されない場合は、SF Pro が入っているかを確認してください。

## 参考

- [AeroSpace Goodies - Show workspaces in Sketchybar](https://nikitabobko.github.io/AeroSpace/goodies#show-aerospace-workspaces-in-sketchybar)
- [awesome-sketchybar](https://github.com/nicolas-martin/awesome-sketchybar)
- [Kainoa-h/aerospace-sketchybar](https://github.com/Kainoa-h/aerospace-sketchybar)
