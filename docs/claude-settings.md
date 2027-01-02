# Claude Code の権限規則、sandbox、hook

`claude/settings.json` の設定が何を守り、何を守らないかを説明する。
このファイルは `make deploy` で `~/.claude/settings.json` にリンクされるので、dotfiles だけでなく、すべてのプロジェクトに効く。
設計の経緯は [design/02a-claude-settings.md](design/02a-claude-settings.md) にある。

> **確かめた範囲**
> 2026-12-27 に、macOS の実機で次のことを確かめた。
>
> - hook が検査の結果を Claude に返すこと。
> - Claude Code v2.1.358 の auto モードで、`make doctor` が確認なしで実行され（「Allowed by auto mode」と表示されなかったので、allow の規則によると推定している）、`git clean -n` と、`claude/hooks/check-shell.sh`、`claude/skills/gen-image/gen_image.py` の編集で確認が出ること。
> - sandbox が動いていて、`~/.config/op` を読めないこと。「!」で実行したコマンドは sandbox の外で動くこと。
>
> Manual モードと `dontAsk` モードでの動作、オプションの順序を変えた形が ask をすり抜けること、ほかの規則の判定、Linux の sandbox は、確かめていない。
> これらの説明は、2026-12-26 と 12-27 に確認した公式ドキュメントの記述による。
> ドキュメントは最新の版についての説明なので、使っている版では動作が違うことがある。

## claude/ の配置と hook

`make deploy` also symlinks `claude/` into `~/.claude` directly from the Makefile,
using the same `ln -sfnv` convention as the rest. Config files (`CLAUDE.md`,
`settings.json`, `ai.env`), each skill under `skills/` and each script under `hooks/`
are linked individually, so Claude Code's runtime state (`projects/`, `history/`, `settings.local.json`,
global skills, …) is left untouched. When you add a skill, also add its name to
`CLAUDE_SKILLS` in the `Makefile`; `make test` reports any mismatch. The source directory is deliberately
dot-less so Claude Code does not pick it up as project config while you are
editing the dotfiles repo itself.

After Claude writes or edits a shell script, the `PostToolUse` hook in `settings.json`
runs `~/.claude/hooks/check-shell.sh`. It checks `.sh` and `.bash` files with `bash -n`
and ShellCheck (warnings and above), and `.zsh` files with `zsh -n`. If a check fails, the
output is passed back to Claude, which can then fix the file. Without `jq` the hook does
nothing; a missing `shellcheck` or `zsh` skips only that check.

The hook runs that script only if `~/.claude/hooks` is not a symlink and the script is the
one in the repo that `~/.claude/settings.json` is linked from (by an absolute path, as
`make deploy` does). Otherwise it runs nothing and
reports a non-blocking error. Run `make deploy` after updating the repo to create the link.

The `gen-image` / `review-image` skills resolve their API keys at run time from
1Password references in `claude/ai.env` (no secrets in the repo):

```bash
op signin                       # once per session
# you run (Claude shows the full command): ! op run --env-file="$HOME/.claude/ai.env" -- python3 -I ...
```

Run the command yourself, with `!` in front in the Claude Code prompt or without it in a
regular terminal. With the sandbox enabled, `op` could not read its own config when Claude
ran it, so it failed.

## 3 つの仕組みの分担

| 仕組み | すること | 効かない範囲 |
|---|---|---|
| 権限規則（`permissions`） | ツールやコマンドを実行する前に、許可する、確認する、拒否するのどれにするかを決める | Bash の規則は文字列の照合であり、境界ではない。`sh -c '…'`、絶対パスでの実行、オプションの順序を変えた形には一致しないことがある |
| sandbox（`sandbox`） | 実行中の Bash とその子プロセスについて、書き込み先と接続先を OS が制限する | Read、Edit、Write のツール、hook、MCP サーバー。作業ディレクトリの中の削除や上書き |
| hook（`hooks`） | ファイルの編集のあとなどに、決まったコマンドを実行する | hook 自体は sandbox の外で、利用者の権限で動く |

権限規則は deny、ask、allow の順に評価され、最初に一致した規則で決まる。

