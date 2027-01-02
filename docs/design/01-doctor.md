# Phase 1 詳細設計：環境診断 `make doctor`

| 項目 | 内容 |
|---|---|
| 基準コミット | `master` @ `ac6d49f2e9175af578a42d3d2a1b9cb2024b8d5a` |
| 前提文書 | `00-roadmap.md`（課題 ID はこの文書のもの） |

---

## 1. 目的

実マシンが dotfiles の期待どおりに構成されているかを、1 つのコマンドで確認できるようにする。
利用場面は、新しいマシンのセットアップ直後、`make update` やツール更新の前後、不具合の切り分けの 3 つである。

## 2. スコープ

- `make doctor` と、その実体である bash スクリプト群
- 診断対象：システム、デプロイ済みリンク、Git、zsh、tmux、mise、Neovim、Claude Code、OS 固有機能
- macOS（Apple Silicon、Intel）、Linux（Ubuntu/Debian、Fedora、Arch、WSL）での動作
- Git Bash（MSYS）での共通項目の診断
- 診断結果に応じた対処方法の表示
- doctor 自体のテスト
- リンク状態を判定する共通関数と、リンク対象を機械可読に出力する Makefile ターゲット

## 3. スコープ外

- 自動修復。修復は既存の `make deploy` と `make init` が担う
- JSON 出力
- PowerShell 版
- 既存テスト（`deploy_test.sh`、OS 別テスト）の書き換え。Phase 3a で行う
- 設定ファイルの実行時検証（`zsh -i`、`nvim --headless`、tmux サーバーの起動）。副作用があるため Phase 3b のテストで扱う
- `.zshrc` などの設定内容の変更

## 4. 現状の問題

- 実マシンの状態を確認する手段が `make test` の OS 別テストしかなく、これは実 `$HOME` に `make deploy` を実行する（T-1）。
- OS 別テストは `brew doctor` や `brew list` を実行するため遅く、出力が長い（T-5）。
- リンクの欠落、mise の未導入ツール、Neovim プラグインの未導入といった「セットアップが途中で止まった状態」を一覧する方法がない。
- 不具合が出たとき、原因が dotfiles にあるのか、ツールの未導入にあるのかを切り分ける起点がない。

---

## 5. 要件

### 5.1 機能要件

| ID | 要件 |
|---|---|
| F-1 | `make doctor` で全セクションを診断し、セクションごとに結果を表示する |
| F-2 | 各結果は PASS、WARN、FAIL、SKIP のいずれかに分類する |
| F-3 | WARN と FAIL には、対処方法を 1 行で添える |
| F-4 | 最後に件数の集計と経過時間を表示する |
| F-5 | FAIL が 1 件以上あれば終了コード 1、なければ 0 を返す |
| F-6 | 1 つのセクションが異常終了しても、残りのセクションを実行する |
| F-7 | `--only` でセクションを選んで実行できる |
| F-8 | `--verbose` で詳細（バージョン、パス、個別のリンク）を表示し、`--quiet` で WARN と FAIL だけを表示する |
| F-9 | 遅い診断は `--deep` を付けたときだけ実行する |
| F-10 | リンク対象の一覧は Makefile から取得し、doctor 側に書き写さない |

### 5.2 非機能要件

| ID | 要件 |
|---|---|
| N-1 | 読み取り専用。ファイルの作成、変更、削除をしない。一時ファイルも作らない |
| N-2 | ネットワークに接続しない。ツールの自動更新や自動インストールを引き起こさない |
| N-3 | `sudo` を使わない |
| N-4 | 秘密情報を出力しない（8.4 節） |
| N-5 | macOS 標準の bash 3.2 で動く |
| N-6 | 必須の依存は bash、make、git と POSIX の基本コマンドだけにする |
| N-7 | 既定の実行は、ツールが導入済みのマシンで 5 秒以内を目安とする。外部コマンドは 1 回あたり 5 秒で打ち切る |
| N-8 | 標準出力が端末でないときは色を付けない。`NO_COLOR` に従う |
| N-9 | `$HOME` に空白を含むパスでも動く |

N-1 には例外が 1 つある。
mise は読み取りコマンドでも自身の状態ディレクトリ（`~/.local/state/mise/tracked-configs/`）に記録を書く。
これは mise の通常動作であり、利用者の設定は変わらないため許容する。

---

## 6. 結果の分類と終了コード

### 6.1 分類の基準

| 分類 | 記号 | 基準 | 例 |
|---|---|---|---|
| PASS | `✓` | 期待どおり | リンクが正しい |
| WARN | `!` | 任意のツールや機能が不足している。または `make init` で解消する状態 | delta が未導入、TPM のプラグインが未導入 |
| FAIL | `✗` | リポジトリが管理する中核が壊れている | デプロイ対象のリンクが欠落、`zsh -n` の構文エラー、`settings.json` が不正な JSON、必須コマンドの不足 |
| SKIP | `-` | この OS では対象外、または前提が満たされず診断できない | Linux での Homebrew、mise 未導入時の mise 詳細診断 |

FAIL にするのは次のものに限る。

- 必須コマンド（git、zsh、make）の不足
- `make deploy` が作るリンクの異常
- リポジトリ管理下の zsh ファイルの構文エラー
- `~/.gitconfig` の読み込み失敗
- `~/.claude/settings.json` の JSON 構文エラー
- mise が設定ファイルを読み込めない
- macOS で Homebrew が存在しない
- セクションの異常終了

それ以外の不足は WARN とする。
前提となるツールが無いためにセクション内の診断ができないときは、ツールの不足を 1 件だけ報告し、残りを 1 件の SKIP にまとめる。

### 6.2 終了コード

| コード | 意味 |
|---|---|
| 0 | FAIL なし（WARN と SKIP は含んでよい） |
| 1 | FAIL が 1 件以上 |
| 2 | 使い方の誤り（未知のオプション、未知のセクション名）、または `DOTPATH` が dotfiles のリポジトリでない |

`make doctor` 経由では、スクリプトが 1 を返すと make が `Error 1` を表示して 2 で終了する。
正確な終了コードが必要な場合は `bash etc/doctor/doctor.sh` を直接実行する。

---

## 7. コマンドインターフェース

### 7.1 Makefile

```make
doctor:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/doctor/doctor.sh" $(DOCTOR_ARGS)

doctor-verbose:
	@DOTPATH="$(DOTPATH)" bash "$(DOTPATH)/etc/doctor/doctor.sh" --verbose $(DOCTOR_ARGS)

# deploy が張るリンクの機械可読な一覧（doctor / テスト用）。
# 1 行 1 件: KIND<TAB>SRC<TAB>DST。KIND は file または skill。
list-links:
	@$(foreach val, $(DOTFILES), printf 'file\t%s\t%s\n' '$(abspath $(val))' '$(HOME)/$(val)';)
	@$(foreach f, $(CLAUDE_FILES), printf 'file\t%s\t%s\n' '$(abspath claude/$(f))' '$(HOME)/.claude/$(f)';)
	@$(foreach s, $(CLAUDE_SKILLS), printf 'skill\t%s\t%s\n' '$(abspath claude/skills/$(s))' '$(HOME)/.claude/skills/$(s)';)
	@printf 'file\t%s\t%s\n' '$(abspath nvim)' '$(HOME)/.config/nvim'
```

`list-links` は GNU Make 4.3 で動作を確認した（27 行を出力。`03a-deploy-targets.md` で対象を明示的な一覧に変えたあとは 24 行）。
macOS 標準の GNU Make 3.81 での動作は実装時に CI で確認する。

`make help` に `doctor` と `doctor-verbose` の説明を追加する。
`list-links` は内部用のため `help` には載せない。

使用例を示す。

```console
make doctor
make doctor-verbose
make doctor DOCTOR_ARGS="--only mise,nvim"
make doctor DOCTOR_ARGS="--deep"
bash etc/doctor/doctor.sh --quiet
```

### 7.2 スクリプトのオプション

```text
usage: doctor.sh [options]

  -v, --verbose        詳細を表示する
  -q, --quiet          WARN と FAIL と集計だけを表示する
      --deep           時間のかかる診断も実行する
                       （Homebrew を実行し、ネットワークに接続する場合があります）
      --only LIST      指定したセクションだけを実行する（カンマ区切り）
      --list           セクション名の一覧を表示して終了する
      --color          常に色を付ける
      --no-color       色を付けない
  -h, --help           この説明を表示して終了する
```

- `--verbose` と `--quiet` を同時に指定した場合は使い方の誤り（終了コード 2）とする。
- `DOTPATH` が未設定のときは、スクリプトの位置から求める（`etc/test/test.sh` 8–11 行目と同じ方法）。
- セクション名は `system` `dotfiles` `git` `zsh` `tmux` `mise` `nvim` `claude` `platform` の 9 つである。

