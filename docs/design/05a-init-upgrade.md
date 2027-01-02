# Phase 5a 設計：初期化と更新の分離

| 項目 | 内容 |
|---|---|
| 版 | 第 3 版（Codex が承認。承認時の補足を反映済み） |
| 基準 | `master` @ `c829b07`（PR #68 マージ後） |
| 位置づけ | `00-roadmap.md` の Phase 5a。課題 I-1、I-2、I-3、I-4、I-6、I-7 を解消する |
| 状態 | 実装が完了した（PR #69、#70、#71、#72、#73） |
| 規模 | PR 4 本と、実機での確認のあとの修正（PR #73）。PR-C は `make update`、PR-A1 はテストの土台と macOS の初期化、PR-A2 は `make upgrade` と I-7、PR-B は Linux |

行番号は `c829b07` のものである。
これまでの版からの変更は 10 章にまとめた。

---

## 1. 問題

`make init` は「初めてのマシンを整える」ための入口だが、2 回目以降に実行すると、頼んでいないことを多く行う。
そのため、設定を 1 つ反映したいだけのときにも気軽に実行できない。
doctor は mise の設定が未リンクのときに `make init` を案内するが、その案内に従うと全パッケージの更新が始まる。

### 1.1 macOS で `make init` を再実行したときに起きること

`etc/init/init.sh` は、`etc/init/osx/*.sh` を名前順にすべて実行する（75 行目）。

| 順 | スクリプト | 再実行時の動作 | 問題 |
|---|---|---|---|
| 0 | `init.sh` | `sudo -v` でパスワードを求め、60 秒ごとに `sudo` を延長する処理を裏で動かす（26–32 行目） | 再実行のほとんどで管理者権限は要らない |
| 1 | `10_brew.sh` | `brew update`、`brew upgrade`、`brew doctor`（24–40 行目）。導入時には、既にある `~/.zprofile` に 1 行を追記する（64–70 行目） | I-1。全パッケージが更新される。利用者のファイルを書き換える |
| 2 | `20_bundle.sh` | Brewfile を `Brewfile.backup.<時刻>` へコピー（33–41 行目）。不足分を入れたあと `brew cleanup`（67 行目）。導入に失敗しても終了コード 0 | I-3。リポジトリの中にファイルが増え続ける。不足が残っても成功と報告する |
| 3 | `30_workspace.sh` | `ws_setup.sh` を実行 | I-7。`HOME` に空白があると Google Drive を検出できない |
| 4 | `40_mise.sh` | 設定のリンク、`mise install`、`npm install -g @antfu/ni`（60 行目） | I-6。ni を毎回入れ直す |
| 5 | `50_aerospace.sh` | 設定ファイルがあると、上書きするかを対話で尋ねる（52 行目）。`aerospace` が無いと終了コード 1（28–32 行目） | 毎回質問される。未導入だと `init` 全体がここで止まる |
| 6 | `60_sketchybar.sh` | `sketchybar` が無いと終了コード 1。`plugins/` と `items/` を毎回上書きし、`~/.config/sketchybar/*.sh` のすべてに実行権限を付ける（83–115 行目）。毎回 `sketchybar --reload` | 手元で変えたファイルが上書きされる。管理していないファイルの権限も変わる |
| 7 | `macos_defaults.sh` | `defaults write` を約 30 件実行し、`killall Finder`、`killall Dock`、`killall SystemUIServer`（54–56 行目） | 新規（I-8）。画面上のアプリが再起動する。あとから手で変えた設定も元に戻る |
| 8 | `zsh.sh` | `SHELL` が zsh を指していなければ、`sudo tee -a /etc/shells` と `chsh` を実行する（28–45 行目） | 新規（I-10）。`SHELL` は `chsh` のあとも、同じセッションでは古い値のままである。bash から実行すると毎回 `sudo` と `chsh` が走る |

`macos_defaults.sh` には、もう 1 つ問題がある。
22 行目の `defaults write com.apple.LaunchServices LSQuarantine -bool false` は、ダウンロードしたファイルを初めて開くときの確認を無効にする設定である。
安全に関わる設定を、初期化のたびに黙って変更している（新規、S-6）。

### 1.2 Linux で `make init` を再実行したときに起きること

| スクリプト | 再実行時の動作 | 問題 |
|---|---|---|
| `10_install.sh` | `sudo apt-get update` と、各パッケージの `sudo apt-get install -y`（33 行目、43 行目ほか）。Arch では `pacman -Sy` のあとに個別のパッケージを入れる（35 行目、45 行目） | 新規（I-9）。毎回 `sudo` が要る。`apt-get install` は、導入済みのパッケージに新しい版があれば更新する。Arch の手順は、公式に非対応とされる部分更新に当たる |
| `20_mise.sh` | `npm install -g @antfu/ni`（72 行目）。`mise` が `PATH` に無いと、`~/.local/bin/mise` があってもインストーラを実行する（27–38 行目） | I-6。同じ親シェルから続けて実行すると、mise を入れ直す |
| `30_zsh.sh` | macOS の `zsh.sh` と同じ（34–45 行目）。zsh が無いと、自分で `sudo apt-get install` などを実行する（16–31 行目） | I-10。`10_install.sh` と導入の処理が重複している |
| `40_settings.sh` | `gsettings set` を 12 件、ディレクトリの作成 | `gsettings` は対象外とする（2.3 節） |

### 1.3 `make update`

`Makefile` 141–145 行目。

| 行 | コマンド | 問題 |
|---|---|---|
| 142 | `git pull origin master` | I-4。別のブランチで作業していても master を取り込む |
| 145 | `git submodule foreach git pull origin master` | I-2。固定してある TPM のコミットを最新へ動かし、作業ツリーに差分を作る。Dependabot が submodule を月次で更新する運用（`.github/dependabot.yml`）と矛盾する |

`make install` は `update`、`deploy`、`init` を続けて実行するため、上の問題をすべて含む。

### 1.4 外部ツールの動作についての確認結果

設計担当の環境には macOS と Homebrew が無い。
レビュー担当が、Linux での実行と、上流のソースコードで確かめた結果を記す。
macOS と Homebrew 本体での実行は、誰も確かめていない。

| # | 第 1 版の推定 | 確認結果 |
|---|---|---|
| U-1 | `mise install` は、いずれかの版が導入済みなら新しい版を取りに行かない | **一律には成り立たない。** `bun = "latest"` は、導入済みの版があれば充足とされる。`node = "lts"` は、導入済みの版が現在の LTS より古いと、新しいメジャーを追加しようとする。指定を満たす版が導入済みなら、何も入れない（mise 2026.12.17、オフラインの模擬導入で確認） |
| U-2 | `brew bundle install --no-upgrade` は、不足しているものだけを対象にする | 明示的な更新は止まる。ただし、不足分の導入に必要な依存パッケージの更新までは止められない |
| U-3 | `HOMEBREW_NO_AUTO_UPDATE=1` があれば、`brew bundle install` は `brew update` を自動で実行しない | 上流のコードの上では成り立つ |
| U-4 | Homebrew のインストーラは、`NONINTERACTIVE=1` のとき、事前に `sudo` が通っていないと失敗する | 条件付きで成り立つ。管理者権限が必要で、`sudo` の有効期間内でもなく、パスワード不要の許可も無ければ失敗する |

---

## 2. 目的とスコープ

### 2.1 目的

`make init` を、いつ実行しても安全なコマンドにする。
保証する内容は、マシンの状態によって 2 つに分ける。

**どの状態でも守ること**

- dotfiles のスクリプト自身は、入力を求めない。
- 導入済みのパッケージやツールを、更新の目的で入れ替えない。
- 動いているアプリを終了させない。OS のシステム設定とログインシェルを変更しない。
- リポジトリの中のファイルを作らず、変更しない。
- 既にある設定ファイルを、内容が違っていても上書きしない（`FORCE=1` を指定した場合を除く）。

**充足している状態での再実行で守ること**

充足している状態とは、次のすべてが成り立つ状態をいう。

- Brewfile と OS の必須のパッケージが、すべて導入済みである。
- OS の任意のパッケージ（`mosh`、`git-lfs`、`shellcheck`）が、導入済みであるか、その環境で提供されていない。
- mise の設定の指定を満たす版が、すべて導入済みである。
- mise の Node の環境に ni が導入済みである。
- 各 OS と、導入済みのアプリに必要な設定ファイルが配置済みである。SketchyBar を使う場合は、そのフォントも配置済みである。
この状態で `make init` を実行したとき、次を保証する。

- 管理者権限を求めない。
- dotfiles のスクリプト自身は、ネットワークからの取得（`curl`、インストーラの実行、パッケージの導入）を行わない。
- 次のものが、実行の前後で変わらない。
  - dotfiles が配置するファイルの内容、リンク先、権限
  - 導入済みのパッケージとツールの版
  - リポジトリの状態
- 設定の再読み込み（`aerospace reload-config`、`sketchybar --reload`）を行わない。

**保証の対象外**

- 初回の実行と、不足がある状態での実行では、Homebrew、Cask のインストーラ、Mac App Store、OS のパッケージマネージャーが、パスワードや認証を求めることがある。これは外部のツールの動作であり、止めない。
- 不足分を導入するとき、その依存パッケージが更新されることがある（U-2）。
- `node = "lts"` のように、指す版が時間とともに変わる指定では、新しい LTS が出たあとの `make init` が新しいメジャーを追加する（U-1）。指定を満たす版が無い状態は「不足」であり、補うのは `make init` の役割である。
- 外部のツールが状態を確かめるために行う通信（`brew bundle check`、`mise install`、`mise list`、`dnf info` などによる情報の取得）は、止められず、テストでも確かめられない。保証するのは、dotfiles のスクリプトが取得や更新を自分から始めないことである。
- 外部のツールが自分で管理するキャッシュや状態のファイル（`~/Library/Caches/Homebrew`、`~/.local/state/mise` など）は、比較の対象にしない。
- Linux の GNOME の設定（`40_settings.sh`）は、今回は `make init` に残す（2.3 節）。

### 2.2 スコープ

- `etc/init/init.sh` と `etc/init/osx/`、`etc/init/linux/` のスクリプト
- `etc/init/ws_setup.sh` の I-7
- 新しいターゲット `make upgrade`、`make macos-defaults`、`make login-shell`
- `make update` の修正
- 初期化のテスト（新規）
- 関連する文書

### 2.3 スコープ外

- AeroSpace と SketchyBar の設定をコピーからリンクへ変えること（I-5）。配置の方式は変えず、再実行時のふるまいだけを直す（6.2 節）
- `etc/init/win/` の PowerShell スクリプト。Windows ネイティブはベストエフォートであり、今回は変更しない
- Linux の `40_settings.sh`（GNOME の設定）。プロセスを止めないが、手で変えた設定を毎回上書きする点は macOS のシステム設定と同じである。利用者が GNOME のデスクトップを使う場面が出てきた時点で、`make macos-defaults` と同じ形に分ける
- 外部スクリプトの取得元の固定（S-3）。Phase 5b で扱う
- リポジトリの場所に空白を含む場合の動作の保証（D-4 の残り）。`make init` と新しいターゲットのレシピは引用符で囲む（3.2 節）が、スクリプトの中のすべての経路を確かめることはしない
- Homebrew の実物のインストーラを実行するテスト
- 独自のパッケージ管理の仕組みや、キャッシュの更新を完全に防ぐ仕組み

---

## 3. 設計

### 3.1 ターゲットの役割

