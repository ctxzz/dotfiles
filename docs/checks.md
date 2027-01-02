# テストと診断

リポジトリのテスト、この機械の診断、zsh の起動時間の計測について書く。対象、使い方、終了コードをまとめる。要点は [README.md](../README.md) にある。

## テスト（make test）

- `make test` は読み取り専用である。
  ShellCheck で bash と sh のスクリプトを検査する（`etc/install`、`etc/lib`、`bin/` を含む）。
  `zsh -n` で `.zshrc`、`.zshenv`、`.zsh/*.zsh` を検査する。`etc/bench/*.zsh` と `bin/` の zsh のスクリプトも検査する。
  配置のテストも実行する。これは一時的な `$HOME` に対して実行する。
- テストの対象は主にリポジトリのファイルと一時的な環境である。
  すべての OS の初期化のスクリプトをどの OS でも静的に検査する。
  機械の設定を診断するには `make doctor` を使う。
- `bash32_test.sh` は変数の直後に全角の文字がある所を探す。対象はシェルのファイルと文書の中のシェルのコードブロックである。
  bash 3.2（macOS）と zsh はこれを読み違えることがある。
- `env_locale_test.sh` は `env` を付けない一時的なロケールの指定（`LC_ALL=C sort`）を探す。対象は bash のファイルと `Makefile` である。
  この書き方は macOS の bash 5.3 を落とすことがある。
- 共通のテスト（`etc/test/*_test.sh`）を実行する。OS 固有のテストがあれば、それも実行する（今は `osx/` だけ）。
  実行権限の有無によらず `bash` で実行する。
  1 つでも失敗するか、テストのファイルが 1 つも無ければ `etc/test/test.sh` の終了コードは 1 になる。
- テストのファイルごとにかかった時間を表示し、最後に時間のかかった上位 5 つを一覧で示す。
  実行したファイルの数と失敗したファイルの数も示す。
- PowerShell の構文の検査は `pwsh` か `powershell.exe` があるときに実行する。
  Linux の CI では PowerShell が必須である。
- 前提が足りない検査は成功ではなくスキップとして数えて一覧で示す。
  `CI=true` では、テストが `test_require`（`etc/test/test_lib.sh`）で調べる道具のどれかが無いと失敗になる。
- `make lint-fix` は ShellCheck の自動修正を適用する（ファイルを書き換える）。
- `make test-container` は Podman のコンテナの中で `make deploy` と `make test` を実行する（`OS=ubuntu` / `fedora` / `arch` / `macos` / `windows` のどれか。既定は `ubuntu`）。
  `make test-container-full`（`OS` の値は同じ）はイメージを作る間に `make init` も実行する。
  どちらもネットワークを使う（ベースのイメージとパッケージ）。
  - テストするのは `HEAD` の**コミット済み**の内容である。
    コミットしていない変更と追跡していないファイルは含まれない。それらをテストするには先にコミットする。
    対象のコミットを表示する。作業ツリーにそのような変更があれば、警告と件数も表示する。
  - Git のチェックアウトが要る。
    書き出したファイルがコミットと違うとイメージの作成は止まる。たとえば `export-ignore` や `.git/info/attributes` のフィルターが原因になる。
- `make test-integration` は使い捨ての Ubuntu 24.04 のコンテナ（Podman）の中で一般の利用者として実際の導入を確かめる。
  `make deploy && make init` を 2 回実行して結果の状態を比べる。そのあと zsh と Neovim を起動し、この設定をエラーなく読み込むことを確かめる。
  - `make test-container` と同じく、テストするのは `HEAD` の**コミット済み**の内容である。
  - Podman（macOS では起動している Podman machine）とネットワークが要る。
    引数は取らず、`make test` には含まれない。
  - ホストの環境変数はコンテナに渡さない。`GITHUB_TOKEN` とプロキシの設定も渡さないのでプロキシが必須の環境では動かない。
    トークンが無いと GitHub の回数の制限で失敗することがある。その場合はそのことを知らせ、再試行はしない。
  - 初回の実行にはイメージを作ったあと約 2.5 分かかった（Apple Silicon の Mac）。
    段階ごとに制限時間がある（合計 57 分。イメージの作成は別）。
  - コンテナのホームディレクトリにあるファイルの内容を表示することはない。
    このリポジトリの追跡しているファイルが実行中に変わった場合はパスと何が変わったかだけを表示する。
    `nvim/lazy-lock.json` については変わったプラグインの名前とコミットも表示する。
  - テストしたコミットごとに専用のイメージ `localhost/dotfiles-integration:<commit>` を作る。
    以前の実行のイメージはテストのあとで消すので通常は 1 つのイメージが残る。
    使用中のイメージと消せないイメージは残る。そのことは知らせるがテストの結果は変えない。
    同じ利用者の実行は重ならない。あとの実行は前の実行が終わるのを待つ。
    最後のイメージも消すには `podman images localhost/dotfiles-integration` で一覧を見て、その名前に `podman rmi` を実行する。
  - 出力の全体をホストのファイルに保存する。
    失敗したときは報告に貼り付けるための短い要約を最後に表示する。
  - CI は週 1 回と手動で実行する（`.github/workflows/integration.yml`）。PR では実行しない。

## 診断（make doctor）

`make doctor` は*この機械*が dotfiles の想定どおりに設定されているかを調べる。
対象はシンボリックリンクと必要なコマンド、Git / zsh / tmux / mise / Neovim / Claude Code の設定、OS に固有の部分である。
何も変更しない。`--deep` を渡さない限りオフラインのままである。
警告と失敗のそれぞれに 1 行のヒントが付く。

- `make doctor` は本物の `$HOME` と導入済みのツールを診断する。
- `make test` はこのリポジトリのコードを検証する。

```bash
make doctor                                  # すべての区分
make doctor-verbose                          # 版、パス、それぞれのリンク
make doctor DOCTOR_ARGS="--only mise,nvim"   # 選んだ区分（--list で名前を表示）
make doctor DOCTOR_ARGS="--deep"             # 時間のかかる検査も実行（brew bundle check）
bash etc/doctor/doctor.sh --quiet            # 警告と失敗だけ
```

`--deep` は Homebrew を実行し、ネットワークに接続する場合がある。

`etc/doctor/doctor.sh` の終了コードのうち `0` は失敗なしである（警告はあってもよい）。`1` は 1 件以上の失敗、`2` は使い方の誤りか無効な `DOTPATH` である。
`make` を通すと 0 以外のコードはすべて `2` になる。

## zsh の起動時間（make bench-zsh）

`make bench-zsh` は、この機械の本物の設定で zsh を繰り返し起動し、起動時間の中央値、最小、最大を表示する。
目標と比べるのは、macOS ではログインシェル、ほかの OS ではログインでないシェルの値である。

```bash
make bench-zsh                                     # 準備 2 回のあと、10 回ずつ
make bench-zsh BENCH_ARGS="--profile"              # どのファイルと処理に時間がかかっているかも表示
make bench-zsh BENCH_ARGS="--runs 30 --target 200" # 回数と、比べる目標（ミリ秒）を変える
```

- 計測であって、合否ではない。目標（既定は 300 ms）を超えていても、終了コードは 0 である。
- zinit かプラグインが未導入なら、計測しない。先に、新しいターミナルを 1 度開く。
- 端末ありの条件と内訳には、`python3` が要る。無ければ、その分だけを「計測できない」と表示する。
- 端末に表示が出るまでの時間とは違う。計測に含まれないものと、内訳の限界は、
  [docs/design/04-startup.md](design/04-startup.md) にある。
