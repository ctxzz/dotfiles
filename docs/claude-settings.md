# Claude Code の権限規則、sandbox、hook

`claude/settings.json` の設定が何を守り、何を守らないかを説明する。
このファイルは `make deploy` で `~/.claude/settings.json` にリンクされるので、dotfiles だけでなく、すべてのプロジェクトに効く。
設計の経緯は [design/02a-claude-settings.md](design/02a-claude-settings.md) にある。

> **確かめた範囲**
> 実機で確かめたのは、hook が検査の結果を Claude に返すことだけである（2026-12-27、macOS）。
> 権限規則の判定、sandbox、権限モードの動作は、2026-12-26 と 12-27 に確認した公式ドキュメントの記述による。
> Claude Code 本体で規則がどう判定されるかは、確かめていない。

## 3 つの仕組みの分担

| 仕組み | すること | 効かない範囲 |
|---|---|---|
| 権限規則（`permissions`） | ツールやコマンドを実行する前に、許可する、確認する、拒否するのどれにするかを決める | Bash の規則は文字列の照合であり、境界ではない。`sh -c '…'`、絶対パスでの実行、オプションの順序を変えた形には一致しないことがある |
| sandbox（`sandbox`） | 実行中の Bash とその子プロセスについて、書き込み先と接続先を OS が制限する | Read、Edit、Write のツール、hook、MCP サーバー。作業ディレクトリの中の削除や上書き |
| hook（`hooks`） | ファイルの編集のあとなどに、決まったコマンドを実行する | hook 自体は sandbox の外で、利用者の権限で動く |

権限規則は deny、ask、allow の順に評価され、最初に一致した規則で決まる。

sandbox を起動できない環境では、コマンドは制限なしで実行される。
Linux では bubblewrap（`bwrap`）と socat が必要だが、`make init` は導入しない。
`make doctor` は、どちらかが見つからなければ警告する。
実際の状態は、Claude Code の `/sandbox` で確認する。

## `denyRead` と `Read(...)` の deny を両方書いている理由

`~/.ssh` や `~/.aws/credentials` などは、`sandbox.filesystem.denyRead` と `permissions.deny` の両方に書いてある。
効く相手が違うので、片方だけでは足りない。

- `denyRead` は、Bash とその子プロセスの読み取りを止める。Read ツールには効かない。
- `Read(...)` の deny は、Claude Code のファイルを扱うツールを止める。任意のプログラムがファイルを開くことまでは止められない。

`Read(...)` の deny は、同じパスへの Edit と Write も止める。
書き込みを止める規則は `Edit(...)` と書く。
パスを指定した `Write(...)` は、受け付けられるが照合に使われない。

## `allowedDomains` に `github.com` を入れている危険

`github.com` は、git の取得に必要なので許可している。
一方で、issue、gist、リポジトリへの push など、だれでも書き込める場所でもある。
sandbox の中のコマンドが読んだ内容を、そこへ送ることを、ドメインの制限では止められない。
`*.githubusercontent.com` や `*.npmjs.org` のような広い指定も同じである。

ドメインを足すときは、取得できる内容だけでなく、送れる先が増えることも考える。

## 確認が出る操作

どう扱われるかは、権限モードで変わる。

### どのモードでも必ず確認が出るもの

ask に書いた 9 件である。
allow より先に評価され、auto モードでも自動では承認されない。

| 規則 | 理由 |
|---|---|
| `Bash(git push *)` | 外部に公開される |
| `Bash(git reset --hard *)`、`Bash(git clean *)` | コミットしていない変更や、追跡していないファイルを失う |
| `Bash(make uninstall *)`、`Bash(make install *)` | dotfiles では、リポジトリの削除と、環境全体の変更になる |
| `Edit(**/claude/settings.json)`、`Edit(**/claude/hooks/**)` | 権限規則と、sandbox の外で動くスクリプトを変えられる |
| `Edit(**/claude/skills/gen-image/gen_image.py)`、`Edit(**/claude/skills/review-image/describe_image.py)` | API キーを渡された状態で、確認なしに実行される |

この規則にも限界がある。

- コマンドの規則は文字列の照合なので、`git -C <dir> clean` や、オプションの順序を変えた形には一致しない。
- `Edit(**/…)` が一致するのは、現在のディレクトリの下だけである。
- `Edit(...)` の ask が止めるのは Edit と Write のツールである。Bash のリダイレクトによる書き換えにも効くかどうかは、確かめていない。

### Manual モード

allow に無い操作は、すべて確認が出る（読み取りだけの `git status` や `find` など、Claude Code が規則なしで許可するものを除く）。
主なものは次のとおりである。