---

## 8. 出力フォーマット

### 8.1 既定の出力

```text
Dotfiles Doctor  (ac6d49f, macOS arm64)

System
  ✓ OS: macOS 15.2 (arm64)
  ✓ ログインシェル: zsh
  ✓ 必須コマンド: git, zsh, make
  ! delta が見つかりません
      → brew install git-delta

Dotfiles
  ✓ リンク: 24 件すべて正常
  ✓ submodule: .tmux/plugins/tpm

Neovim
  ✓ nvim 0.12.1
  ✓ lazy.nvim
  ! LSP サーバーが未導入です: gopls
      → nvim で :Mason を実行

Platform (macOS)
  ✓ Homebrew: /opt/homebrew/bin/brew
  ✓ Homebrew の場所: アーキテクチャと一致
  - Brewfile の充足確認: --deep を付けると実行します

Summary
  42 passed, 2 warnings, 0 failed, 3 skipped  (1s)
```

- 見出し行の括弧内は、リポジトリの短縮コミットハッシュ、OS、CPU アーキテクチャである。`.git` が無い場合はハッシュを省く。
- 対処方法は結果の次の行に、6 文字の字下げと `→` で示す。
- `$HOME` 配下のパスは `~` に置き換えて表示する。
- 記号は `etc/lib/vital.sh` の `e_success` `e_warning` `e_failure` に合わせる（`✓` `!` `✗`）。
- ロケールが UTF-8 でない場合（`LC_ALL`、`LC_CTYPE`、`LANG` のいずれにも `UTF-8` または `utf8` が含まれない場合）は、記号を `[OK]` `[WARN]` `[FAIL]` `[SKIP]` に、`→` を `->` に置き換える。

### 8.2 表示モード

| モード | PASS | WARN、FAIL | SKIP | INFO |
|---|---|---|---|---|
| 既定 | 表示 | 表示 | 表示 | 非表示 |
| `--verbose` | 表示（詳細付き） | 表示 | 表示 | 表示 |
| `--quiet` | 非表示 | 表示 | 非表示 | 非表示 |

INFO は集計に含めない補足行である（個別のリンク、検出したパスなど）。
`--quiet` では、WARN も FAIL もないセクションは見出しごと省く。

### 8.3 色

- PASS は緑、WARN は黄、FAIL は赤、SKIP と INFO は既定色、セクション見出しは太字とする。
- 色を付ける条件は、`--color` が指定されている、または「標準出力が端末で、`NO_COLOR` が未設定で、`TERM` が `dumb` でなく、`--no-color` が指定されていない」のいずれかである。

### 8.4 秘密情報の扱い

- 環境変数の値は、`SHELL` `EDITOR` `LANG` `TERM`、`PATH` の各要素、`FPATH` のうち存在しない `Cellar/zsh` の要素（ZSH-07）以外は出力しない。
- 設定ファイルの内容を出力しない。出力してよいのは、パス、存在の有無、リンク先、構文エラーの行番号とメッセージである。
- `git config` の値は、`core.pager` `commit.gpgsign` `gpg.format` `gpg.ssh.program` 以外は出力しない。`user.name` `user.email` `user.signingkey` は「設定済み」「未設定」だけを表示する。
- `claude/ai.env` と `~/.claude/settings.local.json` は、存在の有無だけを表示する。
- 外部コマンドの標準エラーは捨てる。診断に使う場合も、そのまま表示しない。

---

## 9. アーキテクチャ

### 9.1 実装方式の比較

| 案 | 内容 | 利点 | 欠点 |
|---|---|---|---|
| A | 1 つの bash スクリプトにすべての診断を書く | ファイルが少ない | 500 行を超え、診断の追加や `--only` の実装が見通しにくい |
| B | bash のランナーと、セクションごとの診断ファイル | 既存の `etc/init/<os>/NN_*.sh` と同じ規約。セクション単位で追加、テスト、分離実行ができる | ファイルが増える |
| C | 既存の `make test` の OS 別テストを拡張する | 新しい仕組みが不要 | テストと診断の責務が混ざったままになる（T-5）。テストランナーには WARN と対処方法の概念がない |
| D | Python などで書く、または外部の診断ツールを導入する | 構造化しやすい | 新しいマシンで最初に使う道具が、未導入のランタイムに依存してしまう |
| E | zsh で書く | 連想配列が使える | zsh が未導入、または壊れているときに動かない。ShellCheck が使えない |

**B を採用する。**
doctor は「zsh や mise がまだ無い」状態で使えることに価値があるため、D と E は目的に合わない。
A と B の差はファイル分割だけであり、診断項目が 60 前後になる見込みから B を選ぶ。

### 9.2 ディレクトリ構成

```text
etc/
├── doctor/
│   ├── doctor.sh          # エントリポイント
│   ├── lib.sh             # 結果の発行、整形、実行補助
│   └── checks/
│       ├── 10_system.sh
│       ├── 20_dotfiles.sh
│       ├── 30_git.sh
│       ├── 40_zsh.sh
│       ├── 50_tmux.sh
│       ├── 60_mise.sh
│       ├── 70_nvim.sh
│       ├── 80_claude.sh
│       └── 90_platform.sh
├── lib/
│   └── link.sh            # link_state（新規）
└── test/
    ├── doctor_test.sh     # 新規
    └── link_test.sh       # 新規
```

### 9.3 追加、変更するファイルと責務

| ファイル | 種別 | 責務 |
|---|---|---|
| `etc/doctor/doctor.sh` | 新規 | オプション解析、`vital.sh` `lib.sh` と診断ファイルの読み込み、セクションの実行、集計、終了コード |
| `etc/doctor/lib.sh` | 新規 | 結果を発行する関数、結果行の整形、色と記号の決定、時間制限付き実行、パスの `~` 表示 |
| `etc/doctor/checks/NN_<name>.sh` | 新規 | 関数 `check_<name>` を 1 つ定義する。読み込み時には何も実行しない |
| `etc/lib/link.sh` | 新規 | リンクの状態を判定する純粋な関数 `link_state` |
| `etc/test/doctor_test.sh` | 新規 | doctor のテスト（mode 100755） |
| `etc/test/link_test.sh` | 新規 | `link_state` のテスト（mode 100755） |
| `Makefile` | 変更 | `doctor` `doctor-verbose` `list-links` の追加、`help` の更新 |
| `etc/test/shellcheck_targets.sh` | 変更 | `etc/doctor/*.sh` と `etc/doctor/checks/*.sh` を対象に追加 |
| `README.md` | 変更 | 「Doctor」の節を追加。`make test` との違いを 2 行で説明 |
| `STRUCTURE.md` | 変更 | `etc/doctor/` と `etc/lib/link.sh` を追記 |

`.github/workflows/test.yml` は変更しない。
新しいテストは `etc/test/*_test.sh` のグロブで自動的に実行される。

### 9.4 実行の流れ

```mermaid
flowchart TD
    A[doctor.sh] --> B[オプション解析]
    B --> C["vital.sh / lib.sh / checks/*.sh を source"]
    C --> D{セクションごと}
    D --> E["サブシェルで check_<name> を実行"]
    E --> F["結果行を標準出力へ発行"]
    F --> G["親が 1 行ずつ読み、整形と集計"]
    G --> H{"終端行を受け取ったか"}
    H -- no --> I["FAIL: 診断が異常終了"]
    H -- yes --> D
    I --> D
    D -- 完了 --> J[Summary と終了コード]
```

各セクションはサブシェルで実行する。
診断関数の中で未定義変数の参照や `exit` が起きても、親のシェルと他のセクションは影響を受けない（F-6）。

### 9.5 結果行のプロトコル

診断関数は結果を直接整形せず、次の形式の 1 行を標準出力に書く。

```text
STATUS<US>LABEL<US>DETAIL<US>HINT
```

- `<US>` は ASCII の unit separator（`0x1f`、bash では `$'\037'`）である。タブや空白と違い、`read` が空のフィールドを詰めない。
- `STATUS` は `PASS` `WARN` `FAIL` `SKIP` `INFO` `__END__` のいずれかである。
- `LABEL` は診断の名前、`DETAIL` は補足（バージョンやパス）、`HINT` は対処方法である。改行は空白に置き換える。
- `__END__` はセクションの正常終了を示す。親がこれを受け取らずに入力が終わった場合、そのセクションは異常終了したと判定する。
- この形式に一致しない行（外部コマンドの漏れた出力など）は、`--verbose` のときだけ字下げして表示し、集計しない。

親側は次の形で読む。
パイプではなくプロセス置換を使うのは、bash 3.2 ではパイプの右側がサブシェルになり、集計の変数が失われるためである。