sandbox を起動できない環境では、コマンドは実行されるが、sandbox による OS レベルの制限が適用されない。
この場合も、権限規則と、auto モードの分類器は働く。
Linux では bubblewrap（`bwrap`）と socat が必要だが、`make init` は導入しない。
`make doctor` は、どちらかが見つからなければ警告する。
実際の状態は、Claude Code の `/sandbox` で確認する。

## `denyRead` と `Read(...)` の deny を両方書いている理由

`~/.ssh` や `~/.aws/credentials` などは、`sandbox.filesystem.denyRead` と `permissions.deny` の両方に書いてある。
効く相手が違うので、片方だけでは足りない。

- `denyRead` は、Bash とその子プロセスの読み取りを止める。Read ツールには効かない。
- `Read(...)` の deny は、Claude Code のファイルを扱うツールを止める。Bash では、`cat` のように Claude Code が認識できるコマンドにだけ適用される。

ただし、2 つは完全に独立しているわけではない。
sandbox が動いているときは、`Read(...)` の deny が読み取りの制限に、`Edit(...)` の allow と deny が書き込みの制限に、それぞれ反映されることがある（公式ドキュメントの「Permission rules that change sandbox access」）。
使っている版で反映されるかどうかは確かめていないので、両方に書いておく。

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

### ask に書いた 9 件

allow より先に評価され、どのモードでも自動では承認されない。
Manual モードと auto モードでは確認が出る。
`dontAsk` モードでは、確認を出さずに拒否する。

| 規則 | 理由 |
|---|---|
| `Bash(git push *)` | 外部に公開される |
| `Bash(git reset --hard *)`、`Bash(git clean *)` | コミットしていない変更や、追跡していないファイルを失う |
| `Bash(make uninstall *)`、`Bash(make install *)` | dotfiles では、リポジトリの削除と、環境全体の変更になる |
| `Edit(**/claude/settings.json)`、`Edit(**/claude/hooks/**)` | 権限規則と、sandbox の外で動くスクリプトを変えられる |
| `Edit(**/claude/skills/gen-image/gen_image.py)`、`Edit(**/claude/skills/review-image/describe_image.py)` | 利用者が「!」で実行するスクリプトを守る。API キーを渡して、sandbox の外で実行する |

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

- 権限規則に一致した操作は、原則としてその規則で決まる。ask に一致すれば確認が出る。
- 規則に一致しない操作のうち、読み取りと、作業ディレクトリの中のファイルの編集は、自動で承認される。
- それ以外は、確認ではなく分類器が判断する。このため、上の表の操作でも、確認が出るとは限らない。
- 分類器は、`git reset --hard` や `git clean` のような破棄や、強制 push などを既定で止める。
- 任意のコードを実行できる広い allow は、auto モードに入ると外される。この設定では `Agent` が当たり、サブエージェントの起動は分類器が判断する。auto モードを出ると元に戻る。
- 保護されたパス（`.git`、`.claude` など）への書き込みは、allow に一致しても、確認ではなく分類器の判断に回る。
- ただし、`~/.claude/settings.json` のようなリンクになっている設定ファイルのリンク先（`claude/settings.json`）は、auto モードでも確認が出ることがある。ask の規則は、これと重ねて置いている。

auto モードで確実に確認を求めたい操作は、allow から外すだけでは足りず、ask に書く必要がある。

## 画像の skill

`gen-image` と、`review-image` で外部の API に送る手順は、利用者が自分でコマンドを実行する。
Claude がコマンドを 1 行で示すので、Claude Code の入力欄で先頭に「!」を付けて実行する。
ふだんのターミナルで実行してもよい。

この設定で sandbox が有効な場合、実機の確認（macOS、Claude Code v2.1.358）では、Claude Code が実行した `op` が `~/.config/op` を読み取れず、コマンドが失敗した。
`sandbox.filesystem.denyRead` が読み取りを止めるからである。
`sandbox.allowUnsandboxedCommands` が `false` なので、sandbox の外でのやり直しもできない。

そのため、画像の skill は利用者が自分で実行する運用とする。
allow に規則が無いことは、実行の禁止ではない。Claude に実行させないことは、`SKILL.md` の指示による。

sandbox の設定は、次の理由で緩めていない。

