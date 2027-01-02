## Overview

Personal dotfiles for macOS, Linux, and Windows. Includes configurations for zsh, bash, vim, tmux, and development tools.

## Features

- **Shell configurations**: zsh and bash with modern plugins and aliases
- **Version management**: mise for unified tool version management (Node.js, Python, Ruby, etc.)
- **Package manager unification**: ni for working with npm/yarn/pnpm/bun seamlessly
- **Terminal multiplexer**: tmux with custom configurations
- **Editor**: Neovim (Lua + lazy.nvim, see [`nvim/`](nvim/))
- **Workspace management**: Unified workspace system for cloud-synced and local directories (see [WORKSPACE.md](WORKSPACE.md))
- **Claude Code config**: `claude/` (CLAUDE.md, settings, custom skills) deployed into `~/.claude` without touching runtime state
- **Automatic deployment**: Makefile-based symlink management

## Installation

### Quick installation
To quickly install:
```console
curl -sL dot.omata.me | bash
```

The installer is a bash script ([`etc/install`](etc/install)); piping it to `sh`
(dash on Debian/Ubuntu) does not work. To review it before running:

```console
curl -sL dot.omata.me -o /tmp/dotfiles-install
less /tmp/dotfiles-install
bash /tmp/dotfiles-install
```

It clones this repo to `~/.dotfiles` and runs `make deploy`. Append `-s init`
(`curl -sL dot.omata.me | bash -s init`) to also run `make init`.

### Manual installation

```bash
# Clone the repository
git clone https://github.com/ctxzz/dotfiles.git ~/.dotfiles
cd ~/.dotfiles

# Deploy dotfiles (create symlinks)
make deploy

# Run initialization scripts
make init

# Or do everything at once
make install
```