```bash
while IFS="$DOC_US" read -r status label detail hint; do
    ...
done < <( ( "check_$name"; doc_emit __END__ ) 2>&1 )
```

この構造は設計時に試作し、未定義変数の参照、`exit 3`、時間切れのいずれでも後続のセクションが実行されることを確認した。

### 9.6 `etc/doctor/lib.sh` の関数

| 関数 | 役割 |
|---|---|
| `doc_emit STATUS LABEL [DETAIL] [HINT]` | 結果行を 1 行出力する |
| `doc_pass LABEL [DETAIL]` | PASS を発行する |
| `doc_warn LABEL [DETAIL] [HINT]` | WARN を発行する |
| `doc_fail LABEL [DETAIL] [HINT]` | FAIL を発行する |
| `doc_skip LABEL [REASON]` | SKIP を発行する |
| `doc_info LABEL [DETAIL]` | INFO を発行する |
| `doc_timeout SECS CMD...` | 時間制限付きでコマンドを実行する |
| `doc_is_timeout RC` | `doc_timeout` の終了コードが時間切れ（143 または 137）なら 0 を返す |
| `doc_tilde PATH` | `$HOME` を `~` に置き換えて出力する |
| `doc_version_ge A B` | バージョン `A` が `B` 以上なら 0 を返す（数字とドットだけを比較） |
| `doc_run_section NAME TITLE` | 親側。セクションを実行し、整形と集計を行う |
| `doc_render STATUS LABEL DETAIL HINT` | 親側。表示モード、色、記号に従って 1 件を表示する |

`doc_timeout` は macOS に `timeout` コマンドが無いため bash で実装する。
コマンドを `set -m` で独立したプロセスグループとして起動し、時間切れになったらプロセスグループ単位で TERM、1 秒後に KILL を送る。
直接起動したプロセスだけを止めると、その子が出力のパイプを持ち続け、`$(...)` が子の終了まで待つためである。
時間切れで戻った場合は、プロセスグループに KILL をもう一度送る。
親が TERM で終了して watchdog が止められても、TERM を無視する子を残さないためである。
監視用のサブシェルの出力を `/dev/null` に向けないと、`$(...)` の中で使ったときに `sleep` の終了まで待たされる。
終了コードは、TERM で終わった場合が 143、KILL で終わった場合が 137 になる。`doc_is_timeout` はこの両方を時間切れと判定する。

既知の制約：コマンドが時間切れになる前に正常終了し、そのコマンドが起動したバックグラウンドの子が出力のパイプを持ったまま残る場合、`$(...)` はその子の終了まで待つ。
時間切れではないため `doc_timeout` は何も送らない。
時間制限付きで実行するのは 11 章の許可リストにある読み取りコマンドだけであり、該当する挙動は確認されていないため、対処しない。
発生した場合の影響は診断の遅延だけである。

```bash
doc_timeout() {
    local secs="$1"; shift
    set -m
    "$@" </dev/null &
    local pid=$!
    set +m
    ( sleep "$secs"; kill -TERM -- "-$pid" 2>/dev/null; sleep 1; kill -KILL -- "-$pid" 2>/dev/null ) >/dev/null 2>&1 &
    local watchdog=$!
    local rc=0
    wait "$pid" 2>/dev/null || rc=$?
    kill "$watchdog" 2>/dev/null
    wait "$watchdog" 2>/dev/null
    if doc_is_timeout "$rc"; then kill -KILL -- "-$pid" 2>/dev/null; fi
    return "$rc"
}
```

### 9.7 `etc/lib/link.sh` の `link_state`

```text
link_state SRC DST
```

`DST` が `SRC` へのリンクとしてどの状態にあるかを、標準出力に 1 語で返す。
ファイルシステムを変更しない。
戻り値は常に 0 である。

| 出力 | 条件（上から順に判定） |
|---|---|
| `src_missing` | `SRC` が存在しない |
| `ok` | `DST` がリンクで、`readlink` の結果が `SRC` と一致する、または `DST -ef SRC` が真である |
| `broken` | `DST` がリンクで、リンク先が存在しない |
| `foreign` | `DST` がリンクで、別の場所を指している |
| `conflict` | `DST` がリンクでない実ファイルまたは実ディレクトリ |
| `missing` | `DST` が存在しない |

`-ef` による比較を加えるのは、`DOTPATH` 自体がリンク経由のパスである場合（macOS の `/tmp` と `/private/tmp` など）に、文字列の不一致だけで異常と判定しないためである。

この関数は doctor だけでなく、Phase 3a で `deploy_test.sh` の `check_link` と置き換える予定である。
`etc/lib/mise.sh` の `link_config` は判定と変更を同時に行うため、今回は置き換えない。

---

## 10. 既存コードの再利用方針

| 既存のもの | 使い方 |
|---|---|
| `etc/lib/vital.sh` の `has` `get_os` `is_osx` `is_linux` `is_win` | そのまま使う |
| `etc/lib/vital.sh` の `e_success` などの出力関数 | 使わない。色を常に付けるため、端末以外への出力と `--quiet` に対応できない |
| `etc/lib/mise.sh` の `mise_config_tools` | 設定ファイルが宣言するツール名の取得に使う |
| `etc/lib/mise.sh` の `LEGACY_MISE_CONFIG_CKSUM` | 旧設定の検出に使う |
| `etc/lib/mise.sh` の `report_missing_mise_tools` | 使わない。ツールごとに `mise where` を起動し、`e_warning` で直接出力するため |
| `etc/test/shellcheck_targets.sh` の `list_zsh_targets` | `zsh -n` の対象一覧として使う |
| `Makefile` の `DOTFILES` `CLAUDE_FILES` `CLAUDE_SKILLS` | `make list-links` 経由で取得する |
| `etc/test/mise_config_test.sh` の書き方（`setup` `teardown` `ok` `ng`、一時ディレクトリ） | テストの書式として踏襲する |

---

## 11. 外部コマンドの実行規則

doctor.sh はプロセス全体に `MISE_OFFLINE=1`、`MISE_AUTO_INSTALL=0`、`HOMEBREW_NO_AUTO_UPDATE=1` を設定する。
mise の shims 経由で起動されるコマンドが自動インストールを起こさないようにするためである。

N-1 と N-2 を守るため、doctor が実行してよい外部コマンドを限定する。
ここに無い呼び出しを追加するときは、副作用とネットワーク接続がないことを確認し、この表とテスト T-07 を更新する。

| コマンド | 許可する呼び出し | 禁止する呼び出しと理由 |
|---|---|---|
| git | `--version`、`config --global --includes --get <key>`、`config --global --includes --list`、`-C <DOTPATH> rev-parse`、`-C <DOTPATH> submodule status`、`-C <DOTPATH> status --porcelain`（`GIT_OPTIONAL_LOCKS=0` を付ける）、取得済みの zinit の本体とプラグインに対する `--git-dir=<dir>/.git --work-tree=<dir> rev-parse --verify --quiet HEAD`（`etc/lib/zinit.sh` の `zinit_git` を通し、`GIT_OPTIONAL_LOCKS=0` を付ける） | `fetch` `pull` `submodule update`（ネットワークと変更） |
| make | `-s --no-print-directory -C <DOTPATH> list-links` | それ以外のターゲット |
| zsh | `--version`、`-f -n <file>` | `-i` `-l` `-c`（zinit が初回起動時に `git clone` を実行し、`compinit` が `.zcompdump` を書く） |
| tmux | `-V` | それ以外（サーバーを起動する） |
| mise | `--version`、`ls --installed --no-header`。必ず `$HOME` に移動し、`MISE_OFFLINE=1` を付ける | `install` `use` `doctor` `where` `which`（バージョン解決のためにネットワークへ接続しうる） |
| nvim | `--version`（`NVIM_LOG_FILE=/dev/null` を付ける） | `--headless` などの起動（lazy.nvim の `git clone` とパーサーのインストールが走る） |
| brew | `--version`。`--deep` のときだけ `bundle check --no-upgrade --file=<Brewfile>`（`HOMEBREW_NO_AUTO_UPDATE=1` を付ける）。`--deep` の `brew bundle check` はネットワークに接続する場合がある | `update` `upgrade` `doctor` `list` `cleanup` |
| fzf | `--version` | なし |
| claude | 実行しない。`command -v` で存在だけを確認する | `claude --version` などの実行（自動更新の確認が走りうる） |
| jq、python3 | 標準入力またはファイルの JSON 検査。jq はリポジトリ管理下の JSON（`nvim/lazy-lock.json`）からのキーの取り出しにも使う | なし |
| uname、readlink、cksum、cmp、sed、awk、grep、sort、ls、sleep、kill、tr、head | 通常の読み取り用途 | なし |

