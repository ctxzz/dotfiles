# 困ったとき

`make init`、`make doctor`、`make test-integration` が、警告を出したときや止まったときの手順をまとめる。導入と日常の操作は、[README.md](../README.md) にある。

## 取得元の検証に失敗したとき

Linux の `make init` は、mise のインストーラの署名と、GitHub CLI の apt の署名鍵の指紋を確かめる。
確かめられなければ、実行も配置もせずに止まる。
検証を飛ばして手で入れる前に、次を順に試す。

1. `make update` でリポジトリを最新にし、`make init` を再実行する。鍵の交代に対応済みなら、これで直る。
2. 「gpg が見つからない」と出たら、`gnupg`（Fedora では `gnupg2`）を入れる。
3. 「署名がありません」「読めません」と出たら、プロキシなどが別の内容を返していないかを確かめ、時間をおいて再実行する。
4. 「期限が切れています」「署名ではありません」「許可していない鍵」と出たら、鍵が替わった可能性がある。公式の文書で新しい指紋を確かめてから、鍵を更新する。
   - mise：[etc/init/linux/keys/README.md](../etc/init/linux/keys/README.md)
   - GitHub CLI：[docs/design/05b-sources.md](design/05b-sources.md) の 5 章

公式の文書でも確かめられない場合は、取得元が改変された可能性があるため、導入しない。

### GitHub CLI の apt の署名鍵を置き直す

`make doctor` が「GitHub CLI の現在の apt の署名鍵を確認できません」と警告したときに行う。
以前の鍵しか無い機械では、`gh` が更新されなくなる。
以前に取得した一覧が残っていれば、`apt-get update` は警告だけで終わる場合がある。

1. 専用の一時ディレクトリに、鍵を取得する。同じシェルのまま 4 まで進める。

   ```bash
   tmp="$(mktemp -d /tmp/key.XXXXXXXX)" &&
     curl -fsSL -o "$tmp/gh.gpg" https://cli.github.com/packages/githubcli-archive-keyring.gpg
   ```

   ここで失敗したら、先に進まず、4 で片付けてからやり直す。