| ターゲット | 役割 | 変更 |
|---|---|---|
| `make deploy` | 設定ファイルを `$HOME` にリンクする | なし |
| `make init` | 不足しているものを入れ、設定を配置する。何度実行してもよい | 2.1 節を満たすよう改める |
| `make upgrade` | 導入済みのパッケージとツールを更新する | 新設 |
| `make macos-defaults` | macOS のシステム設定を書き込み、Finder などを再起動する | 新設（`make init` から外す） |
| `make login-shell` | ログインシェルを zsh に変更する | 新設（`make init` から外す） |
| `make update` | リポジトリを最新にする | 対象を現在のブランチにし、submodule を記録どおりにする |
| `make install` | `update`、`deploy`、`init` を続けて実行する | 構成は変えない。中身が安全になる |

### 3.2 `init.sh`

- **実行するのは、番号で始まるスクリプトだけにする。** macOS では `etc/init/osx/[0-9][0-9]_*.sh`、Linux では `etc/init/linux/[0-9][0-9]_*.sh` を、名前順に実行する。番号の無いスクリプトは `make init` では実行されない、という規則を冒頭のコメントに書く。
- **土台のスクリプトが失敗したら、そこで止める。** 土台とは、`osx/10_brew.sh` と `linux/10_install.sh` である。パッケージマネージャーが使えない状態で後続を実行すると、後続が自分で導入を試みたり、中途半端な設定を行ったりするためである。`sudo -v` の失敗も同じく、その場で止める。macOS では、`10_brew.sh` が成功したあと、`init.sh` 自身でも Homebrew を使えるようになったことを確かめ、使えなければ止める（スクリプトを実行しない `DEBUG=1` を除く）。
- **それ以外のスクリプトが失敗しても、残りを実行する。** 失敗したスクリプトの名前を記録し、最後に一覧を表示して、終了コード 1 で終わる。現在は最初の失敗で止まるため、あとに続く無関係な設定が行われない。各スクリプトは、自分の前提（`brew` や `mise` があること）を自分で確かめており、前提が欠けていれば自分で失敗する。
- 上の「残りを実行する」は、macOS には PR-A1 で、Linux には PR-B で適用する。Linux の後続のスクリプト（`30_zsh.sh`）が自分で導入や `chsh` を行わなくなるのが PR-B であるためである。それまでの Linux は、現在と同じく最初の失敗で止まる。
- **Homebrew の場所の探索を、差し替えられるようにする。** 環境変数 `DOTFILES_BREW_PREFIX` が設定されていれば、そのプレフィックス 1 つだけを探索し、ほかは探索しない。設定されているのに値が空の場合は、実物を探索せず、失敗とする。設定されていなければ、`/opt/homebrew` と `/usr/local` を bash の配列で順に探索する。空白で区切った一覧を変数に入れて展開する形にはしない。空白を含むパスで壊れるためである。`init.sh`（79–85 行目）と `10_brew.sh`（56–62 行目）の両方で使う。テストが実物の Homebrew に到達しないようにするための仕組みである（4.1 節）。
- **`Makefile` のレシピで、パスを引用符で囲む。** `init` と、新しいターゲット（`upgrade`、`macos-defaults`、`login-shell`）のレシピで、`DOTPATH` の値とスクリプトのパスを引用符で囲む。テストはリポジトリの写しを `TMPDIR` の下に作るため、空白を含む `TMPDIR` でも起動できる必要がある。現在の 105 行目は引用符が無く、空白を含む場所では起動に失敗する（レビュー担当が確認）。
- **`sudo -v` は、Homebrew がどのプレフィックスにも無いときだけ実行する。** 探索を先に行い、無いと分かってから `sudo -v` を実行する。`sudo -v` が失敗したら、その場で止める。60 秒ごとに延長する処理（31 行目）は削除する。あとから `sudo` が必要になった場合は、その時点で求められる。
- 114 行目の `sed "s $DOTPATH \$DOTPATH g"` を削除する。区切り文字が空白のため、`DOTPATH` に空白があると失敗する。表示を整えるだけの処理である。

### 3.3 `10_brew.sh` と `20_bundle.sh`

`10_brew.sh`

- Homebrew が導入済みなら、その旨を表示して終了する。`brew update`、`brew upgrade`、`brew doctor` を実行しない。
- 未導入の場合は、インストーラを一時ファイルに取得してから実行する。取得に失敗したら、実行せずに失敗とする。現在は `bash -c "$(curl ...)"` の形であり、`curl` が失敗すると空のスクリプトが実行されて、失敗が見えにくい。
- 導入後の `brew doctor`（81–82 行目）は削除する。診断は `make doctor` の役割である。
- `~/.zprofile` への追記（64–70 行目）を削除する。zsh では `.zsh/00_base.zsh` が `brew shellenv` を実行しており、追記は要らない。利用者のファイルを書き換えないためでもある。

`20_bundle.sh`

- Brewfile のバックアップ（33–41 行目）を削除する。Brewfile は git で管理されており、このスクリプトは Brewfile を書き換えない。
- Brewfile が無いときに `brew bundle dump` で作る処理（43–50 行目）を削除する。無ければ失敗とする。
- `brew cleanup`（67 行目）を削除し、`make upgrade` へ移す。あわせて `HOMEBREW_NO_INSTALL_CLEANUP=1` を設定し、導入のあとの自動の片付けも止める。
- `brew bundle check --no-upgrade` が成功したら、何も入れずに終了する（現状どおり）。
- 不足があれば `brew bundle install --no-upgrade` を実行する。そのあとの `brew bundle check --no-upgrade` が失敗したら、不足しているものを表示して、終了コード 1 で終わる。Brewfile に書かれたものは、すべて必須として扱う。

### 3.4 `40_mise.sh` と `linux/20_mise.sh`

- 設定のリンクは、次の保護を除いて変えない。
- `40_mise.sh` は、`~/.config/mise` または `~/.config/mise/conf.d` の物理的な場所がリポジトリの中にある場合（`~/.config` がリポジトリの中を指すリンクである場合など）、警告を表示して、設定のリンクを行わない。判定には 3.5 節と同じ関数（`etc/lib/config_file.sh` の `is_inside_repo`）を使う。`mise install` 以降は通常どおり実行する。
- `40_mise.sh` は、`mise activate bash` の出力の取得と評価を分け、どちらかが失敗したら、`npm` を呼ばずに失敗とする。1 行にまとめると、`mise` が失敗しても空の文字列の評価が成功し、`PATH` にある別の Node の環境に ni を導入してしまう。
- `mise install` は変えない。「不足」の定義は mise に従う。つまり、設定の指定を満たす版が導入されていないツールが対象である（2.1 節の対象外の 3 点目）。
- ni の導入は、mise が選んだ Node の環境に `@antfu/ni` が無いときだけ行う。判定は、`mise activate` のあとの `npm ls -g --depth=0 @antfu/ni` の終了コードで行う。`PATH` に `ni` があるかどうかでは判定しない。別の Node の環境に入った ni を拾うことがあるためである。
- Linux の `20_mise.sh` は、mise が導入済みかを判定する前に、`~/.local/bin/mise` があれば `~/.local/bin` を `PATH` に足す。
- 最後の `mise list` は残す（読み取りだけである）。

### 3.5 `50_aerospace.sh` と `60_sketchybar.sh`

共通

- 対象のコマンドが無い場合は、警告を表示して終了コード 0 で終わる。対象のアプリを使わないマシンで、`make init` を失敗にしないためである。
- 既にあるファイルの扱いを、次の 1 つの規則に揃える。

| 配置先の状態 | 動作 |
|---|---|
| シンボリックリンク（リンク切れを含む） | 警告を表示し、変更しない（`FORCE=1` でも変更しない）。リンクをたどって、別の場所のファイルを書き換えないためである |
| 無い | コピーする |
| 通常のファイルで、内容が同じ | 何もしない |
| 通常のファイルで、内容が違う | 警告を表示し、変更しない。`FORCE=1` のときは、バックアップを取って上書きする |
| それ以外（ディレクトリなど） | 警告を表示し、変更しない（`FORCE=1` でも変更しない） |

判定は上から順に行う。リンクかどうかを最初に確かめるのは、リンク切れが「無い」と判定されて、リンク先に書き込むのを防ぐためである。

- 配置先のディレクトリ（`~/.config/aerospace`、`~/.config/sketchybar`、その下の `plugins`、`items`）がシンボリックリンクの場合は、その中に何も書き込まない。警告を表示して、そのディレクトリの分を飛ばす。
- 配置先のディレクトリの物理的な場所（リンクをすべてたどった結果）がリポジトリの中にある場合も、何も書き込まない。`~/.config` 自体がリポジトリの中を指すリンクになっている場合などである。`~/.config` がリポジトリの外を指すリンクである場合は、利用者が意図した構成とみなし、通常どおり配置する。
- 上の 2 つの確認は、`mkdir -p` より前に行う。先にディレクトリを作ると、リンクの先に作ってしまうためである。
- バックアップの作成に失敗した場合は、配置先を上書きしない。
- 上書きは、配置先と同じディレクトリの一時ファイルに用意し、名前を置き換えて行う。元の権限は引き継ぐ。配置先に直接書くと、同じ実体を共有するファイル（ハードリンク）の内容まで変わるためである。失敗したら一時ファイルを削除し、配置先は変更しない。
- バックアップは、時刻を含む新しい名前で作る。その名前のものが既にある場合（リンクを含む）は、上書きせず、配置先も変更しない。現在の `<ファイル名>.backup` という固定の名前は使わない。既にあるバックアップやリンクを壊さないためである。

- 設定の再読み込みは、このスクリプトがファイルを書いたときだけ行う。

`50_aerospace.sh`

- 対話（52 行目）を削除する。

`60_sketchybar.sh`

- `plugins/` と `items/` のファイルにも、上の規則を適用する。現在は無条件に上書きしている。
- 実行権限は、このスクリプトがコピーしたファイルにだけ付ける。`~/.config/sketchybar/*.sh` のすべてに付ける処理（113–115 行目）は削除する。
- フォントは Brewfile の cask（`font-sketchybar-app-font`）だけが入れる。このスクリプトはダウンロードしない。ファイルが無い場合（リンク切れを含む）は、警告として、cask で導入されることと、手で入れるコマンドを案内する。失敗にはしない。直接ダウンロードした別の版があると、cask が導入を拒否するためである（10.5 節の (b)）。

### 3.6 `make macos-defaults`

- `Makefile` にターゲットを追加し、`etc/init/osx/macos_defaults.sh` を実行する。
- スクリプトの冒頭で macOS であることを確かめ、そうでなければ失敗とする（現在は確認が無い）。
- 実行の前に、「システム設定を書き込み、Finder、Dock、メニューバーを再起動する」と表示する。確認の入力は求めない。ターゲットの名前を打つこと自体が意思表示である。
- `LSQuarantine` を変更する 22 行目を削除する（6.1 節。利用者が承認済み）。
- 設定の内容は、上の 1 行を除いて変えない。

### 3.7 `make login-shell`

zsh の導入と、ログインシェルの変更を分ける。

- `osx/zsh.sh` を `osx/70_zsh.sh` に改名し、zsh が無ければ導入する処理だけを残す。
- Linux の `30_zsh.sh` からは、導入の処理も削除する。Linux での zsh の導入は `10_install.sh` だけが行う（既に対象に含まれている）。`30_zsh.sh` は、zsh があることを確かめ、無ければ失敗とするだけにする。`sudo` を呼ばない。
- `/etc/shells` への追記と `chsh` は、新しいスクリプト `etc/init/login_shell.sh` に移す。macOS と Linux で共通にする。`make login-shell` からだけ実行する。
- 現在のログインシェルの判定には、環境変数 `SHELL` を使わない。利用者の名前は `username="$(id -un)"` で取得し、macOS は `dscl . -read "/Users/$username" UserShell`、Linux は `getent passwd "$username"` の結果を使う。環境変数 `USER` は使わない。既に zsh なら、何もせずに終了コード 0 で終わる。
- `70_zsh.sh` と `30_zsh.sh` は、最後に、ログインシェルを変えるには `make login-shell` を実行するよう 1 行表示する。ログインシェルの判定はここでは行わない。
- そのあとで、取得済みの zinit を、固定したコミットにそろえる（`zinit_sync.sh`。PR-10B で追加。`05b-sources.md` 9.5 節）。

