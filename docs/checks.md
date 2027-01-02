# テストと診断

リポジトリのテスト、この機械の診断、zsh の起動時間の計測について書く。対象、使い方、終了コードをまとめる。要点は [README.md](../README.md) にある。
本文は英語である。次の PR で日本語に訳す。

## テスト（make test）

- `make test` is read-only: ShellCheck (bash/sh scripts incl. `etc/install`,
  `etc/lib`, `bin/`), `zsh -n` (`.zshrc`, `.zshenv`, `.zsh/`), and deploy tests,
  which run against a temporary `$HOME`.
- Tests focus on repository files and temporary environments. Init scripts for
  every OS are checked statically on any OS. Use `make doctor` to diagnose the
  machine configuration.
- `bash32_test.sh` checks shell files and the shell code blocks in the docs for a variable
  directly followed by a full-width character, which bash 3.2 (macOS) and zsh can misread.
- `env_locale_test.sh` checks bash files and the `Makefile` for a temporary locale setting without `env`
  (`LC_ALL=C sort`), which can crash bash 5.3 on macOS.
- Each test file's duration is shown, and the five slowest are listed at the end.
- PowerShell syntax checks run when `pwsh` or `powershell.exe` is available.
  PowerShell is required on Linux CI.
- Checks whose prerequisites are missing are counted and listed as skipped, not
  as passed. With `CI=true`, a missing ShellCheck, zsh, python3
  or Neovim is a failure.
- `make lint-fix` applies ShellCheck's auto-fixes (modifies files).
- `make test-container` runs `make deploy` and `make test` in a Podman container
  (`OS=ubuntu`, `fedora`, `arch`, `macos` or `windows`; default `ubuntu`).
  `make test-container-full` (same `OS` values) also runs `make init` while building the image.
  Both use the network (base image and packages).
  - They test the **committed** contents of `HEAD`. Uncommitted changes and untracked
    files are not included; commit first to test them. The commit is printed, with a
    warning and a count if the working tree has such changes.
  - They need a Git checkout. The build stops if the exported files differ from the
    commit, for example because of `export-ignore` or a filter in `.git/info/attributes`.
- `make test-integration` checks a real setup in a throwaway Ubuntu 24.04 container
  (Podman), as a regular user: it runs `make deploy && make init` twice and compares
  the resulting state, then starts zsh and Neovim and checks that they load this
  configuration without errors.
  - It tests the **committed** contents of `HEAD`, like `make test-container`.
  - It needs Podman (on macOS, a running Podman machine) and the network. It takes no
    arguments, and is not part of `make test`.
  - It does not pass host environment variables to the container, including
    `GITHUB_TOKEN` and proxy settings, so it does not work where a proxy is required.
    Without a token, GitHub's rate limit can make it fail; it reports that and does not retry.
  - The first run took about 2.5 minutes after the image build (Apple Silicon Mac). Each step
    has a time limit (57 minutes in total, plus the image build).
  - It never prints the contents of files in the container's home directory. If a tracked file of
    this repository changes during the run, it prints only the path and what changed. For
    `nvim/lazy-lock.json` it also prints the names and commits of the changed plugins.
  - Each tested commit gets its own image, `localhost/dotfiles-integration:<commit>`, and
    the images of earlier runs are removed after the test, so one image normally remains.
    An image that is in use or cannot be removed stays; this is reported but does not change
    the test result. Runs of the same user do not overlap: a later one waits for the earlier
    one to finish. To remove the last image too, list it with
    `podman images localhost/dotfiles-integration` and run `podman rmi` on its name.
  - The full output is saved to a file on the host. On failure, a short summary to paste
    into a report is printed at the end.
  - CI runs it weekly and on demand (`.github/workflows/integration.yml`), not on pull requests.

## 診断（make doctor）

`make doctor` checks whether *this machine* is set up as the dotfiles expect:
symlinks, required commands, Git / zsh / tmux / mise / Neovim / Claude Code
config, and OS-specific pieces. It never changes anything, and it stays offline
unless you pass `--deep`; each warning or failure comes with a one-line hint.

- `make doctor` diagnoses the real `$HOME` and the installed tools.
- `make test` verifies the code in this repo.

```bash
make doctor                                  # all sections
make doctor-verbose                          # versions, paths, each link
make doctor DOCTOR_ARGS="--only mise,nvim"   # selected sections (--list shows names)
make doctor DOCTOR_ARGS="--deep"             # also run slow checks (brew bundle check)
bash etc/doctor/doctor.sh --quiet            # warnings and failures only
```

`--deep` は Homebrew を実行し、ネットワークに接続する場合があります
(`--deep` runs Homebrew, which may access the network).

Exit codes of `etc/doctor/doctor.sh`: `0` no failures (warnings are allowed),
`1` at least one failure, `2` usage error or invalid `DOTPATH`. Through `make`,
any non-zero code becomes `2`.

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