| 操作 | 理由 |
|---|---|
| `make` の `doctor`、`help`、`list-links`、`test` 以外 | `make deploy`、`make init`、`make upgrade` などは環境を変える。ほかのプロジェクトのターゲットは、何をするか分からない |
| `git` の `add`、`commit`、`fetch`（`git fetch`、`git fetch origin`、`git fetch --prune` の 3 つの形）以外の変更 | ブランチの切り替え、`restore`、`stash`、`rebase` などは、作業中の変更を失うことがある。`git fetch` は、オプションによっては任意のコマンドを実行できる |
| `brew` の `info`、`list`、`outdated` 以外 | 導入、更新、削除は環境を変える |
| `source`、`bash <ファイル>`、`bash -n`、`zsh -n` | 任意のファイルやコマンドを実行できる。`-n` は、後ろに `+n` を付けると解除される。構文の検査は hook が行う |
| `mv`、`ln` | ファイルを上書きできる |
| 作業ディレクトリの中のファイルの編集 | セッションごとに最初の 1 回。「このセッションでは編集を許可」を選ぶと、以後は確認が出ない |
| 作業ディレクトリの外のファイルの編集 | 毎回。Edit と Write は sandbox の制限を受けない |

### auto モード

公式ドキュメントによれば、次のように動く。

- allow に無い操作は、確認ではなく分類器が判断する。このため、上の表の操作でも、確認が出るとは限らない。
- 分類器は、`git reset --hard` や `git clean` のような破棄や、強制 push などを既定で止める。
- 広い allow の一部は、auto モードに入ると外される。
- 保護されたパス（`.git`、`.claude` など）への書き込みも、確認ではなく分類器の判断に回る。

auto モードで確実に確認を求めたい操作は、allow から外すだけでは足りず、ask に書く必要がある。

## 許可した規則に残る危険

次の規則は、危険が残ることを承知のうえで許可している。

- **`make doctor`、`make help`、`make list-links`、`make test`**：実行される内容は、そのプロジェクトの Makefile が決める。信頼できないリポジトリで Claude Code を起動すると、これらの名前のターゲットが確認なしで実行される。
- **`op run … gen_image.py *`、`op run … describe_image.py *`**：引数は自由で、`-o` で出力先を指定できる。API キーは 1Password から渡される。
- **`brew info *`、`brew list *`、`brew outdated *`**：Homebrew と tap のコードが動く。
- **`git commit *`**：`--amend` で直前のコミットを書き換えられる。元のコミットは reflog から戻せる。
- **`git add *`、`git commit *`**：そのリポジトリの hook やフィルタが動く。

信頼できないリポジトリでは、Claude Code を起動する前に、Makefile と git の設定を確かめる。

## 「今後は確認しない」を選んだとき

確認の画面で「今後は確認しない」を選ぶと、規則がそのリポジトリの `.claude/settings.local.json` に保存される。
`claude/settings.json` には反映されず、git にも無視される。

- 広い規則が保存されると、`claude/settings.json` で狭めた範囲が、そのリポジトリでは広がる。ask の 9 件は、allow より先に評価されるので残る。
- dotfiles リポジトリにこのファイルがあると、`make uninstall` は、リポジトリの中に Claude Code の状態があると判断して中止する。必要なければ、中身を確かめてから削除する。

## 設定を変えるとき

### hook を足す

hook は sandbox の外で動くので、次の決まりを守る。

1. 入力から取り出した値（ファイル名など）を、コマンドの文字列に埋め込まない。`xargs -I {} sh -c '… {}'` のような形は、ファイル名をコマンドとして実行する。値は、引用符で囲んだ変数として渡す。
2. スクリプトは `claude/hooks/` に置き、`Makefile` の `CLAUDE_HOOKS` に書く。
3. `etc/test/claude_hook_test.sh` にテストを書く。空白や記号を含むファイル名でも確かめる。
4. Claude に結果を伝えるには、標準エラーに書いて終了コード 2 で終わる。終了コード 0 の通常の出力は、Claude に届かない。

### allow、ask、deny、sandbox を変える

`etc/test/claude_settings_test.sh` は、allow と ask が期待する一覧と完全に一致することを確かめる。
規則を変えるときは、このテストの一覧も同じ PR で変える。
deny の規則が減った場合や、sandbox の範囲が変わった場合も、テストが失敗する。

allow に足す前に、引数が何であっても害が小さいかを考える。
そうでなければ、`Bash(make test)` のように、`*` を使わない完全一致の規則にする。