macOS の既定のログインシェルは zsh であるため、Mac でこのターゲットが必要になる場面は少ない。

### 3.8 `make upgrade`

新しいスクリプト `etc/init/upgrade.sh` を実行する。

| OS | 実行する内容 |
|---|---|
| macOS | `brew update`、`brew cleanup`、`brew upgrade`、`brew cleanup`（失敗したときの扱いは下の表） |
| 共通 | `mise` があれば `mise upgrade`。Linux では、`PATH` に無くても `~/.local/bin/mise` があれば使う |
| Linux | OS のパッケージは更新しない。使うコマンド（`sudo apt-get upgrade` など）を表示するだけにする |

macOS の手順は次のとおりである。

| 順 | 手順 | 失敗したとき |
|---|---|---|
| 1 | `brew update` | 止める（終了コード 1）。以降を実行しない |
| 2 | `brew cleanup`（更新の前の片付け） | 警告を表示して続ける |
| 3 | `brew upgrade` | 4 を実行してから、止める（終了コード 1）。5 を実行しない |
| 4 | `brew cleanup`（更新のあとの片付け） | 3 が成功していた場合は、止める（終了コード 1）。3 が失敗していた場合は、警告を表示する（どちらにしても終了コード 1） |
| 5 | `mise upgrade` | 止める（終了コード 1） |

- 2 は、古い版とキャッシュを先に消して、更新に使える容量を増やすためである。
- 3 が失敗しても 4 を実行するのは、容量不足で失敗したときに、片付けを飛ばさないためである。
- 3 が失敗したら、最後に、`mise upgrade` を実行していないこと、空き容量が原因の場合は `brew cleanup --prune=all` でキャッシュをすべて消せること、原因を取り除いて `make upgrade` をやり直せばよいことを表示する。
- `brew cleanup` に `--prune=all` は付けない。キャッシュをすべて消すかどうかは、利用者が決める。
- Linux でも、`mise upgrade` に失敗したら失敗とする。
- 終わりに、`make doctor` で状態を確かめるよう表示する。
- `make install` には含めない。
- `brew upgrade` の前と、終わるとき（途中で失敗した場合を含む）に、`brew list --versions zsh` で Homebrew の zsh の版を調べる。変わっていたら、前後の版と、ターミナル（tmux を使っている場合は tmux のサーバーも）を開き直すことを、最後に案内する（10.12 節）。zsh が Homebrew に無い場合と、版を調べられない場合は、何も表示しない。どの場合も、手順の順序と終了コードは変わらない。

Linux で OS のパッケージを更新しないのは、サーバーとして使うマシンで、dotfiles のコマンドがシステム全体の更新を始めるのを避けるためである。

### 3.9 `linux/10_install.sh`

**導入済みかどうかの判定**

| パッケージマネージャー | 判定 |
|---|---|
| apt | `dpkg-query -W -f='${db:Status-Status}' <パッケージ>` の出力に `installed` の行がある（書式の末尾に改行を足す。10.7 節）。`dpkg -s` は使わない。設定ファイルだけが残った状態（`deinstall ok config-files`）でも 0 を返すためである |
| dnf | `rpm -q --whatprovides <パッケージ>`（名前だけで問い合わせない理由は 10.7 節） |
| pacman | `pacman -Qi <パッケージ>` |

問い合わせるのは、実際に導入するパッケージの名前である。
問い合わせのコマンド自体が失敗した場合（コマンドが無い、データベースを読めない）は、未導入として扱わず、失敗とする。
未導入だと分かる結果だけを未導入とし、それ以外はすべて失敗とする。

| パッケージマネージャー | 未導入とする結果 |
|---|---|
| apt | 終了コード 1、または、終了コード 0 で `installed` の行が無い。致命的な失敗は終了コード 2 になる |
| dnf | 終了コード 1 で、`no package provides <パッケージ>` があり、`error:` の行が無い。データベースを開けない場合も、終了コードとこの文は同じになる |
| pacman | 終了コード 1 で、`error: package '<パッケージ>' was not found` があり、ほかの `error:` の行が無い |

dnf と pacman では、終了コードが 0 でも、`error:` の行があれば失敗とする。
pacman は、データベースの一部（`desc`）を読めないとき、エラーを出しても終了コード 0 で終わる（10.9 節）。
`warning:` の行だけなら、判定に影響しない。

メッセージは `LC_ALL=C` で固定する。

**ビルド用のパッケージ**

| パッケージマネージャー | 対象 |
|---|---|
| apt | `build-essential` |
| pacman | `base-devel` |
| dnf | `gcc`、`gcc-c++`、`make`。現在の `groupinstall "Development Tools"`（63 行目）をやめ、個別のパッケージにする。グループが導入済みかを確かめる方法が、個別のパッケージと違うためである |

dnf で入るパッケージは、これまでより少なくなる。

**検証に使うパッケージ**（PR-10A で追加）

取得したものの検証に使う gpg のために、apt と pacman では `gnupg`、dnf では `gnupg2` を必須とする（`05b-sources.md` 4 章）。

**導入の手順**

- 不足しているパッケージが 1 つも無ければ、`sudo` もパッケージ一覧の更新も実行しない。
- apt と dnf では、不足があるときだけ、一覧を更新してから、不足しているものだけを入れる。一覧の更新に失敗したら、導入に進まない。`dnf check-update` は、更新できるパッケージがあると 100 を返すため、0 と 100 を成功、それ以外を失敗とする。
- pacman では、一覧を更新しない（`-Sy` を使わない）。`sudo pacman -S --needed --noconfirm <不足分>` を実行する。失敗したら、システム全体の更新（`sudo pacman -Syu`）を利用者が実行するよう案内して、失敗とする。全体の更新を `make init` が自動で行うことはしない。
- 任意のパッケージ（`mosh`、`git-lfs`、`shellcheck`）は、`sudo` を使わない問い合わせ（`apt-cache show`、`dnf info`、`pacman -Si`）で候補があるかを先に確かめる。候補が無ければ、警告を表示して、`sudo` を呼ばない。候補が無い環境で、毎回 `sudo` を求めないためである。
- GitHub CLI（91–111 行目）は、`gh` コマンドが無いときだけ処理する。pacman の分岐は、上と同じく `-S --needed` にする。
  - `gh` コマンドが無いときは、パッケージ（apt と dnf は `gh`、pacman は `github-cli`）が導入済みかも、はじめにまとめて問い合わせる。導入済みなら、警告を表示して、入れ直さない。`install` が更新になりうるためである。
  - apt の署名鍵は、一時ファイル（`mktemp`）に取得し、取得に成功して空でないことと、中の主鍵の指紋（`05b-sources.md` 4 章）を確かめてから、`/usr/share/keyrings/` に置く。取得できなければ、GitHub CLI のための `sudo` を呼ばずに失敗とする（ほかに不足している必須のパッケージがあれば、その導入は先に終わっている）。鍵を置けた場合だけ、リポジトリの設定を書く。一時ファイルは終了時に削除する。

### 3.10 `ws_setup.sh`（I-7）

`detect_google_drive_root`（95–118 行目）は、パターンを変数に入れ、引用符なしで展開している。
`HOME` に空白があると、パターンが空白で分割される。
この修正は PR-A2 で行う。

既にあるリンクは、`readlink` の文字列だけでなく、物理的な場所でも比べる（PR-A2）。リンクの指す先と期待する先がどちらもディレクトリとして存在し、`cd -P` と `pwd -P` の結果が同じなら、正しいリンクとみなす。相対パスで作られたリンクに警告しないためである（10.5 節の (d)）。文字列が同じ場合は、指す先が存在しなくても、従来どおり正しいリンクとみなす。どの場合も、既にあるリンクは作り直さない。

パターンの固定部分を引用符で囲み、`*` だけを外に出して展開する。

```bash
for first_match in "$HOME/Library/CloudStorage/${GD_PREFIX}"*; do
    if [ -d "$first_match" ]; then
        printf '%s' "$first_match"
        return 0
    fi
done
return 1
```

レビュー担当が、この修正を一時的な写しに適用し、空白のある `TMPDIR` と無い `TMPDIR` の両方で `init_workspace_test.sh` が 21 件とも成功することを確かめている（bash 3.2.57 を含む）。

`init_workspace_test.sh` は、Google Drive を検出できない場合を警告にとどめている。
検出されるべき状況（一時 `HOME` に Google Drive のディレクトリを作った unit）では、失敗に変える。

**リポジトリの中への書き込みの防止（PR-A1）**

`~/ws`、`~/ws/local`、`~/Cloud` などがリポジトリの中を指すリンクである場合に、2.1 節の「リポジトリの中のファイルを作らず、変更しない」が破れないようにする。
ディレクトリを作る前にはその場所を、リンクを作る前には置き場所のディレクトリを、3.5 節と同じ `is_inside_repo` で確かめる。
リポジトリの中なら、警告して作らず、残りの処理を続ける。
判定の関数は `ws_setup.sh` 自身の場所から読み込み、`DOTPATH` の無い単独の実行でも保護する。

### 3.11 `make update`

```make
update:
	git pull --ff-only
	git submodule update --init --recursive
```

- `git pull --ff-only` は、現在のブランチの追跡先だけを取り込む。追跡先が無いブランチでは失敗する。手元と追跡先の両方に独自のコミットがある場合も失敗し、現在の `HEAD` と作業ツリーは変わらない（取得した追跡先の参照は更新される）。手元だけが先行している場合は、何も取り込まずに成功する。
- `git submodule update --init --recursive` は、submodule をリポジトリが記録しているコミットに合わせる。最新へは動かさない。submodule の更新は Dependabot の PR に任せる。
- submodule の処理が失敗しても、先に成功した `git pull` は元に戻らない。

`Makefile` の先頭付近に `.NOTPARALLEL:` を置く。
`install: update deploy init` は、依存の列挙だけでは、`make -j` のときに実行の順序が保証されないためである。
このリポジトリのターゲットに、並列に実行して意味のあるものは無い。

### 3.12 文書

- doctor の案内文（`make init` を勧める箇所）は変えない。`make init` が安全になるためである。例外として、Linux の `shellcheck` の分類だけは PR-B で直す（10.8 節）。
- README の「`init` runs `brew update` / `brew upgrade`」（54 行目）を改め、各ターゲットの役割を書く。更新の前後に `make doctor` を実行する手順も書く。
- `make help` に新しいターゲットを足す。
- `STRUCTURE.md` と `00-roadmap.md` を更新する。

### 3.13 手元に残っているものの片付け

これまでの `make init` が作った `etc/init/osx/Brewfile.backup.*` は、手元のリポジトリに残っている。
自動では削除しない。README に、次のコマンドで削除できることを書く。

```bash
ls ~/.dotfiles/etc/init/osx/Brewfile.backup.*
rm ~/.dotfiles/etc/init/osx/Brewfile.backup.*
```

`LSQuarantine` は、これまでの `make init` によって、既に変更されている。
このリポジトリのスクリプトは、その設定を元に戻さない。
既定に戻したい場合のコマンドを、README に任意の手順として書く。

```bash
defaults delete com.apple.LaunchServices LSQuarantine
```

この設定が現在の macOS でどこまで効くかは、確かめていない。
Gatekeeper 全体の有効と無効を切り替える設定ではない。

---

## 4. テスト

### 4.1 方針

初期化スクリプトを、実際に実行してテストする。
本物の `brew`、`sudo`、`apt-get` などが動くと、テストを実行したマシンが変わってしまう。
スタブを 1 つ置き忘れても本物が動かないよう、次のとおりに隔離する。
土台は新しいファイル `etc/test/init_helpers.sh` に置き、PR-A1、PR-A2、PR-B のテストが共有する。