`make install` runs `update` → `deploy` → `init`, one at a time and in this order.
`init` only installs what is missing; see [Initialization](#initialization).

### Update

`make update` brings this repo up to date:

- It pulls only the upstream of the current branch, and only as a fast-forward
  (`git pull --ff-only`). It never pulls `master` into another branch.
- It checks out submodules at the commits this repo records. It does not move them
  to their latest versions; Dependabot proposes those updates.
- It fails if the current branch has no upstream, or if the branch and its upstream
  have diverged. `HEAD` and the working tree are left unchanged. If only your branch
  is ahead, it pulls nothing and succeeds.
- If the submodule step fails, the pull that already succeeded is not undone. Fix the
  cause and run `make update` again.

`make install` stops if `make update` fails.

### Initialization

| Command | What it does |
|---|---|
| `make init` | Installs what is missing and places config files. Safe to run again at any time. |
| `make upgrade` | Upgrades installed Homebrew packages and mise tools; see [Upgrade](#upgrade). |
| `make macos-defaults` | Writes macOS system settings, then restarts Finder, Dock and the menu bar (macOS only). |
| `make login-shell` | Changes the login shell to zsh with `chsh`; uses `sudo` only to add zsh to `/etc/shells`. |
| `make zinit-lock` | Moves the pinned commits of zinit and its plugins (`.zsh/zinit.lock`) to upstream HEAD, without committing; see [zinit の固定](docs/troubleshooting.md#zinit-の固定). |

On macOS and Linux, whatever the state of the machine, the scripts run by `make init`:

- do not ask for input, and do not update packages or tools that are already installed;
- do not quit apps, and do not change the login shell or macOS system settings;
- do not create or change files in this repo;
- do not overwrite existing config files, even if their contents differ.

If nothing is missing, `make init` also does not ask for administrator rights, does not
download anything, and does not reload AeroSpace or SketchyBar. If a script other than
`10_brew.sh` (macOS) or `10_install.sh` (Linux) fails, the rest still run; the failed ones are listed at the end and the
exit status is non-zero.

`make init FORCE=1` overwrites AeroSpace and SketchyBar files that differ from the repo,
after copying each one to `<file>.bak.<timestamp>`. Symlinks are never followed or
replaced, even with `FORCE=1`.

Not covered by these guarantees:

- zinit and its plugins, if already installed, are switched to the commits in `.zsh/zinit.lock`.
  This uses the network only when a pinned commit is not available locally.
- Homebrew, Cask installers and the Mac App Store may ask for a password or sign-in
  while installing something that is missing, and may update its dependencies.
- `node = "lts"` in the mise config installs a new major version once a new LTS is out.
- Homebrew, mise and npm may use the network to check what is installed, and maintain
  their own caches.
- On Linux, `make init` still writes GNOME settings each time, if `gsettings` is available.

On Linux:

- `sudo` is used only when a package is missing. Only the missing packages are installed.
- mosh, git-lfs and shellcheck are optional: if the distribution does not provide one, it
  is skipped with a warning and without `sudo`.
- If the package database cannot be read, `make init` stops before using `sudo`.
- The mise installer is run only after its GPG signature is verified, and the GitHub CLI apt
  key is installed only after its fingerprints are checked. `gnupg` (`gnupg2` on Fedora) is
  installed for this if it is missing. If a check fails, see
  [取得元の検証に失敗したとき](docs/troubleshooting.md#取得元の検証に失敗したとき).
- On Arch, the package lists are not refreshed (`pacman -Sy` would lead to a partial
  upgrade). If an install fails, run `sudo pacman -Syu` yourself and try again.
- On Fedora, `gcc`, `gcc-c++` and `make` are installed instead of the whole
  "Development Tools" group.
- The login shell is not changed. To use zsh, run `make login-shell` once.

`zsh-completions` is no longer in the Brewfile, because zinit loads its own pinned copy; an already
installed one is not removed, and you can run `brew uninstall zsh-completions` yourself if you do not need it.

Older versions of `make init` left two things behind. Neither is cleaned up automatically.

- Brewfile backups in the repo. To list and delete them:

  ```bash
  ls ~/.dotfiles/etc/init/osx/Brewfile.backup.*
  rm ~/.dotfiles/etc/init/osx/Brewfile.backup.*
  ```

- `LSQuarantine` set to `false`, which was meant to turn off the confirmation shown when
  a downloaded file is first opened. To go back to the default (optional):

  ```bash
  defaults delete com.apple.LaunchServices LSQuarantine
  ```

  How far this setting still takes effect on current macOS has not been verified. It is
  not the switch that turns Gatekeeper as a whole on or off.

### Upgrade

`make upgrade` upgrades what is already installed. `make init` and `make install` never
do this. Run `make doctor` before and after it, so that you can tell what the upgrade
changed:

```bash
make doctor
make upgrade
make doctor
```

- On macOS it runs `brew update`, `brew cleanup`, `brew upgrade`, `brew cleanup` again, then
  `mise upgrade`. The cleanups remove old versions and stale cache: the first makes room for
  the upgrade, and the second runs even if `brew upgrade` fails.
- If `brew upgrade` fails because the disk is full, run `brew cleanup --prune=all` yourself to
  remove the whole Homebrew cache, then run `make upgrade` again.
- On Linux it runs only `mise upgrade`. It does not upgrade OS packages; it prints the
  command to run (such as `sudo apt-get update && sudo apt-get upgrade`).
- Apart from the cleanups around `brew upgrade`, it stops at the first step that fails. If mise
  is not installed, that step is skipped.
- If Homebrew's zsh was upgraded, it ends by asking you to reopen your terminals (and to
  restart the tmux server). Shells opened before the upgrade may otherwise report
  `function definition file not found`. If you call `brew shellenv` in your own
  `~/.zprofile`, see [Homebrew and `~/.zprofile`](#homebrew-and-zprofile).
- The script itself never uses `sudo` and never asks for input, but Homebrew may ask for
  a password while upgrading some casks.

#### Homebrew and ~/.zprofile

`brew shellenv` exports `FPATH`, so programs started from that shell keep looking for zsh
functions in the version that was current then, even after an upgrade removes it.
`.zsh/00_base.zsh` undoes the export for interactive shells when Homebrew is in
`/opt/homebrew`. Non-interactive login shells (`zsh -lc`) read `~/.zprofile` but not
`~/.zshrc`, so they are not covered. This repo does not manage `~/.zprofile`; if yours calls
`brew shellenv`, keep a single call and add the second line yourself:

```zsh
eval "$(/opt/homebrew/bin/brew shellenv)"
typeset +x FPATH
```

On an Intel Mac, where Homebrew is in `/usr/local`, `.zsh/00_base.zsh` does not run
`brew shellenv`, so interactive shells need the second line in `~/.zprofile` too.

To check, open a new terminal and run the following. It should print nothing:

```bash
zsh -lc 'env | grep "^FPATH="'
```

### Deploy / uninstall

- `make deploy` symlinks the files listed in `DOTFILES` (see the `Makefile`), plus
  the Claude Code and Neovim config, into `$HOME`. Anything else in the repo root,
  such as an untracked `.env`, is never linked. If a real (non-symlink) file or
  directory already exists at a target path, it is moved to
  `<path>.bak.<timestamp>` before linking — nothing is overwritten. If a file to
  link is missing from the repo, its target path is left alone, the rest are still
  linked, and `make deploy` fails at the end.
- If `make deploy` fails with `リンク元が、配置先かその中を指しています`, a file in the repo is
  a symlink to its own target path (or into it), for example `.tmux.conf` -> `~/.tmux.conf`.
  Linking would break it, so neither was changed, whether the target is a real file, a
  directory or a symlink. Put the repo's file back, then deploy again:

  ```bash
  git checkout -- .tmux.conf
  make deploy
  ```

  Your own file is then moved to `~/.tmux.conf.bak.<timestamp>` (a symlink is replaced, and
  the file it points to is left alone). To keep its content in the repo instead, run
  `cp ~/.tmux.conf .tmux.conf` between the two commands. If the repo itself sits inside a
  target path (such as `~/.zsh/`), `git checkout` does not help: move the repo out of it.
- Older versions did not check this and left two symlinks pointing at each other: reading
  `~/.tmux.conf` gives `Too many levels of symbolic links`, and `make deploy` now fails with
  `リンク元がありません`. The two commands above fix that too. The original content is in
  `~/.tmux.conf.bak.<timestamp>`; to use it, copy it over `.tmux.conf` in the repo.
  If the target was a symlink, there is no `.bak`, but the file it pointed to is unchanged.
  If you staged or committed the symlink, `git checkout --` brings the symlink back; use
  `git checkout <commit> -- .tmux.conf` with a commit from before the change.
- `make clean` removes only symlinks that point into this repo; real files,
  backups and links owned by anything else are left alone. If a directory on the way
  to a link cannot be searched (no `x` permission), or a symlink on the way cannot be
  followed (such as a loop), it reports the link, removes the rest and fails, so
  `make uninstall` stops before deleting the repo.
- `make uninstall` runs `make clean` and then deletes the repo itself. It refuses
  to start, changing nothing, if `~/.claude` points into the repo or is broken, if
  `$HOME` cannot be searched, or if the repo's `.claude/` is not empty. Exception: with `make -i` (ignore errors)
  the `make clean` step still runs, so links such as `~/.zshrc` are removed; the
  repo, the Claude Code state and the `~/.claude` link are kept, and `make deploy`
  restores the links.
- Every target refuses to run, changing nothing, unless the repo path and `$HOME` are
  absolute paths without single or double quotes, backquotes, `$`, backslashes, tabs
  or newlines. Spaces and non-ASCII characters are fine. The check sees the values
  `make` hands to the `Makefile`; it cannot undo changes `make` already made while
  parsing `MAKEFLAGS` or command-line `:=` assignments.
- If a link cannot be created or removed, `deploy` and `clean` still process the rest
  and then fail (non-zero exit status).
- If `~/.claude` points into the repo or is broken, `deploy` and `clean` print a
  warning and leave the Claude Code links alone. See
  [`~/.claude` の移行](docs/migration-claude-dir.md).
- Claude Code hook scripts (`CLAUDE_HOOKS` in the `Makefile`) are linked one by one into
  `~/.claude/hooks/`, so your own files there are kept. If `~/.claude/hooks` is
  itself a symlink (or not a directory), `deploy` and `clean` print a warning and
  skip only the hook scripts; everything else is still handled.

### Tests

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

### Doctor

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

### zsh の起動時間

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
  [docs/design/04-startup.md](docs/design/04-startup.md) にある。

## Claude Code config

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

[docs/claude-settings.md](docs/claude-settings.md)（日本語）explains what the permission rules,
the sandbox and the hooks each protect, which operations ask for confirmation, and what
remains risky.

The `gen-image` / `review-image` skills resolve their API keys at run time from
1Password references in `claude/ai.env` (no secrets in the repo):

```bash
op signin                       # once per session
# you run (Claude shows the full command): ! op run --env-file="$HOME/.claude/ai.env" -- python3 -I ...
```

Run the command yourself, with `!` in front in the Claude Code prompt or without it in a
regular terminal. With the sandbox enabled, `op` could not read its own config when Claude
ran it, so it failed.

## 困ったとき

- [docs/troubleshooting.md](docs/troubleshooting.md)：取得元の検証に失敗したとき、`fzf-tmux` が無いとき、zinit の固定に関する警告が出たとき、統合テストが時計のずれで止まったときの手順
- [docs/migration-claude-dir.md](docs/migration-claude-dir.md)：`~/.claude` がリポジトリの中へのリンクになっている古い状態の機械で、1 度だけ行う移行の手順

## Credits

Acknowledgments; I established this dotfiles referring to the following user's repositories. Thanks.
* [@b4b4r07's dotfiles](https://github.com/b4b4r07/dotfiles)
* [@nicknisi's dotfile](https://github.com/nicknisi/dotfiles)
