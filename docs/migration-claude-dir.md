# `~/.claude` の移行

この手順が要るのは、`~/.claude` が、リポジトリの中へのリンクになっている、古い状態の機械だけである。

古い `make deploy` は、リポジトリ直下に `.claude/` があると `~/.claude` をそこへのリンクにしていた。
この状態では Claude Code の会話履歴や設定がリポジトリの作業ツリーの中に置かれ、
`git clean -fdx` などで失われるおそれがある。
次の手順で `~/.claude` を実ディレクトリに戻す。

前提：

- リポジトリを最新の `master` に更新してある。古い Makefile のまま移行すると、次の `make deploy` が同じリンクを作り直す場合がある。
- Claude Code（ターミナル、エディタの拡張機能、デスクトップアプリ）をすべて終了している。
- リポジトリの場所が `~/.dotfiles` でない場合は、各コマンドの `repo=` の値を読み替える。

移行が済むまで、`make deploy` と `make clean` は Claude Code 関連のリンクに触れず、`make uninstall` は中止される。

## 手順 1：状態を確認する

```bash
cd ~/.dotfiles && make doctor DOCTOR_ARGS="--only dotfiles"
```

`~/.claude` についての WARN が出なければ、手順 2 は不要である。

## 手順 2：バックアップを作り、実ディレクトリに戻す

次のブロック全体をそのまま端末に貼り付ける。
想定外の状態を見つけると「中止」と表示して止まる。

```bash
BASH_ENV= bash --noprofile --norc <<'BASH'
set -euo pipefail
unset CDPATH
umask 077

repo="$HOME/.dotfiles"   # リポジトリの場所が違う場合は、この行だけ直す
src="$repo/.claude"
dst="$HOME/.claude"
changed="なし"
stop() { echo "中止: $1（ここまでに変更したもの: ${changed}）" >&2; exit 1; }

# 1. 修正版の Makefile であること
make -s --no-print-directory -C "$repo" list-not-deployed >/dev/null 2>&1 \
    || stop "Makefile が旧版です。master を更新してください"
links="$(make -s --no-print-directory -C "$repo" list-links)" \
    || stop "make list-links が失敗しました"
[ -n "$links" ] || stop "make list-links の出力が空です"
if printf '%s\n' "$links" | awk -F '\t' -v d="$dst" '$3 == d { found = 1 } END { exit !found }'; then
    stop "Makefile が ~/.claude をリンク対象にしています"
fi

# 2. ~/.claude がリンクで、リポジトリの .claude（空でない実ディレクトリ）を指していること
[ -L "$dst" ] || stop "~/.claude はリンクではありません"
[ -d "$src" ] && [ ! -L "$src" ] || stop "$src が実ディレクトリではありません"
src_phys="$(cd -P "$src" && pwd -P)" || stop "$src の場所を確認できません"
dst_phys="$(cd -P "$dst" && pwd -P)" || stop "~/.claude のリンク先を確認できません"
[ -n "$src_phys" ] && [ "$src_phys" = "$dst_phys" ] || stop "~/.claude が想定外の場所を指しています"
src_count="$(find "$src" | wc -l)" || stop "$src の件数を確認できません"
[ "$src_count" -gt 1 ] || stop "$src が空です。移行するものがありません"

# 3. リポジトリの外にバックアップを作り、件数を確かめる
backup="$(mktemp -d "$HOME/claude-home-backup.XXXXXXXX")" || stop "バックアップ先を作れません"
changed="バックアップ先 $backup の作成"
cp -a "$src" "$backup/claude" || stop "バックアップのコピーに失敗しました"
[ -d "$backup/claude" ] && [ ! -L "$backup/claude" ] || stop "バックアップが実ディレクトリではありません"
dst_count="$(find "$backup/claude" | wc -l)" || stop "バックアップの件数を確認できません"
[ "$src_count" -eq "$dst_count" ] || stop "バックアップの件数が一致しません（$src_count / ${dst_count}）"
changed="バックアップ $backup/claude の作成"
echo "バックアップ作成完了: $backup/claude"

# 4. リンクだけを削除する（末尾にスラッシュを付けない。中身は消えない）
rm "$dst" || stop "~/.claude のリンクを削除できません"
changed="バックアップ $backup/claude の作成、~/.claude のリンクの削除"
[ ! -e "$dst" ] && [ ! -L "$dst" ] || stop "~/.claude が残っているか、作り直されました"

# 5. 実体を本来の場所へ移動し、結果を確かめる
mv "$src" "$dst" || stop "移動に失敗しました"
changed="バックアップ $backup/claude の作成、~/.claude のリンクの削除、実体の移動"
[ -d "$dst" ] && [ ! -L "$dst" ] && [ ! -e "$src" ] || stop "移動後の状態が想定と異なります"
moved_count="$(find "$dst" | wc -l)" || stop "移動後の件数を確認できません"
[ "$moved_count" -eq "$src_count" ] || stop "移動後の件数が一致しません（$src_count / ${moved_count}）"

echo "移行完了: ~/.claude（$moved_count 件）"
BASH
```