1. **環境を空から作る。** 初期化は `env -i` で起動し、必要な変数（`PATH`、`HOME`、`USER`、`SHELL`、`TMPDIR`、`DOTPATH`、テスト用の変数）だけを渡す。`BASH_ENV`、`MAKEFLAGS`、`MAKEFILES`、`XDG_*`、シェルの関数は引き継がない。
2. **`PATH` を、許可したものだけにする。** `PATH` には 2 つのディレクトリだけを置く。1 つはスタブである。もう 1 つは、`bash`、`sed`、`grep`、`ln`、`mkdir` など、基本のコマンドへのリンクだけを集めたディレクトリである。ここに無いコマンドは「見つからない」扱いになる。`doctor_test.sh` の `$TMP/base` と同じ方法である。
3. **外側の `make` は、絶対パスで起動する。** テストの開始時に本物の `make` の場所を取得しておき、それで `make init` を起動する。Linux のテストは、ビルド用のパッケージの判定のために `make` のスタブを置くことがあるが、外側の起動には影響させない。
4. **Homebrew の探索先を一時ディレクトリにする。** `DOTFILES_BREW_PREFIX`（3.2 節）に、一時ディレクトリの中の疑似プレフィックスを必ず指定する。指定があるとき、`/opt/homebrew` と `/usr/local` は探索されない。
5. **対象は、リポジトリの使い捨ての写しにする。** 追跡されているファイルを一時ディレクトリに写し、そこで `make init` を実行する。初期化がリポジトリに書き込む不具合があっても、実際のリポジトリは変わらない。
6. **`HOME` は一時ディレクトリにする。** `deploy_helpers.sh` の `make_test_home` と `new_tmp_dir` を使う。

**スタブの規則**

- すべてのスタブは、コマンド名と引数を 1 行ずつ記録のファイルに書く。
- 呼ばれてはならないコマンド（その ID の期待で「呼ばれない」としたもの）のスタブは、記録したうえで、終了コード 1 を返す。テストは、記録に呼び出しが 1 件も無いことも確かめる。
- `sudo` のスタブは、記録するだけで、渡されたコマンドを実行しない。
- `brew shellenv` と `mise activate` のスタブは、何も出力しないか、テストが用意した内容だけを出力する。疑似プレフィックスの `brew shellenv` は、疑似プレフィックスの `bin` を `PATH` に足す 1 行を出力する。
- `curl` のスタブは、ネットワークに出ない。Homebrew のインストーラの取得だけを受け、それ以外の URL では失敗する。
- `uname` のスタブは、引数なし、`-s`、`-m` に答える。OS の切り替えに使う。これにより、macOS の経路も Linux の経路も、どちらの CI でも実行できる。
- 状態を持つスタブを使う。たとえば `npm install -g @antfu/ni` のスタブは目印のファイルを作り、`npm ls -g` のスタブはその目印があれば 0 を返す。「1 回目に導入し、2 回目には導入しない」ことを確かめるためである。

**比較の方法**

「変わらない」ことは、ディレクトリの一覧を作る関数で確かめる。
各ファイルについて、パス、種類、権限、リンク先、内容のチェックサムを 1 行にし、実行の前後で比べる。
`git status` は使わない。無視対象のファイルの内容が変わっても検出できないためである。

### 4.2 macOS の初期化（`etc/test/init_test.sh`、PR-A1）

特に断らない限り、充足している状態で実行する。
つまり、`brew`（`bundle check` が成功する）、`mise`、`npm`（ni が導入済み）、`aerospace`、`sketchybar`、`zsh` のスタブがあり、設定ファイルは配置済みである。

| ID | 条件 | 期待 |
|---|---|---|
| IN-01 | 充足している状態 | 終了コード 0 |
| IN-02 | 同上 | 記録に `brew update`、`brew upgrade`、`brew doctor`、`brew cleanup`、`brew bundle install` が無い |
| IN-03 | 同上 | 記録に `sudo`、`killall`、`defaults`、`chsh`、`curl`、`npm install` が無い |
| IN-04 | 同上 | リポジトリの写しと一時 `HOME` の一覧（内容、権限、リンク先）が、実行の前後で同じ |
| IN-05 | 同上。`SHELL=/bin/bash` | IN-03 と同じ（`sudo` と `chsh` が無い） |
| IN-06 | 何も配置していない一時 `HOME` で 2 回続けて実行 | 1 回目の記録に、`mise install`、`mise which node`、`npm ls -g --depth=0 @antfu/ni`、`npm install -g @antfu/ni` が 1 回ずつある。`curl` は無い。2 回目の前後で一覧が同じ。2 回目の記録に `npm install`、`aerospace reload-config`、`sketchybar --reload` が無い |
| IN-07 | `PATH` に `ni` のスタブがあるが、`npm ls -g` は未導入と答える | 記録に `npm install -g @antfu/ni` がある |
| IN-08 | `aerospace` と `sketchybar` のスタブが無い | 終了コード 0。警告が出る。`70_zsh.sh` が実行される |
| IN-09 | `~/.config/aerospace/aerospace.toml` と、`~/.config/sketchybar/plugins/` の 1 ファイルに、別の内容がある | どちらも内容が変わらない。警告が出る。`FORCE=1` では上書きされ、バックアップが残る |
| IN-10 | `~/.config/sketchybar/` に、リポジトリに無い `mine.sh`（実行権限なし）がある | 権限が変わらない |
| IN-11 | `~/.config/sketchybar/sketchybarrc` が、別の場所のファイルへのリンクである。`FORCE=1` | リンク先のファイルの内容が変わらない |
| IN-12 | 充足している状態 | 記録にも出力にも、`macos_defaults.sh` と `login_shell.sh` の実行が無い |
| IN-13 | リポジトリの写しの `etc/init/osx/` に、番号の無いスクリプトと、`99_last.sh` を置く | 番号の無いものは実行されない。`99_last.sh` は `70_zsh.sh` のあとに実行される |
| IN-14 | `brew bundle check` が 1 回目に失敗し、`install` のあとは成功する | 記録に `brew bundle install --no-upgrade` がある。`HOMEBREW_NO_AUTO_UPDATE=1` と `HOMEBREW_NO_INSTALL_CLEANUP=1` が渡っている。終了コード 0 |
| IN-15 | `brew bundle check` が、`install` のあとも失敗する | 終了コードが 0 以外。失敗したスクリプトとして `20_bundle.sh` が表示される。`40_mise.sh` 以降も実行されている |
| IN-16 | `brew` が `PATH` に無く、疑似プレフィックスにある | `sudo` が呼ばれない。疑似プレフィックスの `brew shellenv` が呼ばれる。インストーラの取得（`curl`）が無い |
| IN-17 | `brew` がどこにも無い。`sudo -v` のスタブが失敗する | 終了コードが 0 以外。`curl` が呼ばれない。番号付きのスクリプトが 1 つも実行されない |
| IN-18 | `brew` がどこにも無い。`curl` のスタブが失敗する | 終了コードが 0 以外。インストーラが実行されない |
| IN-19 | `brew` がどこにも無い。`curl` のスタブが、疑似プレフィックスに `brew` のスタブを作るスクリプトを返す | 記録に `sudo -v` が 1 回ある。導入のあと、`20_bundle.sh` が疑似プレフィックスの `brew` を使う |

| IN-21 | 空白を含む `TMPDIR` で、IN-16 と IN-19 の条件を実行する | IN-16、IN-19 と同じ。記録にある `brew` の場所が、すべて疑似プレフィックスの中である |
| IN-22 | `~/.config/sketchybar/plugins` が、別のディレクトリへのリンクである。`FORCE=1` | リンク先のディレクトリの一覧が、実行の前後で同じ。警告が出る |
| IN-23 | `~/.config/aerospace/aerospace.toml` の内容が違う。バックアップの名前の場所に、別のファイルへのリンクを置く（時刻は `date` のスタブで固定する）。`FORCE=1` | リンク先のファイルも、`aerospace.toml` も変わらない |
| IN-24 | `~/.config/aerospace/aerospace.toml` が、リンク切れのリンクである | リンクが残り、リンク先が作られない |
| IN-25 | `~/Library/Fonts/sketchybar-app-font.ttf` が無い。ファイルが無い場合と、リンク切れのリンクである場合の両方で確かめる | 終了コード 0。記録に `curl` と `sketchybar --reload` が無い。cask での導入の案内が出る。一時 `HOME` の一覧が、実行の前後で同じ |
| IN-26 | 既にある `~/.zprofile` がある状態で、IN-19 の条件を実行する | `~/.zprofile` の内容が変わらない |
| IN-27 | `sudo -v` は成功し、`10_brew.sh` の中でインストーラの取得に失敗する（IN-18 の条件） | 終了コードが 0 以外。`10_brew.sh` が実行されている。`20_bundle.sh` 以降が 1 つも実行されない |
| IN-28 | `~/.config` が、リポジトリの写しの中のディレクトリへのリンクである | リポジトリの写しの一覧が、実行の前後で同じ。mise の設定もリンクされない。警告が出る |
| IN-29 | `~/.config` が、リポジトリの外の別のディレクトリへのリンクである | リンク先に設定が配置される（通常どおり） |
| IN-30 | `mise which node` は成功するが、`mise activate bash` が失敗するか、その出力の評価が失敗する。ni は未導入 | 終了コードが 0 以外。記録に `npm` が無い。失敗の一覧に `40_mise.sh` がある |
| IN-31 | `~/ws`、`~/ws/local`、`~/Cloud` のそれぞれが、リポジトリの写しの中のディレクトリへのリンクである。`ws_setup.sh` の単独の実行でも確かめる | リポジトリの写しの一覧が、実行の前後で同じ。警告が出る。保護の対象ではない側は通常どおり作られる |
| IN-32 | `10_brew.sh` は成功するが、そのあと `init.sh` での `brew shellenv` が失敗する | 終了コードが 0 以外。`20_bundle.sh` 以降が 1 つも実行されない。`DEBUG=1` では、Homebrew が無くても最後まで進む |
| IN-33 | `aerospace.toml` が、リポジトリの写しのファイルのハードリンクである。`FORCE=1` を指定する。置き換えに失敗する場合も確かめる | リポジトリの写しの一覧が、実行の前後で同じ。配置先は上書きされ、元の権限を保つ。失敗した場合は配置先が変わらない。どちらも一時ファイルが残らない |

対話が無いことは、実行ではなく静的に確かめる。
`init_static_test.sh` に、「`etc/init/` 配下の bash スクリプトに、標準入力から読む `read` が無い」ことを確かめる検査を足す（IN-20）。
Brewfile に `cask "font-sketchybar-app-font"` と `brew "shellcheck"` があることも確かめる（PR-A2）。ほかに導入するものが無く、消えても IN-25 などでは気付けないためである。
`.config/sketchybar/install.sh` が無いことと、フォントを直接ダウンロードする URL が、`docs/design/` を除く追跡対象のファイルに無いことも確かめる（PR #73）。
ファイルから読む `while read ... done < FILE` の形は対象外とする。

### 4.3 新しいターゲット（MD と LS は PR-A1、UP は PR-A2）

`make` を通した場合、レシピの失敗は `make` の終了コード 2 になる。
期待は「0 以外」とする。