- `sandbox.excludedCommands` に 2 つのスクリプトを書くと、sandbox の中のコマンドがスクリプトを書き換えたとき、次の実行で sandbox の外に出られる。
- `denyRead` から `~/.config/op` を外すと、sandbox の中のすべてのコマンドが `op` の設定を読める。それで動くかどうかも確かめていない。

公式ドキュメントによれば、「!」で実行するコマンドは、承認を求められずに実行され、ほとんどの場合は sandbox の外で動く。
実行する前に、示されたコマンドの中身を確かめる。
Claude が示すコマンドは sandbox の外で実行されるので、実行する前に、単一引用符の外に見慣れないものが無いかを見る。
Claude Code の画面からコマンドをコピーすると、折り返しの位置に改行が入ることがあるので、1 行になっていることを見てから実行する。

引用符が正しくても、どのファイルを読み書きするかは制限されない。

どちらのスクリプトも、指定した画像を外部の API（Gemini または OpenRouter）に送る。
手順の誤りに備えて、スクリプトは次の場合に、API を呼ばずにエラーで止まる。

| 対象 | 止まる場合 |
|---|---|
| `gen_image.py` の出力先 | 既にファイルがある（`--overwrite` があっても、読み取れないファイルなら止まる）。リンク（壊れたものを含む）やディレクトリなどがある。親のディレクトリが無い、または書き込めない |
| 両方のスクリプトの入力 | PNG、JPEG、GIF、WebP、HEIC の画像でない。20 MB（2000 万バイト。複数の場合は合計）を超える。空である。通常のファイルでない |

出力先のファイルを置き換えてよいときだけ、`--overwrite` を付ける。
`--overwrite` を付けても、リンクには書き込まない。`--ov` のような省略形は、引数のエラーになる。

API の呼び出しのあとは、次の場合に何も書かずに止まる。生成された画像は失われる。

- 出力先が、検査したときの状態と違う（何かが現れた、別のファイルに入れ替わった、権限が変わった、など）。`--overwrite` を付けていても止まる
- API から返ったデータが壊れている、または空である（画像かどうかは確かめない）

最後の確認と置き換え（失敗したときは後片付け）のあいだには、ごく短い隙間が残る。
その隙間に別のファイルが置かれると、そのファイルが置き換わる、または消える。
実行中に親のディレクトリのリンク先を変えると、画像は変える前のディレクトリに保存され、最後に表示されるパスは画像を指さないことがある。

HEIC は、iPhone の写真の形式（主要ブランドが `heic` か `heix`）だけを受け付ける。
AVIF や、主要ブランドが `mif1` のファイルは拒否される。

画像かどうかは、ファイル名ではなく先頭のバイト列で判定する。
画像の後ろに別のデータを付け足したファイルは通り、画像の内容を送ってよいかどうかも判定できない。
防げるのは、画像でないファイルを誤って送ることである。

Claude は、送信先のサービス、入力ファイル、出力ファイルをコマンドと一緒に示す。
入力が送ってよい画像であることと、出力先が新しいファイルか、置き換えてよいファイルであることを確かめてから実行する。

「!」で実行すると、コマンドと出力が会話に取り込まれる。
会話に入れたくなければ、ふだんのターミナルで実行する。
`review-image` は分析の結果を標準出力に出すので、ターミナルで実行したときは、続きを頼むために結果を貼り付ける。

`python3 -I` は、スクリプトと同じディレクトリや `PYTHONPATH` のモジュールを読み込まないので、そこに置かれた別のファイルが API キーを受け取ることを防ぐ。

## 許可した規則に残る危険

次の規則は、危険が残ることを承知のうえで許可している。

- **`make doctor`、`make help`、`make list-links`、`make test`**：実行される内容は、そのプロジェクトの Makefile が決める。信頼できないリポジトリで Claude Code を起動すると、これらの名前のターゲットが確認なしで実行される。
- **`brew info *`、`brew list *`、`brew outdated *`**：Homebrew と tap のコードが動く。
- **`git commit *`**：`--amend` で直前のコミットを書き換えられる。元のコミットは reflog から戻せる。`--no-verify` で、`pre-commit` と `commit-msg` の検査を省ける。
- **`git add *`**：`-f` で、`.gitignore` の対象（`.env` など）もステージできる。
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