mise、brew、nvim、zsh の呼び出しは `doc_timeout 5` を通す。
`brew bundle check` だけは時間制限を 60 秒とする。

Neovim は `--version` でも、引数を読む前にログのファイルを作り、ふだんの場所に書けなければ現在のディレクトリに `nvim.log` を作る。
doctor が何も変更しないよう、nvim の呼び出しに限って `NVIM_LOG_FILE=/dev/null` を渡し、ログを残さない。

---

## 12. 診断項目一覧

重大度の列は、異常時の分類を示す。
正常時はすべて PASS である。
「V」は `--verbose` のときだけ表示する INFO、「D」は `--deep` のときだけ実行する項目を表す。

### 12.1 system（`10_system.sh`、見出し `System`）

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| SYS-01 | OS と CPU アーキテクチャを表示する。`get_os` が `unknown` を返す場合 | WARN | 「未対応の OS です。共通項目だけを診断します」 |
| SYS-02 | bash のバージョン | V | なし |
| SYS-03 | `$SHELL` のファイル名が `zsh` である | WARN | `chsh -s "$(command -v zsh)"` |
| SYS-04 | 必須コマンド `git` `zsh` `make` が存在する。3 つとも存在すれば 1 件の PASS、不足はコマンドごとに 1 件 | FAIL | OS 別の導入コマンド |
| SYS-05 | 推奨コマンドが存在する（下表）。すべて存在すれば 1 件の PASS、不足はコマンドごとに 1 件 | WARN | OS 別の導入コマンド |
| SYS-06 | `~/bin` が `PATH` に含まれる | WARN | 「新しいシェルを開くか、`.zshenv` のリンクを確認してください」 |
| SYS-07 | `$EDITOR` が設定されており、その先頭の語がコマンドとして存在する | WARN | 「`.zshenv` が読み込まれているか確認してください」 |
| SYS-08 | `PATH` のうち存在しないディレクトリ | V | なし |

推奨コマンドと対処方法の対応を示す。

| コマンド | macOS | Linux |
|---|---|---|
| `tmux` `jq` `direnv` | `brew install <名前>` | `make init` |
| `gh` | `brew install gh` | `make init` |
| `ghq` | `brew install ghq` | 手動で導入 |
| `curl` | `brew install curl` | `make init` |
| `mise` | `brew install mise` | `make init` |
| `nvim` | `brew install neovim` | `make init`（mise が導入） |
| `fzf` `zoxide` `bat` `eza` `fd` | `brew install <名前>` | `make init`（mise が導入） |
| `rg` | `brew install ripgrep` | `make init`（mise が導入） |
| `delta` | `brew install git-delta` | `make init`（mise が導入） |

macOS で不足が 3 件以上ある場合は、最後の WARN の対処方法に「まとめて導入するには `make init`」を追記する。

### 12.2 dotfiles（`20_dotfiles.sh`、見出し `Dotfiles`）

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| DOT-01 | `$DOTPATH` がディレクトリで、`Makefile` と `etc/lib/vital.sh` を含む | 終了コード 2（`doctor.sh` が開始前に確認） | なし |
| DOT-02 | `make list-links` が成功する | FAIL。以降の DOT-03 は SKIP | 「make が必要です」 |
| DOT-03 | `list-links` の各行について `link_state SRC DST` を判定する（下表） | 下表 | 下表 |
| DOT-04 | `~/.claude/skills` がリンクではなく実ディレクトリである | WARN | 「`~/.claude/skills` は実ディレクトリである必要があります（`make deploy` は個別の skill だけをリンクします）」 |
| DOT-07 | `claude_home_state "$HOME/.claude" "$DOTPATH"`（下記） | `inside` と `broken`：WARN。`absent`：SKIP | `inside`：「Claude Code の状態がリポジトリの中にあります。docs/migration-claude-dir.md の「~/.claude の移行」を参照してください」。`broken`：「~/.claude のリンク先を確認してください」 |
| DOT-08 | `claude_hooks_state "$HOME/.claude/hooks"`（下記） | `link` と `other`：WARN | 「この状態では hook のスクリプトが配置されず、Claude Code の hook は何も実行しません。実ディレクトリに変えてから `make deploy` を実行してください」 |
| DOT-05 | `git -C $DOTPATH submodule status` の各行が空白で始まる（初期化済みで、記録されたコミットと一致） | 先頭が `-`：WARN、先頭が `+`：WARN | `-`：`git -C <DOTPATH> submodule update --init`。`+`：「記録されたコミットと異なります。`git -C <DOTPATH> submodule update` で戻せます」 |
| DOT-06 | リポジトリのブランチ、短縮ハッシュ、未コミットの変更の有無 | V | なし |

DOT-03 の判定を示す。

| `link_state` | KIND が `file` | KIND が `skill` | 対処方法の表示 |
|---|---|---|---|
| `ok` | 正常として数える | 正常として数える | なし |
| `missing` | FAIL | FAIL | `make deploy` |
| `broken` | FAIL | FAIL | `make deploy`（リンクを張り直します） |
| `foreign` | FAIL。DETAIL に現在のリンク先 | FAIL | 「別の場所を指しています。意図したものでなければ `make deploy`」 |
| `conflict` | FAIL | WARN（LABEL は「リポジトリの skill が使われていません」） | `file`：`make deploy`（既存のファイルは `.bak.<timestamp>` に退避されます）。`skill`：「同名の実ディレクトリがあります。不要なら削除して `make deploy`」 |
| `src_missing` | FAIL | FAIL | 「リポジトリ側のファイルがありません」 |

- 正常なリンクは 1 件ずつ PASS にせず、1 件の集計行にまとめる。異常は 1 件ずつ発行する。
  - FAIL が 1 件も無い場合：PASS で「リンク: N 件中 M 件が正常」を発行する。N と M が等しければ「リンク: N 件すべて正常」とする。
  - FAIL が 1 件以上ある場合：INFO で「リンク: N 件中 M 件が正常」を発行する（`--verbose` のときだけ表示される）。
- `--verbose` では、正常なリンクも 1 件ずつ INFO で表示する。
- `make deploy` は同名の実ディレクトリがあればリンクしない。doctor はその状態を WARN で知らせる。
- `get_os` が `win` のときは、DOT-02 から DOT-04、DOT-07、DOT-08 を 1 件の SKIP にまとめる（理由「Windows ネイティブの deploy は未対応」）。
- `.git` が無い場合（tarball での導入）、DOT-05 と DOT-06 は SKIP とする。

DOT-07 は、`~/.claude` がリポジトリ内を指していないかを調べる（`03a-deploy-targets.md` 3.3 節、3.6 節）。
DOT-03 より先に表示する。

| `claude_home_state` | 結果 |
|---|---|
| `dir` | PASS |
| `absent` | SKIP（理由「Claude Code が未使用」） |
| `inside` | WARN。DETAIL に物理パス |
| `outside` | PASS。INFO でリンク先を表示 |
| `broken` | WARN |

`inside` と `broken` の場合、DOT-03 のうち `~/.claude/` 配下のリンクの判定、DOT-04、DOT-08 は、1 件の SKIP にまとめる（理由「~/.claude の状態を先に解消してください」）。
`make deploy` がこれらのリンクを張らないため、FAIL として報告しても `make deploy` では解消できないからである。
この場合、集計行の件数は残りのリンクだけを数える。
テストは `doctor_test.sh` の R-01 から R-05 である。

DOT-08 は、hook のスクリプトを配置できる状態かどうかを調べる（`02a-claude-settings.md` 3.4 節）。

| `claude_hooks_state` | 結果 | DOT-03 の `~/.claude/hooks/` 配下のリンク |
|---|---|---|
| `dir` | PASS | 判定する |
| `absent` | 何も出さない | 判定する（`make deploy` で解消できる） |
| `link` | WARN「~/.claude/hooks がリンクです」 | 判定せず、件数にも数えない |
| `other` | WARN「~/.claude/hooks がディレクトリではありません」 | 同上 |

### 12.3 git（`30_git.sh`、見出し `Git`）