| ID | 条件 | 期待 |
|---|---|---|
| UP-01 | macOS として `make upgrade` | 記録に `brew update`、`brew cleanup`、`brew upgrade`、`brew cleanup`、`mise upgrade` が、この順である。`--prune=all` を付けた `brew cleanup` が無い |
| UP-02 | `brew upgrade` のスタブが失敗を返す（そのあとの `brew cleanup` も失敗する場合も確かめる） | 終了コードが 0 以外。記録に、`brew upgrade` のあとの `brew cleanup` がある。`mise upgrade` と、`--prune=all` を付けた `brew cleanup` が無い。`brew cleanup --prune=all` を案内する文が出る。あとの `brew cleanup` が成功した場合は、その失敗の警告が出ない |
| UP-03 | Linux として `make upgrade`。`mise` は `PATH` に無く、`~/.local/bin/mise` にある | 記録に `sudo`、`apt-get` が無い。`mise upgrade` がある |
| UP-04 | macOS として `make upgrade`。`brew` がどこにも無い | 終了コードが 0 以外。記録に `sudo` と `curl` が無い |
| UP-05 | 充足している状態で `make init` を実行 | 記録に `brew update`、`brew upgrade`、`mise upgrade` が無い |
| UP-06 | 更新の前の `brew cleanup`（1 回目）のスタブが失敗を返す | 終了コード 0。警告が出る。記録に `brew upgrade` と `mise upgrade` がある |
| UP-07 | `brew upgrade` は成功し、更新のあとの `brew cleanup`（2 回目）が失敗する | 終了コードが 0 以外。記録に `mise upgrade` が無い |
| UP-08 | `brew update` のスタブが失敗を返す | 終了コードが 0 以外。記録に `brew cleanup`、`brew upgrade`、`mise upgrade` が無い |
| UP-09 | macOS として `make upgrade`。`mise upgrade` のスタブが失敗を返す（PR #73 より前の UP-06） | 終了コードが 0 以外。記録に、UP-01 と同じ 5 つの手順がこの順である。「更新が完了しました」が表示されない |
| UP-10 | `brew list --versions zsh` の結果が、`brew upgrade` の前後で変わる | 終了コード 0。手順は UP-01 と同じ。前の版と新しい版を含む案内が、ほかの手順の結果のあとに 1 回だけ出る |
| UP-11 | 前後で変わらない | 終了コード 0。案内が出ない |
| UP-12 | 前だけ、あとだけ、または両方で、版を調べるコマンドが失敗する（zsh が Homebrew に無い場合を含む） | 終了コード 0。手順は UP-01 と同じ。案内が出ない |
| UP-13 | `brew upgrade` が失敗し、版は変わっている | 終了コードが 0 以外。UP-02 の案内に続けて、zsh の案内が出る |
| UP-14 | 版が変わり、`mise upgrade`、または更新のあとの `brew cleanup` が失敗する | 終了コードが 0 以外。zsh の案内が出る |
| MD-01 | macOS として `make macos-defaults` | 記録に `defaults write` と `killall` がある。`LSQuarantine` が無い |
| MD-02 | Linux として `make macos-defaults` | 終了コードが 0 以外。記録に `defaults` と `killall` が無い |
| LS-01 | macOS として `make login-shell`。`dscl` のスタブが zsh と答える。`SHELL=/bin/bash` | 終了コード 0。記録に `sudo` と `chsh` が無い |
| LS-02 | `dscl` のスタブが bash と答える。zsh の場所は `/etc/shells` に無い | 記録に `sudo tee -a /etc/shells` と `chsh -s` がある |
| LS-03 | Linux として実行。`getent` のスタブが zsh と答える | 終了コード 0。記録に `sudo` と `chsh` が無い |

`/etc/shells` は実物を読む。書き込みは `sudo` のスタブが受けるため、実物は変わらない。

### 4.4 Linux の初期化（`etc/test/init_linux_test.sh`、PR-B）

`apt-get`、`apt-cache`、`dpkg-query`、`sudo`、`mise`、`npm`、`zsh`、`gh`、`curl`、`gpg`、`gsettings` のスタブを使う。

| ID | 条件 | 期待 |
|---|---|---|
| LX-01 | すべて導入済み | 終了コード 0。記録に `sudo`、`apt-get`、`curl` が無い |
| LX-02 | `tmux` だけ未導入 | 記録に `sudo apt-get update` が 1 回、`sudo apt-get install -y tmux` が 1 回ある。ほかのパッケージの `install` が無い |
| LX-03 | `tmux` の状態が `config-files`（設定だけが残っている） | LX-02 と同じ |
| LX-04 | `build-essential` だけ未導入。`gcc` と `make` のスタブはある | 記録に `build-essential` の `install` がある |
| LX-05 | `dpkg-query` のスタブが、問い合わせ自体に失敗する（終了コード 2） | 終了コードが 0 以外。記録に `sudo` が無い |
| LX-06 | 任意の `mosh` が未導入で、`apt-cache show mosh` が失敗する | 終了コード 0。警告が出る。記録に `sudo` が無い |
| LX-07 | 任意の `mosh` が未導入で、候補はあるが、`install` が失敗する | 終了コード 0。警告が出る |
| LX-08 | `gh` のスタブが無い。`curl` は成功する | 鍵を置く処理、リポジトリの設定、`gh` の `install` が、この順で記録にある。鍵を置けなければ、リポジトリの設定を書かずに失敗する |
| LX-09 | ni が導入済み（`npm ls -g` が 0） | 記録に `npm install` が無い |
| LX-10 | `mise` が `PATH` に無く、`~/.local/bin/mise` にある | 記録に `curl`（mise のインストーラの取得）が無い |
| LX-10 の補足 | `mise` がどこにも無く、呼び出し元に `MISE_VERSION`、`MISE_MINIMUM_RELEASE_AGE`、`MISE_INSTALL_PATH` などがある | インストーラには、決めた 2 つの環境変数だけが渡る（`05b-sources.md` 3 章）。`~/.local/bin/mise` に入る（PR-10A） |
| LX-11 | `SHELL=/bin/bash` で、すべて導入済み | 記録に `sudo` と `chsh` が無い |
| LX-12 | すべて導入済みで 2 回続けて実行 | 2 回目の前後で、一時 `HOME` の一覧が同じ。リポジトリの写しも同じ |
| LX-13 | リポジトリの写しの `etc/init/linux/` に、番号の無いスクリプトを置く | 実行されない |
| LX-14 | dnf として実行。すべて導入済み | 記録に `sudo` が無い。`groupinstall` が無い |
| LX-15 | pacman として実行。すべて導入済み | 記録に `sudo` が無い |
| LX-16 | pacman として実行。`tmux` だけ未導入 | 記録に `sudo pacman -S --needed --noconfirm tmux` がある。`-Sy` と `-Syu` が無い |
| LX-17 | pacman として実行。`install` が失敗する | 終了コードが 0 以外。`pacman -Syu` を案内する文が出る。記録に `-Syu` の実行が無い |
| LX-18 | `dpkg-query` のスタブが問い合わせ自体に失敗し（終了コード 2）、`zsh` のスタブが無い | 終了コードが 0 以外。記録に `sudo`、`chsh`、`gsettings` が無い。`20_mise.sh` 以降が実行されない |
| LX-19 | すべて導入済みで、`zsh` のスタブだけが無い（`dpkg-query` は導入済みと答える） | `30_zsh.sh` が失敗として報告される。記録に `sudo` が無い |
| LX-20 | `20_mise.sh` が失敗する（`mise` が無く、`curl` のスタブが失敗する） | 終了コードが 0 以外。`30_zsh.sh` と `40_settings.sh` は実行されている。失敗の一覧に `20_mise.sh` がある |
| LX-21 | 任意の `shellcheck` が未導入で、候補がある | 記録に `shellcheck` の `install` がある |
| LX-22 | 任意の `shellcheck` が未導入で、候補が無い | 終了コード 0。警告が出る。記録に `sudo` が無い |
| LX-23 | `~/ws` が、リポジトリの写しの中のディレクトリへのリンクである（`~/ws/local` でも確かめる） | リポジトリの写しの一覧が、実行の前後で同じ。警告が出る |
| LX-24 | `~/.config` が、リポジトリの写しの中のディレクトリへのリンクである（`~/.config/mise` と `conf.d` でも確かめる） | リポジトリの写しの一覧が、実行の前後で同じ。mise の設定がリンクされない |
| LX-25 | `mise activate` のスタブが失敗する（出力の評価に失敗する場合も確かめる） | 終了コードが 0 以外。記録に `npm` が無い。失敗の一覧に `20_mise.sh` がある |
| LX-26 | dnf として実行。`gcc-c++` だけ未導入 | 記録に `sudo dnf install -y gcc-c++` がある。ほかのパッケージの `install` が無い |
| LX-27 | `gh` のスタブが無い。pacman として実行 | 記録に `-Sy` と `-Syu` が無い |
| LX-28 | `gh` のスタブが無い。`curl` のスタブが失敗する | 終了コードが 0 以外。記録に `sudo` が無い。`20_mise.sh` 以降が実行されない |
| LX-29 | `gh` のスタブが無い。`curl` のスタブが、空のファイルを返して成功する | LX-28 と同じ |
| LX-30 | pacman として実行。`tmux` が未導入。`git` の問い合わせが `error: could not open file .../desc` を出し、終了コード 0 を返す（dnf でも、`error:` の行と終了コード 0 の組み合わせで確かめる） | 終了コードが 0 以外。記録に `sudo` が無い。`20_mise.sh` 以降が実行されない。`warning:` の行だけなら、`tmux` だけが入る |
| LX-31 | `gh` のスタブが無く、パッケージは導入済み（apt、dnf、pacman） | 終了コード 0。警告が出る。記録に `sudo` と `curl` が無い |
| LX-32 | `gh` のスタブが無く、そのパッケージの問い合わせに失敗する（apt、dnf、pacman）。`tmux` が未導入 | 終了コードが 0 以外。記録に `sudo` が無い。`20_mise.sh` 以降が実行されない |
| LX-33 | dnf として実行。`gcc` が未導入。`dnf check-update` の終了コードが 0、100、1 | 0 と 100 では `gcc` が入る。1 では、`install` を実行せずに失敗し、`20_mise.sh` 以降が実行されない |
| LX-34 | `mise` が無く、インストーラの検証に失敗する（署名なし、別の鍵、期限切れ、公開鍵のファイルの指紋が違う、gpg が無い） | 終了コードが 0 以外で、理由が出る。インストーラは実行されず、一時ファイルが残らない。検証の途中で中断されたときも残らない（PR-10A） |
| LX-35 | `gh` のスタブが無く、鍵の主鍵が条件を満たさない（以前の鍵だけ、一覧に無い鍵が混ざる、無い） | 終了コードが 0 以外。記録に `sudo` が無い。`20_mise.sh` 以降が実行されない（PR-10A） |
| LX-36 | `gnupg`（dnf は `gnupg2`）だけ未導入 | そのパッケージだけが入る。`gh` も無い場合は、gnupg の導入、鍵の照合、鍵の配置の順になる（PR-10A） |
| LX-37 | `10_install.sh` と `20_mise.sh` の一時ディレクトリを消せない（一般ユーザーだけ）。導入に成功する場合、検証に失敗する場合、検証の途中で止められる場合（`20_mise.sh` だけ） | 終了コードと、警告のほかの出力が、消せる場合と同じである。止められる場合を除き、残った場所を 1 行で警告する |

LX-05 は、dnf と pacman でも確かめる。

`gsettings` のスタブは記録だけを行う。`40_settings.sh` の `gsettings` の処理は変更しないため、LX-18 を除いて、呼び出しがあることは期待にも禁止にも含めない。

### 4.5 `ws_setup.sh`（`etc/test/osx/init_workspace_test.sh`、PR-A2）

| ID | 条件 | 期待 |
|---|---|---|
| WS-01 | テストが自分で作った、空白を含む一時 `HOME` に、Google Drive のディレクトリを作る | Google Drive へのリンクが作られる |
| WS-02 | 空白を含まない一時 `HOME` で同じ | 同上（従来の動作が変わらない） |
| WS-03 | `~/ws/assets` が、相対パス（`local/assets/`）のリンクとして既にある | 警告が出ない。リンクが変わらない |
| WS-04 | `~/ws/assets` が、別のディレクトリを指すリンクとして既にある | 警告が出る。リンクが変わらない |