「中止」のメッセージには、そこまでに変更したものが表示される。
「なし」または「バックアップ先の作成」だけであれば、`~/.claude` とリポジトリの `.claude/` は元のままである。
原因を解消してから、最初から実行し直す。

リンクの削除より後で止まった場合は、次の表で現在の状態を確かめる。

| `~/.dotfiles/.claude` | `~/.claude` | 対応 |
|---|---|---|
| ある | 無い | 移動の前で止まっている。`mv ~/.dotfiles/.claude ~/.claude` を実行する |
| 無い | 実ディレクトリで、`~/.claude/.claude/` が無い | 移動は済んでいる。会話履歴などが `~/.claude` の直下にあることを確かめてから、手順 3へ進む |
| 無い | 実ディレクトリで、`~/.claude/.claude/` がある | 移動のときに入れ子になった可能性がある。手順 3へ進まず、内側と外側の中身を確かめる |
| ある | 実ディレクトリ | 別のプロセスが `~/.claude` を作り直した可能性がある。`mv` を実行しない（入れ子になる）。両方の中身を確かめ、どちらを残すかを決める |
| 無い | 無い | バックアップ（`~/claude-home-backup.*/claude`）から `~/.claude` へコピーして戻す |
| どちらでも | 想定外のリンク、通常のファイル、その他の想定外の状態 | 何も実行せず、バックアップと現在の状態を確かめる |

## 手順 3：リンクを張り直して確認する

```bash
cd ~/.dotfiles && make deploy && make doctor DOCTOR_ARGS="--only dotfiles"
```

doctor の Dotfiles セクションに WARN と FAIL が無いことを確認する。
そのあと Claude Code を起動し、以前の会話履歴が見えることを確認する。

## 手順 4：不要になったリンクを削除する

以前の `make deploy` が作った `~/.gitignore` `~/.github` `~/.dockerignore` のリンクは、`make clean` では削除されない。
まず、`~/.gitignore` が Git から参照されていないことを確認する。

```bash
git config --show-origin --get core.excludesFile
```

何も表示されなければ参照されていない。
`~/.gitignore` が表示された場合は、下のコマンドから `.gitignore` を外し、グローバルの ignore を `~/.config/git/ignore` へ移すことを検討する。

次のコマンドは、このリポジトリが作ったリンクだけを削除する。別の場所を指しているリンクは残る。

```bash
(
repo="$HOME/.dotfiles"
for name in .gitignore .github .dockerignore; do
    file="$HOME/$name"
    if [ -L "$file" ] && [ "$(readlink "$file")" = "$repo/$name" ]; then
        rm "$file" && echo "削除: $file"
    fi
done
)
```

## 手順 5：バックアップを片付ける

数日使って問題が無ければ、手順 2 で作ったバックアップ（`~/claude-home-backup.*`）を削除する。