git が存在しない場合は、1 件の SKIP（理由「git がありません」）だけを発行する。
`git config` はすべて `$HOME` に移動してから、`--global --includes` を付けて実行する。

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| GIT-01 | git のバージョン | なし | なし |
| GIT-02 | `git config --global --includes --list` が成功する | FAIL。以降は SKIP | 「`~/.gitconfig` または `~/.gitconfig.local` に構文エラーがあります」 |
| GIT-03 | `user.name` と `user.email` が設定されている | WARN | 「`~/.gitconfig.local` で設定してください」 |
| GIT-04 | `core.pager` が `delta` で始まる場合に、`delta` が存在する | WARN | SYS-05 と同じ導入コマンド |
| GIT-05 | `filter.lfs.required` が `true` の場合に、`git-lfs` が存在する | WARN | macOS：`brew install git-lfs`、Linux：`make init` |
| GIT-06 | `~/.gitconfig.local` の有無。あれば PASS、なければ SKIP（理由「任意」） | なし | なし |
| GIT-07 | `commit.gpgsign` が `true` の場合に、`user.signingkey` が設定されている。`gpg.format` が `ssh` で `gpg.ssh.program` が設定されていれば、そのファイルが実行可能である | WARN | 「署名の設定を `~/.gitconfig.local` で確認してください」 |

`commit.gpgsign` が `true` でない場合、GIT-07 は SKIP（理由「署名は未設定（任意）」）とする。

### 12.4 zsh（`40_zsh.sh`、見出し `Zsh`）

zsh が存在しない場合は、1 件の SKIP だけを発行する（不足自体は SYS-04 が FAIL として報告する）。

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| ZSH-01 | zsh のバージョン | なし | なし |
| ZSH-02 | `list_zsh_targets` の各ファイルに `zsh -f -n` を実行する。すべて成功すれば 1 件の PASS、失敗はファイルごとに 1 件。DETAIL は最初のエラー行 | FAIL | 「構文エラーを修正してください」 |
| ZSH-03 | zinit 本体（`${XDG_DATA_HOME:-$HOME/.local/share}/zinit/zinit.git/zinit.zsh`）が存在する | WARN | 「対話シェルの初回起動時に自動で取得されます」 |
| ZSH-04 | `.zsh/60_zinit.zsh` の `zinit light "<owner>/<repo>"` の各行に対応するディレクトリ（`.../zinit/plugins/<owner>---<repo>`）が存在する。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | 「対話シェルを起動すると取得されます」 |
| ZSH-05 | fzf が存在する場合、バージョンが 0.48 以上である（`.zshrc` が `fzf --zsh` を使うため） | WARN | 「fzf を 0.48 以上に更新してください」 |
| ZSH-06 | `~/.zshrc.local` の有無。あれば PASS、なければ SKIP（理由「任意」） | なし | なし |
| ZSH-07 | 環境変数 `FPATH` に、存在しない `…/Cellar/zsh/…` のディレクトリが含まれない。`FPATH` が無ければ何も出さない。DETAIL は存在しないもの | WARN | 「zsh の更新前の環境を引き継いでいる可能性があります。ターミナルを開き直してください（tmux を使っている場合は、サーバーの環境も確認してください）。解消しない場合は、~/.zprofile などの FPATH の設定を確認してください」 |
| ZSH-08 | `.zsh/10_functions.zsh` の関数が使う `fzf-tmux` がある。zinit の `junegunn/fzf` のディレクトリがあれば、その `bin/fzf-tmux` が実行可能な通常のファイルであることを調べる。ディレクトリが無ければ、`PATH` に `fzf-tmux` があれば PASS、無ければ SKIP（理由「zinit のプラグインが未導入のため」）。DETAIL はディレクトリ | WARN | 「docs/troubleshooting.md の「fzf-tmux が無いとき」の手順でこのディレクトリを退避して、対話シェルを開き直してください」 |
| ZSH-09 | 固定の記録（`.zsh/zinit.lock`）を読める。形式の違う行と重なる行が無く、本体と `60_zinit.zsh` のすべてのプラグインに行がある。導入済みの本体とプラグインの HEAD が、記録と同じである。すべて満たせば 1 件の PASS。zinit が未導入なら、HEAD の確認は SKIP（理由「zinit が未導入のため」） | 記録の誤り：FAIL。HEAD が違うか、git のリポジトリではない：WARN | 記録の誤り：直し方。HEAD が違う：「make init を実行してください。切り替わらなければ、docs/troubleshooting.md の「zinit の固定」を見てください」 |

- ZSH-03 が WARN の場合、ZSH-04 は SKIP とする。
- ZSH-09 は読み取るだけで、`git fetch` を実行しない。設計は `05b-sources.md` 9 章にある。
- ZSH-08 が警告するのは、主に、以前の設定が取得した、fzf のリリースのバイナリだけのディレクトリが残っている場合である。取得が途中で終わったものや、壊れたものも警告する。手を加えた写しの可能性もあるので、対処は削除ではなく退避にする。zinit はディレクトリがあれば取得し直さないので、設定を変えただけでは直らない。zinit はこのディレクトリを `PATH` の先頭に入れるため、Linux では MIS-06 の「fzf が mise の管理外です」も同時に出る。別の `fzf-tmux`（Homebrew の fzf に付くものなど）が `PATH` にあっても、古い fzf が優先されるので、警告する。doctor はディレクトリを消さない。
- ZSH-07 の対象を Homebrew の版ごとの場所（`Cellar/zsh`）に絞るのは、誤報を避けるためである。zsh は、`/usr/local/share/zsh/site-functions` のような場所を、存在しなくても `fpath` の既定値に入れることがある。任意のディレクトリ（`~/.zsh/Completion` など）を後から消した場合も対象にしない。
- ZSH-07 が調べるのは、引き継いだ環境変数だけである。`.zsh/00_base.zsh` が export を外したシェルでは、そのシェル自身の `fpath` に消えた場所があっても、doctor からは見えない。
- zinit のプラグインディレクトリの命名（`<owner>---<repo>`）は、実装時に実機で確認する。異なっていた場合は、この設計書の該当箇所を PR 内で修正する。

### 12.5 tmux（`50_tmux.sh`、見出し `Tmux`）

tmux が存在しない場合は、1 件の SKIP だけを発行する（不足自体は SYS-05 が報告する）。

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| TMX-01 | tmux のバージョンが 3.2 以上である（`.tmux.conf` が `terminal-features` と `extended-keys` を使うため） | WARN | 「tmux を 3.2 以上に更新してください」 |
| TMX-02 | TPM（`~/.tmux/plugins/tpm/tpm`）が存在する | WARN | `git -C <DOTPATH> submodule update --init` |
| TMX-03 | `~/.tmux.conf` の `set -g @plugin '<owner>/<repo>'` の各行（`tpm` を除く）に対応する `~/.tmux/plugins/<repo>` が存在する。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | 「tmux 内で prefix + I を押してください」 |

`~/.tmux.conf` が読めない場合（リンクの欠落は DOT-03 が報告済み）は、リポジトリ側の `.tmux.conf` を使う。

### 12.6 mise（`60_mise.sh`、見出し `Mise`）

mise が存在しない場合は、MIS-02 と MIS-03 だけを実行し、残りを 1 件の SKIP にまとめる（不足自体は SYS-05 が報告する）。
`get_os` が `win` の場合は、MIS-01 だけを実行し、残りを SKIP とする（Windows の配置方式が異なるため。課題 I-5）。

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| MIS-01 | mise のバージョン | なし | なし |
| MIS-02 | `~/.config/mise/conf.d/dotfiles.toml` が `$DOTPATH/.config/mise/config.toml` へのリンクである（`link_state`）。Linux では `conf.d/linux-tools.toml` と `$DOTPATH/etc/init/linux/mise-tools.toml` も同様 | WARN | `make init` |
| MIS-03 | `~/.config/mise/config.toml` が旧バージョンの配布物でない。実ファイルで `cksum` が `LEGACY_MISE_CONFIG_CKSUM` と一致する場合、またはリポジトリの設定へのリンクである場合に異常とする | WARN | 「旧方式の設定が残っています。`make init` で移行されます」 |
| MIS-04 | `mise ls --installed --no-header` が成功する | FAIL。以降は SKIP | 「`mise doctor` で確認してください」 |
| MIS-05 | `mise_config_tools` が返す各ツールが、MIS-04 の出力の 1 列目に存在する。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | `mise install` |
| MIS-06 | 導入済みの各ツールについて、対応するコマンド（下表）の `command -v` の結果が mise のデータディレクトリ配下である。すべて該当すれば 1 件の PASS、該当しないものはコマンドごとに 1 件。DETAIL は実際のパス | WARN | 「mise 管理外のものが優先されています。`PATH` の順序を確認してください」 |
| MIS-07 | `PATH` に mise の shims ディレクトリ、または mise のインストール先が含まれる | WARN | 「新しいシェルを開くか、`.zshenv` のリンクを確認してください」 |

- mise のデータディレクトリは `${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}` とする。
- MIS-05 に渡す設定ファイルは、`make init` が渡しているものと同じにする（macOS：`.config/mise/config.toml`、Linux：それに `etc/init/linux/mise-tools.toml` を加える）。
- 未導入の判定に `mise ls --missing` を使わない理由は、`00-roadmap.md` 2.7 節のとおり、オフライン時に `latest` 指定のツールが結果から落ちるためである。