`TMPDIR` に空白があるかどうかに頼らず、テストが `new_tmp_dir` の下に `home dir` のような名前のディレクトリを作る。

### 4.6 `make update`（`etc/test/update_test.sh`、PR-C）

一時ディレクトリに、元のリポジトリ（bare）、その写し、submodule 用のリポジトリを作って確かめる。
実際のリポジトリと、その submodule には触れない。

- git は、利用者の設定を読まない状態で実行する（`GIT_CONFIG_GLOBAL=/dev/null`、`GIT_CONFIG_NOSYSTEM=1`、`GIT_DIR` と `GIT_WORK_TREE` を引き継がない）。フックと署名は使わない。
- ローカルのパスからの submodule の取得を許す設定（`protocol.file.allow=always`）は、テストの中の、使い捨てのリポジトリに対するコマンドにだけ渡す。`make` のレシピから起動される git にも届くよう、`-c` ではなく、環境変数 `GIT_CONFIG_COUNT`、`GIT_CONFIG_KEY_n`、`GIT_CONFIG_VALUE_n` を使う。設定ファイルには書かない。
- `make update` を、テスト用のリポジトリに置いた `Makefile` の写しで実行する。

| ID | 条件 | 期待 |
|---|---|---|
| UD-01 | master にいて、元に新しいコミットがある | 取り込まれる |
| UD-02 | 追跡先のある別のブランチにいて、元の master にだけ新しいコミットがある | master のコミットが取り込まれない |
| UD-03 | 手元と元の両方に、独自のコミットがある | 終了コードが 0 以外。`HEAD` と作業ツリーが変わらない |
| UD-04 | 手元だけにコミットがある | 終了コード 0。`HEAD` が変わらない |
| UD-05 | 追跡先の無いブランチにいる | 終了コードが 0 以外。`HEAD` と作業ツリーが変わらない |
| UD-06 | submodule の元に、記録より新しいコミットがある。記録は変わっていない | 実行後の submodule のコミットが、記録と一致する。`git status --porcelain` が空 |
| UD-07 | 元のリポジトリで、submodule の記録が新しいコミットへ進んでいる | 実行後の submodule のコミットが、新しい記録と一致する |
| UD-08 | submodule が初期化されていない写し | submodule が取得され、記録と一致する |

UD-07 が要るのは、UD-06 だけだと、submodule の処理を削除しても通ってしまうためである。

### 4.7 zsh の `FPATH`（`etc/test/zsh_fpath_test.sh`）

環境変数を引き継がず、一時 `HOME` で zsh を実行する。
`brew` は、`brew shellenv` の出力のうち `fpath` に関係する 2 行だけを出力するスタブにする。
`00_base.zsh` は `/opt/homebrew/bin/brew` を直接見ているので、その場所だけをスタブに置き換えた写しを読み込む。

| ID | 条件 | 期待 |
|---|---|---|
| FP-01 | ファイルの書き方（zsh が無くても実行する） | `00_base.zsh` の `brew shellenv` の直後が `typeset +x FPATH`。`.zshenv` の宣言が `typeset -gU fpath`。`colors` の呼び出しがすべて、エラーを出さない書き方である |
| FP-02 | `00_base.zsh` の写しを読み込む。`FPATH` が先に export されている場合と、いない場合 | 写しの中で brew に触れる行が、スタブに置き換えた 2 行と完全に一致する（一致しなければ失敗とし、写しを実行しない）。子のプロセスの環境に `FPATH` が無い。`fpath` の中身は残る。対照：`typeset +x FPATH` を外すと、`FPATH` がある |
| FP-03 | 存在しない場所だけの `FPATH` を引き継いで、`.zshenv` と `20_completion.zsh` を読み込む | 終了コード 0。標準エラーに何も出ない。正しい `FPATH` では `colors` が使える。対照：以前の書き方に戻すと、エラーが出る |
| FP-04 | `FPATH` を引き継がずに `.zshenv` を読み込む | 子のプロセスの環境に `FPATH` が無い。以前の宣言（`-x` 付き）での結果も、ログに記録する。重複した場所を含む `FPATH` を引き継いだとき、重複が除かれ、`fpath` の中身と順序が以前の宣言と同じである |

「対照」は、修正を外した写しで問題が再現することを確かめる検査である。再現しなければ失敗とする。

---

## 5. PR の分割

| 順 | PR | 内容 | 解消する課題 |
|---|---|---|---|
| 1 | PR-C | `make update`、`.NOTPARALLEL:`、UD | I-2、I-4 |
| 2 | PR-A1 | テストの土台（`init_helpers.sh`）、`init.sh`、`Makefile` の引用符、macOS のスクリプト、設定ファイルの保護、`ws_setup.sh` のリポジトリの保護、`make macos-defaults`、`make login-shell`（共通のスクリプトと macOS 分）、IN、MD、LS | I-1、I-3、I-6（macOS）、I-8、I-10（macOS）、S-6 |
| 3 | PR-A2 | `make upgrade`、`ws_setup.sh`、UP、WS | I-7 |
| 4 | PR-B | Linux のスクリプト、Linux での「失敗しても残りを実行する」の適用、LX | I-6（Linux）、I-9、I-10（Linux） |

PR-C は小さく、ほかと独立しているため、最初に作る。
PR-A2 と PR-B は PR-A1 のテストの土台を使うため、PR-A1 のあとに作る。PR-A2 と PR-B の順序は問わない。

**PR-A1 の時点での Linux の動作**

PR-A1 は共通の `init.sh` を変更するが、Linux の動作は次の 1 点を除いて変わらない。

- `init.sh` が番号付きのスクリプトだけを実行するようになる。Linux のスクリプトは既にすべて番号付きであり、実行されるものは同じである。

Linux では、PR-B まで、最初の失敗で止まる動作を保つ（3.2 節）。
`chsh` と `/etc/shells` への追記も、PR-B まで `30_zsh.sh` に残る。
`login_shell.sh` は PR-A1 で作り、Linux の経路も含めて LS-03 で確かめるが、`30_zsh.sh` から同じ処理を外すのは PR-B である。

---

## 6. 判断事項

### 6.1 `LSQuarantine` を変更する設定の削除（決定済み）

利用者は 2026-12-25 に、`macos_defaults.sh` 22 行目の削除を承認した。
既に変更されているマシンの設定は、スクリプトでは元に戻さない。
既定に戻す方法は、README に任意の手順として書く（3.13 節）。

### 6.2 AeroSpace と SketchyBar の設定の配置方式

今回は、コピーのまま変えない（2.3 節）。
リンクへ変えると、手元で編集した内容の扱いと、SketchyBar が実行権限を必要とする点を、あわせて決める必要がある。
`make init` の安全化とは別の変更であり、別の設計として扱う。

### 6.3 ターゲットの名前

`make upgrade`、`make macos-defaults`、`make login-shell` とする。
`make update`（リポジトリの更新）と `make upgrade`（ツールの更新）は名前が近いが、`apt` や `brew` の使い分けと同じである。

---

## 7. 挙動の変更

| 対象 | 変更前 | 変更後 |
|---|---|---|
| `make init`（macOS） | Homebrew と全パッケージを更新する | 更新しない。不足分だけを入れる |
| `make init`（macOS） | 毎回 `sudo` のパスワードを求める | dotfiles のスクリプトは、Homebrew がどこにも無いときだけ求める。不足分の導入中に、外部のインストーラが求めることはある |
| `make init`（macOS） | Brewfile のバックアップをリポジトリに作る | 作らない |
| `make init`（macOS） | Brewfile の導入に失敗しても成功と報告する | 不足が残れば失敗と報告する |
| `make init`（macOS） | macOS のシステム設定を書き込み、Finder などを再起動する | 何もしない。`make macos-defaults` で実行する |
| `make init`（macOS） | AeroSpace の設定があると、上書きするかを尋ねる | 尋ねない。`FORCE=1` のときだけ上書きする。バックアップは時刻付きの名前で作る |
| `make init`（macOS） | SketchyBar の `plugins/` と `items/` を毎回上書きする | 内容が違うファイルは変更しない。`FORCE=1` のときだけ上書きする |
| `make init`（macOS） | AeroSpace か SketchyBar が無いと、そこで止まる | 警告を出して続ける |
| `make init` | 1 つのスクリプトが失敗すると、そこで止まる | 土台（`10_brew.sh`、`10_install.sh`）の失敗では止まる。それ以外では残りを実行し、最後に失敗の一覧を出して、失敗として終わる |
| `make init`（macOS、Homebrew の導入時） | 既にある `~/.zprofile` に 1 行を追記する | 追記しない |
| `make init`（Linux） | zsh が無いと、`30_zsh.sh` も自分で導入する | 導入は `10_install.sh` だけが行う |
| `make init` | `SHELL` が zsh でないと、`/etc/shells` への追記と `chsh` を実行する | 実行しない。`make login-shell` で実行する |
| `make init`（Linux） | 毎回 `sudo apt-get update` と `install` を実行する | 不足があるときだけ実行する |
| `make init`（Fedora） | `Development Tools` のグループを入れる | `gcc`、`gcc-c++`、`make` を入れる |
| `make init`（Arch） | `pacman -Sy` のあとに個別のパッケージを入れる | 一覧を更新せず、`pacman -S --needed` で入れる |
| `make init` | ni を毎回入れ直す | mise の Node の環境に無いときだけ入れる |
| `make macos-defaults` | （`make init` の一部） | 独立したターゲット。`LSQuarantine` を変更しない |
| `make login-shell` | （`make init` の一部） | 独立したターゲット。現在のログインシェルを OS に問い合わせて判定する |
| `make init`（macOS） | SketchyBar のフォントが無いと、固定の版を直接ダウンロードする | ダウンロードしない。cask での導入を案内する |
| `make upgrade` | なし | Homebrew のパッケージと mise のツールを更新する |
| `make update` | 常に master を取り込み、submodule を最新へ動かす | 現在のブランチを取り込み、submodule は記録どおりにする |
| `make -j` | ターゲットが並列に実行されうる | 直列に実行される |
| `etc/init/osx/zsh.sh` | この名前 | `70_zsh.sh` |

---

## 8. 受け入れ条件

**PR-C**

1. `make test` が ubuntu-latest と macos-latest の CI で成功する。
2. UD-01 から UD-08 が、両 OS の CI で実行されて成功する。
3. `make update` のテストが、実際のリポジトリ、その submodule、利用者の git の設定に触れない。
4. README と `00-roadmap.md`（I-2、I-4 を解消済みに）が更新されている。

**PR-A1**

5. `make test` が両 OS の CI で成功する。
6. IN-01 から IN-33、MD-01、MD-02、LS-01 から LS-03 が、両 OS の CI で実行されて成功する。
7. テストの実行中に、本物の `brew`、`sudo`、`defaults`、`killall`、`chsh`、`npm`、`mise`、`curl` が呼ばれていないことを、PR の説明で根拠とともに示す（`PATH` の構成、`DOTFILES_BREW_PREFIX` の値、記録の内容）。
8. `make test` の実行によって、リポジトリの中に新しいファイルが作られず、既にあるファイルが変更されない。空白を含む `TMPDIR` でも `make test` が成功する。
9. Linux として `make init` を実行したときの動作が、5 章に書いた 1 点を除いて変わらないことを、PR の説明で示す。
10. README、`STRUCTURE.md`、`make help`、`00-roadmap.md`（I-1、I-3 を解消済みに、I-6 と I-10 は macOS 分が解消済み、I-8、I-9、I-10、S-6 を追加）が更新されている。

**PR-A2**