2. 鍵の内容を表示し、主鍵（`pub`）の数、指紋、期限を、[cli/cli の文書](https://github.com/cli/cli/blob/trunk/docs/install_linux.md)と見比べる。

   ```bash
   gpg --homedir "${tmp:?}" --show-keys "$tmp/gh.gpg"
   ```

   文書に無い主鍵が 1 つでもあるか、期限の切れていない主鍵が無ければ、3 に進まず、4 で片付ける。
3. 確かめられた場合だけ、正式な場所に置く。

   ```bash
   sudo install -m 0644 "${tmp:?}/gh.gpg" /usr/share/keyrings/githubcli-archive-keyring.gpg
   ```

4. 一時ディレクトリを片付ける。

   ```bash
   rm -rf "${tmp:?}"
   ```

## fzf-tmux が無いとき

fzf の本体は、Linux では mise、macOS では Homebrew が入れる。
zinit は、zsh の関数が使う `fzf-tmux` のために、fzf のリポジトリを取得する。

以前の設定は、zinit からも fzf のバイナリを入れていた。
そのバイナリだけを取得した機械では、設定を更新しても `fzf-tmux` は使えず、古い fzf が優先され続ける。
`make doctor` が「zinit の fzf のプラグインに fzf-tmux がありません」と警告したら、次を 1 度だけ実行する。
zinit が取得した fzf のディレクトリを、`~/zinit-fzf-backup.*` に移す。

```bash
backup="$(mktemp -d "$HOME/zinit-fzf-backup.XXXXXX")" && mv "${XDG_DATA_HOME:-$HOME/.local/share}/zinit/plugins/junegunn---fzf" "$backup/"
```

そのあと、新しいターミナルを開く。zinit が fzf のリポジトリを取得する（ネットワークが必要）。
`zinit update` では直らない。警告が出ない機械では、何もしなくてよい。

`make doctor` の警告が消えたら、退避したディレクトリは削除してよい。
fzf のリポジトリに自分で変更を加えていた場合は、削除する前に中身を確かめる。

## zinit の固定

zinit の本体とプラグインは、`.zsh/zinit.lock` に書いたコミットで固定している。
新しい機械では、対話シェルの初回の起動で、そのコミットが取得される。

### 固定を上げる

```bash
make zinit-lock
```

1 件だけを上げるときは、名前を指定する。

```bash
make zinit-lock PLUGIN=zsh-users/zsh-completions
```

表示された URL で取得元の差分を読み、`.zsh/zinit.lock` の変更をコミットする。
そのあと `make init` を実行し、シェルを開き直すと反映される。

### `make doctor` が「zinit の固定と違う版が入っています」と警告したとき

```bash
make init
```

導入済みのものが、記録のコミットに切り替わる。そのあと、シェルを開き直す。
「補完のファイルが増えています」と表示されたら、案内された `zinit creinstall` を zsh で実行する。

`make init` が切り替えずに警告したときは、理由に応じて次のようにする。

| 警告 | 対処 |
|---|---|
| ファイルに変更がある、取得元に無いコミットがある | 表示されたディレクトリで `git status` と `git log` を見て、必要な変更を別の場所に残す。変更を元に戻してから、`make init` をやり直す |
| git の操作が途中である | 表示されたディレクトリで `git status` を見て、操作を終えるか、`git rebase --abort` などでやめる。必要な変更は別の場所に残し、`make init` をやり直す |
| 切り替えに失敗した（`would be overwritten` など） | git のメッセージにあるファイルを、別の場所に移す。`.gitignore` にあるファイルも、上書きしないように止めている。そのあと `make init` をやり直す |
| 自分で管理している可能性がある（ディレクトリか `.git` がリンクである、`.git` がディレクトリではない、`.git` の中にリンクがある、`.git` の中を確かめられないなど） | 別のリポジトリや worktree を変えないよう、自動では切り替えない。下の「自分で管理しているもの」を見る |
| 補完のディレクトリがリンクである | リンクの先は変えない。補完のエラー（`no such file or directory`）が出るときは、リンクの先にある、無くなったファイルを指すリンクを、自分で消す |
| 通常のファイルではない `.zwc` がある、古い `.zwc` を消せない | 表示されたファイルを、別の場所に移す。そのあと `make init` をやり直す |
| 固定の記録に、行が無い、正しい行が無い | `git diff .zsh/zinit.lock` で変更を見て、元に戻すか、行を足す |
| git のリポジトリではない | そのディレクトリを別の場所に移し、対話シェルを開き直す。fzf の場合は、上の「fzf-tmux が無いとき」の手順を使う |
| 取得元から取得できない | ネットワークを確かめて、`make init` をやり直す |
| 記録のコミットが取得元に無い | `.zsh/zinit.lock` のコミットを確かめる。`make zinit-lock` で書き直せる |

#### 自分で管理しているもの

プラグインを、worktree やリンクなどで自分で管理しているなら、そのままでよい。

- `make init` は、HEAD が記録と同じでも、実行のたびに警告する。管理を続けるなら、この警告は無視してよい。
- `make doctor` は、HEAD が記録と同じなら警告しない。違えば警告し、`make init` を実行しても消えない。

自分で管理しているつもりが無く、「`.git` の中を確かめられない」と表示されたら、表示されたディレクトリの `.git` の権限を確かめる。

固定に戻すには、表示されたディレクトリ（またはリンク）を別の場所に移し、対話シェルを開き直す。
ただし、git の worktree は、`mv` で動かさない。元のリポジトリが、場所を見失うためである。
元のリポジトリで場所を確かめ、git のコマンドで移す。

```bash
git worktree list
```

```bash
git worktree move <表示されたディレクトリ> <移す先>
```

`git worktree list` に、いまの場所が無ければ、worktree の写しか、手で動かした worktree の可能性がある。

- もとの worktree が、一覧の場所にいまもあり、写しだと確かめられたら、`mv` で移してよい。
- 手で動かした worktree なら、一覧に、動かす前の場所が `prunable` として残っていることが多い。先に、元のリポジトリで登録を直し、そのあと上の `git worktree move` で移す。

```bash
git worktree repair <いまの場所>
```

写しには `git worktree repair` を実行しない。登録が写しに付け替わり、もとの worktree が一覧から消える。
どちらか確かめられなければ、動かさずに、そのままにしておく。

仕組みと残るリスクは、[docs/design/05b-sources.md](design/05b-sources.md) にある。

## 統合テストが時計のずれで止まったとき

`make test-integration` が、イメージを作ったあと、次のように表示して止まる場合である（秒数と向きは、そのときのずれによる）。

```text
コンテナの時計が、ホストの時計より 12120 秒（約 3 時間 22 分）遅れています
…
コンテナの時計がずれているので、統合テストを実行しませんでした（終了コード 1）
```

Mac がスリープしたあと、Podman の仮想マシンの時計が、遅れたままになることがある。コンテナは、仮想マシンの時計を使う。
そのまま実行すると、ダウンロードの証明書が「まだ有効でない」と判定されるなど、時計が原因とは分かりにくい形で失敗する。
そのため、ずれが 60 秒を超えていたら、統合テストを始めない。

macOS では、次の手順で直す。

1. Podman の仮想マシンを止めて、起動し直す。動いているほかのコンテナも止まる。

   ```bash
   podman machine stop
   ```

   ```bash
   podman machine start
   ```

2. 仮想マシンと Mac の時計を並べて、同じ時刻になったことを確かめる。

   ```bash
   podman machine ssh date -u
   date -u
   ```

3. `make test-integration` を再実行する。

Linux のコンテナは、ふつうはホストと同じ時計を使うので、ずれない。

「コンテナの時計を読めませんでした」という警告だけなら、時計を確かめずに、統合テストを続けている。