ツール名とコマンド名の対応を示す。
この表に無いツールは、ツール名をそのままコマンド名として扱う。

| ツール | コマンド |
|---|---|
| `python` | `python3` |
| `neovim` | `nvim` |
| `ripgrep` | `rg` |

既知の制約：MIS-05 はツール名の一致だけを見る。
設定が要求するバージョンと導入済みのバージョンが異なる場合（設定は node 24、導入済みは node 20 など）は検出できない。
Phase 5b で扱う。

### 12.7 nvim（`70_nvim.sh`、見出し `Neovim`）

nvim が存在しない場合は、1 件の SKIP だけを発行する（不足自体は SYS-05 が報告する）。
データディレクトリは `${XDG_DATA_HOME:-$HOME/.local/share}/nvim` とする。

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| NVM-01 | `nvim --version` の 1 行目から得たバージョンが 0.12 以上である（`nvim/README.md` の要件） | WARN | 「Neovim を 0.12 以上に更新してください」 |
| NVM-02 | lazy.nvim（`<data>/lazy/lazy.nvim`）が存在する | WARN | 「nvim を起動すると自動で取得されます」 |
| NVM-03 | `nvim/lazy-lock.json` に記載された各プラグインに対応する `<data>/lazy/<name>` が存在する。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | 「nvim で `:Lazy restore` を実行してください」 |
| NVM-04 | Treesitter のパーサーのビルドに必要なコマンドが存在する：`tree-sitter`、C コンパイラ（`cc` `gcc` `clang` のいずれか）、`tar`、`curl`。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | macOS：`brew install tree-sitter-cli` など。Linux：`make init` |
| NVM-05 | `nvim/lua/plugins/lsp.lua` の `ensure_installed` に列挙されたサーバーの実行ファイル（下表）が、`PATH` または `<data>/mason/bin` に存在する。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | 「nvim で `:Mason` を実行してください」 |
| NVM-06 | LSP サーバーの導入に必要な `npm` と `go` が存在する（`lsp.lua` 24–25 行目のコメントによる） | WARN | `mise install` |

- NVM-02 が WARN の場合、NVM-03 は SKIP とする。
- NVM-03 のプラグイン名は、`lazy-lock.json` の各行の先頭にあるキーから取り出す（1 行 1 プラグインの形式）。jq があれば jq を使い、なければ `sed` で取り出す。
- NVM-05 のサーバー名は、`lsp.lua` の `ensure_installed = { ... }` の行から引用符で囲まれた語を取り出す。

サーバー名と実行ファイル名の対応を示す。

| `ensure_installed` の名前 | 実行ファイル |
|---|---|
| `lua_ls` | `lua-language-server` |
| `bashls` | `bash-language-server` |
| `pyright` | `pyright-langserver` |
| `ts_ls` | `typescript-language-server` |
| `gopls` | `gopls` |

この表に無い名前が `ensure_installed` にある場合は、INFO で「対応表に無いため確認できません」と表示する。
対応表の更新漏れは、テスト T-17 が検出する。

### 12.8 claude（`80_claude.sh`、見出し `Claude Code`）

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| CLD-01 | `claude` コマンドが存在する | WARN | 「Claude Code を導入してください」 |
| CLD-02 | `~/.claude/settings.json` が単一の JSON オブジェクトである。jq があれば `jq -e -s 'length == 1 and (.[0] \| type == "object")'`、なければ `python3 -c` で `json.load` の結果が辞書であることを検査する。どちらも `doc_capture`（5 秒の時間制限）を通す。どちらも無ければ SKIP | FAIL | 「JSON の構文エラーを修正してください」 |
| CLD-03 | hook が使うコマンド `jq` `shellcheck` `zsh` が存在する。すべて存在すれば 1 件の PASS、不足は 1 件にまとめる | WARN | OS 別の導入コマンド |
| CLD-04 | 画像 skill が使う `op` と `python3` が存在する。すべて存在すれば PASS、不足があれば SKIP（理由「画像 skill を使う場合に必要: <不足したコマンド>」） | なし | なし |
| CLD-05 | `~/.claude/settings.local.json` の有無 | V | なし |
| CLD-06 | Linux の sandbox が使う `bwrap` と `socat` が存在する。Linux 以外と、`claude` が無い環境では SKIP | WARN「sandbox の OS レベルの制限が動いていない可能性があります」。無いことだけでは無効と断定できないため、断定しない | 「Claude Code の /sandbox で状態を確認してください」と、手動での導入（`bubblewrap`、`socat`。`make init` は導入しない） |

- `~/.claude/settings.json` が存在しない場合、CLD-02 は SKIP とする（リンクの欠落は DOT-03 が報告済み）。
- CLD-01 が WARN でも、CLD-02 以降は実行する。

### 12.9 platform（`90_platform.sh`、見出しは `Platform (macOS)` など）

**macOS**

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| OSX-01 | `brew` が存在する | FAIL。以降は SKIP | `make init` |
| OSX-02 | Homebrew の場所が CPU アーキテクチャと一致する。`arm64` なら `/opt/homebrew/bin/brew`、`x86_64` なら `/usr/local/bin/brew` が実行可能である | WARN | 「アーキテクチャと異なる Homebrew が使われています」 |
| OSX-03 | `$DOTPATH/etc/init/osx/Brewfile` が存在する | FAIL | 「リポジトリ側のファイルがありません」 |
| OSX-04 | D。`brew bundle check --no-upgrade` が成功する。`--deep` が無いときは SKIP（理由「--deep を付けると実行します」） | WARN | `make init` |
| OSX-05 | `aerospace` が存在する場合、`~/.config/aerospace/aerospace.toml` が存在し、リポジトリのものと内容が一致する（`cmp -s`）。存在しない場合は SKIP | WARN | `FORCE=1 bash <DOTPATH>/etc/init/osx/50_aerospace.sh` |
| OSX-06 | `sketchybar` が存在する場合、`$DOTPATH/.config/sketchybar` 配下の各ファイル（`README.md` と `install.sh` を除く）に対応するファイルが `~/.config/sketchybar` にあり、内容が一致する。不一致と欠落の件数を 1 件にまとめる。存在しない場合は SKIP | WARN | `FORCE=1 bash <DOTPATH>/etc/init/osx/60_sketchybar.sh` |
| OSX-07 | `sketchybar` が存在する場合、`~/Library/Fonts/sketchybar-app-font.ttf` が存在する | WARN | `brew install --cask font-sketchybar-app-font` |

OSX-05 と OSX-06 で内容の不一致を WARN にする点は、`00-roadmap.md` の判断事項 4 の推奨案による。
ユーザーが B を選んだ場合は、WARN を INFO に変える。

**Linux**

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| LNX-01 | `apt-get` `dnf` `pacman` のいずれかが存在する。DETAIL に検出したものを表示 | WARN | 「`make init` は apt、dnf、pacman のいずれかを必要とします」 |
| LNX-02 | WSL である（`/proc/version` に `microsoft` を含む） | V | なし |
| LNX-03 | `~/.local/bin` が存在する場合、`PATH` に含まれる | WARN | 「新しいシェルを開くか、`.zshenv` のリンクを確認してください」 |
| LNX-04 | `/usr/share/keyrings/githubcli-archive-keyring.gpg` が存在する場合、いまの署名鍵の指紋を含む。gpg は鍵束の置き場所に書き込むため使わず、`grep` で指紋の 20 バイトを探す。ファイルがバイナリの形式であることを前提にした目安なので、見つからなくても、鍵が古いとは断定しない（`05b-sources.md` 5.1 節） | WARN | `docs/troubleshooting.md` の「GitHub CLI の apt の署名鍵を置き直す」 |

**Windows（Git Bash）**

| ID | 診断 | 異常時 | 対処方法の表示 |
|---|---|---|---|
| WIN-01 | 1 件の SKIP を発行する（理由「Windows ネイティブは限定対応です。WSL での利用を推奨します」） | なし | なし |
| WIN-02 | `pwsh` または `powershell.exe` が存在する | WARN | 「`make init` は PowerShell を必要とします」 |

**未対応の OS**

1 件の SKIP を発行する（理由「OS 固有の診断はありません」）。

---

## 13. OS 別の対応範囲