11. `make test` が両 OS の CI で成功する。
12. UP-01 から UP-06（番号は当時のもの。いまの一覧は 4.3 節）、WS-01 から WS-04 が実行されて成功する。UP は両 OS の CI で、WS は macos-latest の CI で実行される（`init_workspace_test.sh` は `osx/` にあるため）。
13. README、`make help`、`00-roadmap.md`（I-7 を解消済みに）が更新されている。

**PR-B**

14. `make test` が両 OS の CI で成功する。
15. LX-01 から LX-33 が、両 OS の CI で実行されて成功する。
16. `00-roadmap.md` の I-6、I-9、I-10 が解消済みになっている。

**利用者の Mac での確認（PR-A1 のマージ後）**

17. `make init` を実行し、dotfiles のスクリプトからパスワードも質問も求められず、パッケージの更新が始まらないことを確かめる。Brewfile に不足があった場合は、その導入のために、外部のインストーラが認証を求めることがある。
18. 実行後の `make doctor` で、mise の設定に関する警告が消えている。
19. 続けてもう一度 `make init` を実行し、何も導入されず、設定の再読み込みも行われないことを確かめる。

---

## 9. 利用者の Mac で、マージ後に起きること

PR-A1 のマージ後に初めて `make init` を実行すると、次のことが起きる。事前に知っておくべき点である。

- mise の設定がリンクされる。`node = "lts"` の指す版が導入済みの版より新しければ、新しい Node が追加される。
- doctor が不足と報告しているツール（`go`、`uv` など）が導入される。
- Brewfile にあって未導入のもの（`zoxide`、`tree-sitter-cli` など）が導入される。
- `~/.config/sketchybar/` と `~/.config/aerospace/` のファイルは、リポジトリと内容が違っていても変更されず、警告が出る。リポジトリの内容にしたい場合は、`FORCE=1 make init` を実行する。

---

## 10. レビュー指摘への対応

### 10.0 3 回目のレビュー（第 3 版に対して。承認）

| 指摘 | 対応 |
|---|---|
| 上位のディレクトリがリンクの場合の保護 | 採用。配置先の物理的な場所がリポジトリの中なら書き込まない。確認は `mkdir -p` の前に行う。バックアップに失敗したら上書きしない（3.5 節、IN-28、IN-29） |
| IN-27 の条件の取り違え | 採用。IN-18 の条件に改めた |
| 3.7 節と 11 章の利用者名の取得 | 採用。`id -un` に統一した |
| `DOTFILES_BREW_PREFIX` が空の場合 | 採用。失敗とする（3.2 節） |
| 充足している状態のフォントの記述 | 採用（2.1 節） |

### 10.1 2 回目のレビュー（第 2 版に対して）

| 指摘 | 対応 |
|---|---|
| P1-1 Linux で、前段の失敗のあとに後続が導入や `chsh` を行う | 採用。土台のスクリプトと `sudo -v` の失敗では止める。Linux の zsh の導入は `10_install.sh` だけにする。Linux で残りを実行する変更は PR-B で行う（3.2 節、3.7 節、5 章、LX-18 から LX-20、IN-27） |
| P1-2 空白を含む `TMPDIR` で `make init` を起動できない | 採用。`Makefile` のレシピを引用符で囲む。探索先は単一の `DOTFILES_BREW_PREFIX` とし、指定があれば実物を探索しない（3.2 節、4.1 節、IN-21、条件 8） |
| P2-1 「ネットワークから何も取得しない」は保証が強い | 採用。dotfiles のスクリプトが自分から取得しないことに限定した。充足している状態の定義に、ni、フォント、任意のパッケージを加えた（2.1 節） |
| P2-2 設定ファイルの保護 | 採用。リンクの判定を最初に行い、配置先のディレクトリのリンク、通常のファイル以外、バックアップ先、フォントを保護する（3.5 節、IN-22 から IN-25） |
| P2-3 `.zprofile` への追記 | 採用。削除する（3.3 節、IN-26） |
| PR の分割 | 採用。4 本にした（5 章） |
| 実装担当への申し送り | 11 章に記録した |

### 10.2 1 回目のレビュー（第 1 版に対して）

| 指摘 | 対応 |
|---|---|
| P1-1 保証を、初回、不足あり、充足済みに分ける | 採用。2.1 節を「どの状態でも守ること」「充足している状態での再実行で守ること」「対象外」に分けた。比較の対象も定めた |
| P1-1 ログインシェルの変更を分ける | 採用。`make login-shell` を新設し、判定に `SHELL` を使わない（3.7 節、IN-05、LX-11、LS-01 から LS-03） |
| P1-1 `20_bundle.sh` が不足を成功にしない | 採用。不足が残れば失敗とする。あわせて、`init.sh` は失敗があっても残りを実行し、最後にまとめて失敗とする（3.2 節、3.3 節、IN-15） |
| P1-1 GNOME の設定 | 今回は `make init` に残し、対象外であることを 2.1 節と 2.3 節に明記した |
| P1-2 mise の「不足」の定義 | 採用。mise の定義（指定を満たす版が無い）に従うとし、LTS の移行で新しいメジャーが追加されることを明記した（1.4 節、2.1 節、3.4 節、9 章） |
| P1-2 ni の判定 | 採用。`npm ls -g` で判定し、状態を持つスタブで確かめる（3.4 節、IN-06、IN-07） |
| P1-2 `~/.local/bin/mise` の検出 | 採用（3.4 節、3.8 節、LX-10、UP-03） |
| P1-3 スタブが欠けても本物が動かない隔離 | 採用。Homebrew の探索先を差し替え、`env -i`、絶対パスの `make`、禁止コマンドの失敗、リポジトリの写し、内容まで含めた比較を定めた（3.2 節、4.1 節）。「Homebrew が無い経路はテストしない」を取り下げ、疑似プレフィックスで確かめる（IN-16 から IN-19） |
| P1-3 IN-05 が対話の分岐を通らない | 採用。対話が無いことは静的に確かめる（IN-20） |
| P1-3 `make` 経由の終了コード | 採用。「0 以外」とした（4.3 節） |
| P1-4 パッケージの状態の判定 | 採用。`dpkg-query` の状態の完全一致、問い合わせの失敗の区別、実際のパッケージ名での確認（3.9 節、LX-03 から LX-05） |
| P1-4 Arch の部分更新 | 採用。`-Sy` をやめ、`-S --needed` にする（3.9 節、LX-16、LX-17） |
| P1-4 任意のパッケージで毎回 `sudo` になる | 採用。候補の有無を `sudo` なしで先に確かめる（3.9 節、LX-06、LX-07） |
| P2 U-2 から U-4 の限定 | 採用。確認結果を 1.4 節に記録し、`HOMEBREW_NO_INSTALL_CLEANUP=1`、探索のあとの `sudo -v`、延長の処理の削除、`curl` の失敗を隠さない変更を入れた（3.2 節、3.3 節） |
| P2 Linux も番号付きだけを実行する | 採用（3.2 節、LX-13、IN-13） |
| P2 SketchyBar の上書きと権限 | 採用。`FORCE=1` に統一し、権限は管理するファイルに限り、リンクはたどらない（3.5 節、IN-09 から IN-11） |
| P2 WS-01 の `HOME` | 採用。テストが自分で空白を含むディレクトリを作る（4.5 節） |
| P2 `make update` の文言と UD の追加 | 採用（3.11 節、UD-04、UD-05、UD-07、UD-08、4.6 節の git の隔離） |
| P2 `make -j install` の順序 | 採用。`.NOTPARALLEL:` を置く（3.11 節） |
| 規模と順序 | 採用。PR-C を最初にした（5 章） |
| 受け入れ条件の I-6 | 採用。macOS 分は PR-A1、Linux 分は PR-B で解消とした（8 章） |
| 6.1 節 | 利用者が削除を承認した。効果を断定せず、Gatekeeper 全体の設定と混同しない書き方にした（1.1 節、3.13 節） |

### 10.3 実装中に見つかった設計の不足（PR-A1）

| 不足 | 見つけた経緯と対応 |
|---|---|
| `40_mise.sh` の設定のリンクが、リポジトリの中に書き込むことがある | PR-A1 の実装中に、`~/.config` がリポジトリの中を指し、mise の設定が未リンクの状態を使い捨ての写しで再現したところ、`.config/mise/conf.d/dotfiles.toml` がリポジトリの中に作られ、2.1 節と、3.4 節の「設定のリンクは変えない」が両立しないと分かった。物理的な場所がリポジトリの中なら、警告してリンクを行わないことにした（3.4 節、IN-28） |

### 10.4 PR-A1 のコードレビュー（`e7d57ce` に対して）

| 指摘 | 対応 |
|---|---|
| P1-1 `mise activate` の失敗後に `npm` が実行される | 採用。取得と評価の失敗をどちらも確かめ、`npm` を呼ばずに失敗とする（3.4 節、IN-30） |
| P1-2 ワークスペースのリンク経由でリポジトリに書き込む | 採用。PR-A1 で保護する。I-7 は PR-A2 のままとする（3.10 節、IN-31） |
| P2-1 Homebrew の導入後の再有効化の失敗を無視する | 採用。`10_brew.sh` の成功直後に、`init.sh` でも使えることを必須とする（3.2 節、IN-32） |
| P2-2 `FORCE=1` がハードリンクされたファイルを変更する | 採用。一時ファイルに用意してから、名前を置き換える（3.5 節、IN-33） |
| P2-3 `mise install` の削除をテストが検出できない | 採用。IN-06 で呼び出しの回数を確かめる |
| P3-1 `macos_defaults.sh` が設定の失敗を成功として扱う | 今回は見送る（任意の指摘）。既存の動作である |

### 10.5 Mac での確認で見つかった問題（2026-12-26）

利用者が、PR-A1 のマージ後に自分の Mac で `make init` を実行した。
パスワードも質問も求められず、更新も始まらず、不足分だけが導入され、失敗があっても残りが実行された。
ただし、`20_bundle.sh` が 4 件の不足（`font-sketchybar-app-font`、`google-chrome`、`github.copilot`、`github.copilot-chat`）で失敗し、ほかにも直すべき表示があった。

| 問題 | 原因 | 対応 |
|---|---|---|
| (a) VS Code の拡張 `github.copilot` と `github.copilot-chat` を導入できない | `github.copilot-chat` は現在の VS Code に組み込まれており、拡張としては導入できない。`github.copilot` も同じエラーで失敗する | PR-A2 で Brewfile から 2 行を削除 |
| (b) cask の `font-sketchybar-app-font` を導入できない | `60_sketchybar.sh` のフォールバックが以前に直接ダウンロードした別の版（v2.0.32）が `~/Library/Fonts` にあり、cask（3.0.56）が導入を拒否した | 利用者が cask で入れ直した。PR-A2 でフォールバックを削除（3.5 節、IN-25） |
| (c) cask の `google-chrome` を導入できない | Homebrew を通さずに導入した Chrome があり、cask が引き取れなかった | 利用者が Homebrew で入れ直した。Brewfile は変更しない |
| (d) `~/ws` の下の正しいリンク 4 件に警告が出る | リンク先が相対パスで作られているのに、`ensure_symlink` が `readlink` の文字列と絶対パスを比べている | PR-A2 で、物理的な場所でも比べる（3.10 節、WS-03、WS-04） |
| (e) Homebrew が、信頼されていないタップとして `muesli/tap` を警告する | Brewfile に登録されているが、どの行にも使われていない | PR-A2 で Brewfile から削除 |
| (f) `make doctor` に、hook が使う `shellcheck` が無いという警告が残る | `claude/settings.json` の hook が使うが、Brewfile に無かった | PR-A2 で Brewfile に追加。Linux で導入の対象にするかは PR-B で決める |

利用者による対処のあとの `make doctor` は、44 passed、2 warnings、0 failed、4 skipped だった。
残った警告は、tmux のプラグイン 2 件（利用者が tmux の中で導入する）と、(f) である。
mise に関する警告はすべて消えた。