| セクション | macOS | Linux、WSL | Git Bash | 未対応の OS |
|---|---|---|---|---|
| system | 全項目 | 全項目 | 全項目 | 全項目（SYS-01 は WARN） |
| dotfiles | 全項目 | 全項目 | DOT-05、DOT-06 のみ | 全項目 |
| git | 全項目 | 全項目 | 全項目 | 全項目 |
| zsh | 全項目 | 全項目 | 全項目 | 全項目 |
| tmux | 全項目 | 全項目 | 全項目 | 全項目 |
| mise | 全項目 | 全項目（`linux-tools.toml` を含む） | MIS-01 のみ | 全項目 |
| nvim | 全項目 | 全項目 | 全項目 | 全項目 |
| claude | 全項目 | 全項目 | 全項目 | 全項目 |
| platform | OSX-01 から OSX-07 | LNX-01 から LNX-04 | WIN-01、WIN-02 | SKIP |

Intel Mac と Apple Silicon の違いは OSX-02 だけで扱う。
ディストリビューションの違いは LNX-01 と対処方法の文言だけで扱う。

---

## 14. エラーハンドリング

| 状況 | 動作 |
|---|---|
| 未知のオプション、`--only` に未知のセクション名 | 標準エラーに使い方を表示し、終了コード 2 |
| `DOTPATH` が不正（DOT-01） | 標準エラーに理由を表示し、終了コード 2 |
| 診断ファイルの `source` に失敗 | そのセクションを FAIL（「診断ファイルを読み込めません」）とし、続行する |
| 診断関数が異常終了（未定義変数、`exit`、シグナル） | そのセクションに FAIL（「診断が異常終了しました」）を 1 件加え、続行する |
| 外部コマンドが時間切れ（終了コード 143 または 137 を時間切れとして扱う） | その項目を WARN（「応答がありません（5 秒）」）とし、続行する |
| 外部コマンドが存在しない | 12 章の各セクションの規則に従う |
| Ctrl-C | 集計を表示せず、終了コード 130 で終了する |

- `doctor.sh` は `set -u` だけを有効にする。`set -e` と `ERR` の trap は使わない。
- 外部コマンドの成否は、`if` または `|| rc=$?` で明示的に受け取る。

---

## 15. テスト

### 15.1 方針

- テストは `etc/test/doctor_test.sh` と `etc/test/link_test.sh` に置き、既存の `mise_config_test.sh` の書式に合わせる。
- 実 `$HOME` と実際のツールに触れない。`HOME` は一時ディレクトリに差し替え、外部コマンドはスタブに置き換える。
- スタブは一時ディレクトリの `stub/` に置いた実行ファイルとし、呼び出された引数と `MISE_OFFLINE` の値を `calls.log` に追記する。`calls.log` は一時 `HOME` の外に置く。
- コマンドの不在を再現するときは、必要な基本コマンドだけをリンクした `PATH` を作る（補助関数 `make_sandbox_path`）。
- 異常終了の分離を試すため、`doctor.sh` は診断ファイルのディレクトリを環境変数 `DOCTOR_CHECKS_DIR` で差し替えられるようにする。この変数はテスト専用であり、`--help` には載せない。
- 両ファイルとも mode 100755 でコミットする。実行権限が無いテストは実行されない（課題 T-2）。

### 15.2 `link_test.sh`

| ID | 内容 | 期待 |
|---|---|---|
| L-01 | `DST` が `SRC` へのリンク | `ok` |
| L-02 | `DST` が存在しない | `missing` |
| L-03 | `DST` が存在しないパスへのリンク | `broken` |
| L-04 | `DST` が別のファイルへのリンク | `foreign` |
| L-05 | `DST` が実ファイル、実ディレクトリ | `conflict` |
| L-06 | `SRC` が存在しない | `src_missing` |
| L-07 | `SRC` をリンク経由のパスで指定し、`DST` は実体へのリンク | `ok` |
| L-08 | 空白を含むパス | 各状態を正しく返す |
| L-09 | 実行の前後でディレクトリの内容が変わらない | 変化なし |

### 15.3 `doctor_test.sh`

| ID | 内容 | 期待 |
|---|---|---|
| T-01 | 一時 `HOME` に `make deploy` を実行し、スタブを用意して doctor を実行 | 終了コード 0。出力に `✗` が無い |
| T-02 | 空の一時 `HOME` で doctor を実行 | 終了コード 1。`make deploy` という対処方法が出る。9 つのセクション見出しがすべて出る |
| T-03 | `~/.zshrc` を存在しないパスへのリンクに置き換える | `.zshrc` の FAIL。終了コード 1 |
| T-04 | `~/.gitconfig` を実ファイルに置き換える | `.gitconfig` の FAIL |
| T-05 | `~/.tmux.conf` を `/dev/null` へのリンクに置き換える | `.tmux.conf` の FAIL。DETAIL に `/dev/null` |
| T-06 | T-01、T-02 の状態で、既定、`--verbose`、`--quiet` を実行し、前後で一時 `HOME` の `ls -lR` とリポジトリの `git status --porcelain` を比較 | すべて変化なし |
| T-07 | スタブの `calls.log` を検査 | 11 章の許可リストにある呼び出しだけが記録されている。mise の呼び出しはすべて `MISE_OFFLINE=1`。`--deep` なしでの `brew bundle` の扱いは T-28 で検査する |
| T-08 | `DOCTOR_CHECKS_DIR` に、未定義変数を参照する診断と `exit 3` を実行する診断を加える | それぞれ「診断が異常終了しました」の FAIL。後続のセクションが実行される。終了コード 1 |
| T-09 | スタブの `uname` が `SunOS` を返す | 終了コードは 0 または 1。SYS-01 が WARN。platform は SKIP |
| T-10 | スタブの `uname` が `MSYS_NT-10.0` を返す | リンクの診断が SKIP。WIN-01 が出る |
| T-11 | 出力をパイプに渡す | エスケープ文字（`0x1b`）が含まれない。`--color` を付けると含まれる。`NO_COLOR=1` では含まれない |
| T-12 | `--help`、`--list`、未知のオプション、`--only nosuch`、`--verbose --quiet` | 順に終了コード 0、0、2、2、2。`--list` は 9 つの名前を出力 |
| T-13 | `--only git,mise` | 見出しが `Git` と `Mise` だけ |
| T-14 | WARN だけが出る状態（T-01 の状態からスタブの `delta` を除く） | 終了コード 0。集計の warnings が 1 以上 |
| T-15 | `~/.claude/settings.json` を不正な JSON の実ファイルに置き換える | CLD-02 が FAIL |
| T-16 | `etc/test/fixtures/mise/legacy-config.toml` を `~/.config/mise/config.toml` に置く | MIS-03 が WARN |
| T-17 | `lsp.lua` の `ensure_installed` のすべての名前が 12.7 節の対応表にある。`.tmux.conf` から取り出したプラグイン数が 1 以上。`60_zinit.zsh` から取り出したプラグイン数が 1 以上 | すべて成立 |
| T-18 | 環境変数 `FAKE_TOKEN=doctor-secret-env` を設定し、`~/.gitconfig.local` に `signingkey = doctor-secret-key` を、`~/.claude/settings.local.json` に `doctor-secret-json` を書いて `--verbose` で実行 | 出力に 3 つの文字列がどれも含まれない |
| T-19 | `HOME` を空白を含むパスにする。既存の `make deploy` は空白を含む `HOME` に対応していないため、`make list-links` の一覧からリンクを作り、doctor を実行 | 終了コード 0 |
| T-20 | スタブの `mise` が、子プロセスとして起動した `sleep` で 10 秒間応答しない | 全体が終了し、mise の項目が WARN（時間切れ）。他のセクションは実行される |
| T-21 | スタブの `mise ls --installed` が `node` だけを返す | MIS-05 が WARN。不足として `bun` などが表示される |
| T-22 | `--quiet` で T-01 の状態を実行 | セクション見出しと PASS が出ない。集計は出る |
| T-23 | `/bin/bash` のバージョンが 3 の場合、`/bin/bash etc/doctor/doctor.sh --list` を実行（それ以外の環境では SKIP と表示して成功） | 終了コード 0 |
| T-24 | `make -s --no-print-directory list-links` の出力 | 各行がタブ区切りの 3 フィールド。1 列目は `file` または `skill`。`.zshrc`、`claude/settings.json`、`nvim` の行がある |
| T-25 | `doc_version_ge` に、末尾の英字、桁数の違い、先頭の 0 を含むバージョンを渡す | 大小を正しく判定する |
| T-26 | zsh の構文エラー、`~/.gitconfig.local` の構文エラー | それぞれ ZSH-02、GIT-02 が FAIL。zsh は行番号とメッセージを表示 |
| T-27 | スタブの `uname` が `Darwin` を返し、AeroSpace と SketchyBar の設定が一致する場合と異なる場合 | 一致すれば PASS、異なれば WARN（終了コード 0） |
| T-28 | スタブの `uname` が `Darwin` を返し、`brew` が無い場合、ある場合、`--deep` の場合 | 無ければ OSX-01 が FAIL で終了コード 1、あれば PASS。`--deep` なしでは `brew` を実行しない。`--deep` では `HOMEBREW_NO_AUTO_UPDATE=1` で `brew bundle check` を実行する |
| T-29 | スタブの `nvim` `fzf` `zsh` `git` `python3` `jq` が受け取った環境変数 | すべての呼び出しで `MISE_OFFLINE=1`、`MISE_AUTO_INSTALL=0` |
| T-30 | 実行中の bash と `/bin/bash` で `doc_capture` を呼ぶ。子プロセスを持つコマンド、TERM を無視するコマンド、親だけが TERM で終わり TERM を無視する子が残るコマンド、すぐ終わるコマンド、失敗するコマンド | 順に 2 秒以内に時間切れ（143）、3 秒以内に時間切れ（137）、2 秒以内に時間切れ（143）、出力と終了コード 0、出力と終了コード 7。ジョブの通知が出力に混ざらない |
| T-31 | `settings.json` を `{}`、空、`{} {}`、`[]`、`{` にして、jq と python3 の両方の経路で検査 | `{}` は PASS、ほかは FAIL |
| T-32 | WARN が 1 件の場合と 2 件の場合の集計行 | `1 warning`、`2 warnings` |
| T-33 | `~/.claude/skills/commit` だけを実ディレクトリに置き換える | 終了コード 0。skill の WARN と対処方法。「リンク: N 件中 M 件が正常」が既定の出力に PASS で出る |
| T-34 | `~/.gitconfig` を実ファイルに置き換え、既定と `--verbose` で実行 | 終了コード 1。リンクの集計行は既定では出ず、`--verbose` では INFO で出る |
| T-35 | Linux で `shellcheck` だけが無い | CLD-03 の対処方法が `make init` になり、手動での導入を案内しない |
| T-36 | `~/.claude/hooks` が実ディレクトリ、無い、リンク、通常のファイル（DOT-08） | 順に PASS、DOT-08 の表示なし、WARN、WARN。リンクと通常のファイルでは、WARN は 1 件で、hook のリンクの FAIL が出ず、`make deploy` だけを勧めない。`~/.claude` がリポジトリ内を指すときと壊れているときは DOT-08 を出さない |
| T-37 | `bwrap` と `socat` が両方ある、片方が無い、macOS、`claude` が無い（CLD-06） | 順に PASS、WARN、SKIP、SKIP |
| T-38 | `NVIM_LOG_FILE` が無ければ現在のディレクトリに `nvim.log` を作るスタブの `nvim` | すべての呼び出しに `NVIM_LOG_FILE=/dev/null` が渡り、現在のディレクトリとリポジトリに `nvim.log` ができない |
| T-39 | `FPATH` が無い、すべて存在する、`Cellar/zsh` 以外の存在しない場所を含む、存在しない `Cellar/zsh` の場所を含む（ZSH-07） | 順に、何も出さない、PASS、PASS、WARN。WARN は消えた場所だけを示し、開き直すことと、解消しない場合に `~/.zprofile` などを確認することを案内する。終了コードは 0 |
| T-40 | 使い捨てのリポジトリで T-04、T-15、T-34 を実行し、リンクの削除だけを失敗させる（`rm` が失敗する、`rm` は成功を返すがリンクが残る） | 失敗として記録し、リンク先であるリポジトリのファイルに書き込まない |
| T-41 | 使い捨てのリポジトリで T-06 を実行し、`git status` を実行前か実行後に失敗させる | 失敗として記録し、「変化しない」という成功を表示しない |
| T-42 | zinit の `junegunn/fzf` のディレクトリが無い、`PATH` に別の `fzf-tmux` がある、リポジトリの写しがある、`bin/fzf-tmux` に実行権限が無い、`bin/fzf-tmux` がディレクトリである、バイナリだけがある、バイナリだけがあり `PATH` に別の `fzf-tmux` がある（ZSH-08） | 順に SKIP、PASS、PASS、WARN、WARN、WARN、WARN。WARN は場所と対処を示し、終了コードは 0。ディレクトリを消さない |
| T-43 | GitHub CLI の apt の署名鍵のファイルが無い、以前の鍵だけ、いまの鍵もある（LNX-04） | 診断の関数に鍵のファイルを渡して確かめる。順に、表示なし、WARN と `docs/troubleshooting.md` の手順の案内、PASS。鍵のファイルと `~/.gnupg` に書かない。本体は、環境変数で鍵のファイルの場所を変えられない |
| T-44 | zinit が未導入、すべて記録と同じ、本体とプラグインの HEAD が違う、git のリポジトリではない、記録に行が無いか 40 桁でない、記録のファイルが無い（ZSH-09） | 順に、SKIP、PASS（呼び出しは許可リストの範囲）、WARN（名前を示す）、WARN、FAIL、FAIL。WARN だけなら終了コード 0 |