8 章の条件 17 と条件 18 は満たされた。
条件 19 は、PR-A2 のマージ後に利用者が確かめる。

(b) と同じ原因になる古い導入スクリプト（`.config/sketchybar/install.sh`）が残っていた。
フォントを直接ダウンロードするほか、既にある設定を上書きし、続けるかを対話で尋ねるものだった。
PR #73 で削除し、導入を `make init` に一本化した。`.config/sketchybar/README.md` も、実際の設定に合わせた。
古い手順が戻らないことは、`init_static_test.sh` で確かめる。

### 10.6 PR-A2 のコードレビュー（`c33935f` に対して。承認）

| 指摘 | 対応 |
|---|---|
| P2-1 `mise upgrade` の失敗を無視する変更をテストが検出できない | 採用。UP-06 を足す（4.3 節。PR #73 で UP-09 に改めた） |
| P3-1 `same_directory` が、末尾に改行のあるパスを誤って同じ場所と判定する | 今回は見送る（任意の指摘）。影響は表示だけで、既存のリンクは変わらない。直す場合は `-ef` で比べる |
| P3-2 フォントの cask が Brewfile から消えたことをテストが検出できない | 採用。`shellcheck` とあわせて静的テストで確かめる（4.2 節） |

### 10.7 実装中に見つかった設計の不足（PR-B）

| 不足 | 対応 |
|---|---|
| dnf の判定を `rpm -q <パッケージ>` とすると、別の名前のパッケージが提供するものを、導入済みと判定できない。Fedora 40 以降では `wget` を `wget2-wget` が提供するため、`make init` のたびに `sudo` が要る。2.1 節の保証が成り立たない | `rpm -q --whatprovides` で問い合わせる（3.9 節）。実物の Fedora では確かめていない |
| `dpkg-query` は、同じ名前で別のアーキテクチャの記録があると、状態を続けて出力する。`installed` との一致だけでは、導入済みと判定できない | 書式に改行を足し、`installed` の行があるかで判定する（3.9 節） |

### 10.8 PR-B のレビューで見つかった問題（`221ff9f` に対して）

| 問題 | 対応 |
|---|---|
| apt での GitHub CLI の導入は、`curl` の出力を `sudo dd` に直接渡すため、署名鍵の取得に失敗しても止まらない。空の鍵とリポジトリの設定が残り、以後の `apt-get update` が失敗し続ける（以前からの問題） | 鍵を一時ファイルに取得し、確かめてから置く（3.9 節、LX-08、LX-28、LX-29） |
| doctor は、「Linux の初期化は `shellcheck` を導入しない」という前提で、手動での導入を案内する。PR-B で `shellcheck` を任意のパッケージに加えたため、実態と合わない | `shellcheck` を、`make init` が導入を試みるものとして扱う（`doctor_test.sh` の T-35）。`git`、`make`、`ghq` の扱いは変えない |

### 10.9 PR-B のコードレビュー（`5218bbc` に対して）

| 指摘 | 対応 |
|---|---|
| P1-1 pacman が、エラーを出しても終了コード 0 で終わる場合がある。導入済みと判定し、`sudo` での導入に進む | 採用。終了コードにかかわらず、`error:` の行があれば失敗とする（3.9 節、LX-30）。rpm では再現していないが、同じ防御を入れる |
| P2-1 `gh` のパッケージが導入済みかを確かめない | 採用。はじめの問い合わせに加え、導入済みなら警告だけを出す（3.9 節、LX-31、LX-32）。無くても続けられるため、失敗にはしない。`apt-get install --no-upgrade` は使わない。未導入だと確かめたものだけを渡すため、効果が無い |
| P2-2 `dnf check-update` の失敗を無視する | 採用。0 と 100 だけを成功とする（3.9 節、LX-33） |
| 署名鍵の取得に失敗したときの「`sudo` を呼ばずに」が不正確 | 採用。GitHub CLI のための `sudo` に限定した（3.9 節） |

レビュー担当が、Fedora と Arch のコンテナで、問い合わせの未導入時の出力と終了コードが 3.9 節のとおりであることを確かめた。

### 10.10 `make upgrade` の実機での確認で見つかった問題（2026-12-26）

利用者が自分の Mac で `make upgrade` を実行した。

| 回 | 結果 |
|---|---|
| 1 回目 | `brew upgrade` の途中で容量が無くなり（`No space left on device`）、失敗した。47 個を更新し、6 個が未更新のまま残った |
| 対処 | 利用者が `brew cleanup --prune=all` を実行し、約 8 GB を空けた |
| 2 回目 | 最後まで成功した。`make doctor` は 45 passed、1 warning、0 failed だった |

| 問題 | 原因 | 対応 |
|---|---|---|
| 容量不足で失敗したときに、容量を空けるための `brew cleanup` が実行されない | 途中で失敗したら、そこで止まる手順だった | PR #73 で、片付けを更新の前にも行い、`brew upgrade` が失敗しても、あとの片付けを実行する。キャッシュをすべて消す方法を案内する（3.8 節、UP-01、UP-02、UP-06 から UP-08） |

### 10.11 PR #73 のレビュー（`b0a335f` に対して。承認）

| 指摘 | 対応 |
|---|---|
| P3-1 `brew upgrade` だけが失敗したときに、「更新のあとの片付けにも失敗しました」と無条件で表示する誤った実装を、UP-02 が検出できない | 採用。あとの `brew cleanup` が成功した場合に、この警告が出ないことを UP-02 で確かめる（4.3 節） |
| P3-2 フォントを直接ダウンロードする手順の検査の範囲を広げる | 見送る。URL を紹介するだけの文書にも反応するためである |

### 10.12 実機で見つかった問題：zsh の更新のあとの古い `FPATH`（2026-12-27）

2026-12-26 の `make upgrade` で、Homebrew の zsh が 5.9.2 から 5.9.3 に更新された。
そのあと、更新の前から開いていたシェルと、そこから起動した Claude Code の中で、zsh を起動するたびに `.zshenv:38: colors: function definition file not found` が出た。
新しく開いたターミナルでは出なかった。

利用者が自分の Mac で確かめた原因は、次のとおりである。

- `brew shellenv zsh` は、`fpath` に場所を足し、`FPATH` を export する。利用者の `~/.zprofile`（リポジトリの管理の外）と `.zsh/00_base.zsh` で実行していた。
- 子のプロセスの zsh は、引き継いだ `FPATH` を使う。その中の `/opt/homebrew/Cellar/zsh/5.9.2/share/zsh/functions` は、更新で消えていた。

| 対応 | 場所 |
|---|---|
| `brew shellenv` のあとで、`FPATH` の export を外す。`fpath` の中身は変えない | `.zsh/00_base.zsh`（FP-01、FP-02） |
| `fpath` の宣言から `-x` を外す。原因ではないが、export する意図が無いことを示す | `.zshenv`（FP-01、FP-04） |
| `colors` が見つからなくても、エラーを出さずに進む | `.zshenv`、`.zsh/20_completion.zsh`（FP-01、FP-03） |
| zsh の版が変わったら、ターミナルを開き直すよう案内する | `etc/init/upgrade.sh`（3.8 節、UP-10 から UP-14） |
| 消えた zsh の場所を含む `FPATH` を警告する | `etc/doctor/checks/40_zsh.sh`（`01-doctor.md` の ZSH-07、T-39） |

#### 保証する範囲

`.zsh/00_base.zsh` は `.zshrc` から読み込まれるので、対話シェルだけで働く。
`~/.zprofile` が `brew shellenv` を実行している場合、起動方法ごとの結果は次のとおりである（PR #78 のレビュー担当が、Linux の zsh 5.9 と 5.9.3 で、`brew shellenv` のスタブを使って確かめた）。

| 起動方法 | 読み込むもの | 子のプロセスの環境の `FPATH` |
|---|---|---|
| `zsh -ic`、`zsh -lic`、ふだんのターミナル | `.zshrc` を読む | 無い |
| `zsh -lc`（非対話のログインシェル） | `.zprofile` は読み、`.zshrc` は読まない | 残る |
| `zsh -c` | `.zshenv` だけを読む | 引き継いだ場合は残る |

- 非対話のログインシェルは、このリポジトリの設定だけでは保証しない。`~/.zprofile` は管理の外なので、利用者が `brew shellenv` の行の直後に `typeset +x FPATH` を足す。この形なら `zsh -lc` でも引き継がれないことを、レビュー担当が確かめた。
- `zsh -c` は、引き継いだ `FPATH` をそのまま使い、子にも渡す。親の側で export を外すことで防ぐ。
- Homebrew が `/usr/local` にある Intel Mac では、`00_base.zsh` の条件に入らない。`~/.zprofile` で `brew shellenv` を実行している場合は、対話シェルでも同じ対応が要る。
- 古い `FPATH` を引き継いだ場合、エラーは出なくなるが、`colors` などの関数は使えないままである。

利用者向けの手順は `docs/setup.md` の「Homebrew と ~/.zprofile」に書いた。
`.zprofile` や `.zlogin` は、管理の対象に加えない。

更新の前から開いているシェルは、この修正のあとも、開き直すまで古い `FPATH` を持ち続ける。
その間、補完（`compinit`）などの関数は使えないままである。
`.zshrc` の `compinit` のエラーは消していない。対話シェルの起動時だけに出て、補完が使えないことを知らせるためである。

### 10.13 PR #78 のコードレビュー（`dd9f32f` に対して。Request changes）

| 指摘 | 対応 |
|---|---|
| P2-1 非対話のログインシェルでは、`~/.zprofile` の `brew shellenv` が export した `FPATH` が残る | 受け入れた。保証する範囲を 10.12 節に、`~/.zprofile` を直す手順を README に書いた |
| P2-2 FP-02 が、brew のスタブへの置換に失敗しても、写しを実行する | 受け入れた。brew に触れる行の完全一致を確かめ、違えば実行せずに失敗とする |
| P3-1 ZSH-07 の案内が、原因を断定している | 受け入れた。可能性として書き、解消しない場合の確認先を足した |
| P3-2 FP-04 で、宣言の変更の前後の `fpath` を比べる | 受け入れた。重複の除去と、中身と順序の一致を確かめる |

---

## 11. 実装担当への申し送り

レビュー担当からの、設計を変えない範囲の注意点である。

- `dscl` や `getent` が失敗した場合、または結果が空の場合は、ログインシェルを変更せず、失敗とする。
- 既にログインシェルが zsh かどうかの判定では、`/bin/zsh` と Homebrew の zsh（`/opt/homebrew/bin/zsh` など）の両方を zsh と認める。パスの末尾が `/zsh` であることで判定する。
- `npm ls -g` の結果は、可能な範囲で、「未導入」と「問い合わせ自体の失敗」を区別する。区別できない場合は、その旨をコメントに書く。
- `apt-cache show` が成功しても、導入できるとは限らない。成功したのに導入に失敗した場合は、警告にとどめる（LX-07）。
- mise のツールの導入に失敗した場合、現在は警告を出し、Node だけを必須として確かめている（`40_mise.sh` 45–52 行目）。この扱いは変えない。変えるべきだと判断した場合は、実装せずに報告する。
- PR-B では、Linux でも `shellcheck` を導入の対象にするかを決める（10.5 節の (f)）。→ 対応済み。任意のパッケージとした。hook は `shellcheck` があるときだけ使うためである（3.9 節、LX-21、LX-22）。
- PR-B では、`linux/40_settings.sh` が `~/ws/local` の下にディレクトリを作る処理にも、`is_inside_repo` による保護（3.10 節）を加える。`~/ws` と `~/ws/local` がリポジトリの中を指す場合のテストも追加する（PR-A1 の再レビューの申し送り）。→ 対応済み。ディレクトリを作る前に場所を確かめる（LX-23）。