T-09、T-10、T-23、T-27、T-28、T-37 以外のテストは、実行環境の OS で結果が変わらないよう、スタブの `uname` で OS を Linux に固定する。
T-23 は、CI の macos-latest で bash 3.2 による実行を保証するためのものである。

### 15.4 エッジケース

テストに含めないものも含め、実装時に考慮する状況を列挙する。

| 状況 | 期待する動作 |
|---|---|
| `DOTPATH` が `~/.dotfiles` 以外 | 正常に動く。パスを決め打ちしない |
| `DOTPATH` がリンク経由（`/tmp` と `/private/tmp`） | `link_state` の `-ef` により `ok` と判定する |
| `DOTPATH` に空白を含む | 既存の Makefile が対応していないため対象外。doctor は DOT-02 の FAIL として現れる |
| tarball で導入（`.git` が無い） | 見出しのハッシュを省き、DOT-05 と DOT-06 を SKIP |
| root で実行 | 特別な扱いをしない |
| `XDG_DATA_HOME` `XDG_CONFIG_HOME` が設定されている | データディレクトリの算出に反映する。`~/.config/mise` と `~/.config/nvim` は Makefile と init が決め打ちしているため、doctor も同じパスを使う |
| make が存在しない | SYS-04 と DOT-02 が FAIL。他は続行 |
| jq も python3 も存在しない | CLD-02 が SKIP |
| 別のクローンからデプロイされたリンク | DOT-03 が `foreign` で FAIL。DETAIL に現在のリンク先を表示 |
| Claude Code や CI の非対話シェルから実行 | 色なしで動く。`PATH` に関する診断は、呼び出し元の `PATH` を反映する |
| tmux の中から実行 | tmux サーバーに問い合わせない |
| mise の設定に構文エラー | MIS-04 が FAIL |
| ロケールが `C` | 記号を ASCII に置き換える |

---

## 16. 受け入れ条件

1. `make doctor` が macOS と Ubuntu で動作し、12 章の診断を実行する。
2. `make test` が ubuntu-latest と macos-latest の CI で成功する。`link_test.sh` と `doctor_test.sh` がスキップされずに実行されている（ログで確認する）。
3. `make test` の実行後、作業ツリーに変更が無い（既存の CI の確認ステップが成功する）。
4. T-06 と T-07 が成功する。doctor が読み取り専用で、許可リスト外のコマンドを実行しない。
5. セットアップ済みの実機（ユーザーの Mac）で `make doctor` を実行し、FAIL が 0 件である。FAIL が出た場合は、実環境の問題か誤検知かを PR の説明に記録する。
6. セットアップ済みの実機で、既定の実行が 5 秒以内に終わる。
7. ShellCheck が、新規ファイルに対して既存の除外ルールの範囲で警告を出さない。
8. `README.md` と `STRUCTURE.md` が更新されている。
9. 実機で確認した次の 3 点が、PR の説明に記録されている：zinit のプラグインディレクトリ名（ZSH-04）、`mise ls --installed --no-header` の 1 列目が設定ファイルのツール名と一致すること（MIS-05）、GNU Make 3.81 での `list-links` の動作。
10. 既存のターゲット（`deploy` `init` `test` `clean` など）の挙動が変わっていない。

---

## 17. 将来の拡張

- **診断の追加**：既存の `checks/NN_<name>.sh` に項目を足す。新しいセクションは、`checks/` にファイルを追加し、`doctor.sh` のセクション一覧に名前と見出しを 1 行加える。
- **JSON 出力**：`doc_render` を差し替えるだけで実現できる。診断関数は変更しない。
- **OS 別テストの移行（Phase 3a）**：`etc/test/osx/init_brew_test.sh` などの環境診断を削除し、doctor に一本化する。
- **`deploy_test.sh` の共通化（Phase 3a）**：`check_link` を `link_state` に、対象一覧を `make list-links` に置き換える。
