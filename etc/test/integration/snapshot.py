#!/usr/bin/env python3
"""状態の一覧を作り、2 つの一覧を比べる（標準ライブラリだけを使う）。

設計: docs/design/03c-integration-tests.md 3.5、3.6 節

  snapshot.py create --home DIR --repo DIR --file PATH... --output FILE
  snapshot.py compare [--exclude FILE] [--only repo] A B
  snapshot.py lock-diff --original DIR --current DIR [--limit N] A B

終了コード: 0 = 成功、差が無い / 1 = 差がある / 2 = 作れない、比べられない

一覧を最後まで作れなかったときは、ファイルを残さない。
compare は、パスと変わった項目だけを出し、ファイルの内容は出さない。
lock-diff は、A と B で nvim/lazy-lock.json の内容が変わっていれば、実行の前の写し（--original）と
いまの内容（--current）を JSON として比べ、変わったプラグインの名前と commit だけを出す。
ほかのファイルの内容は、どこにあるものも出さない。
"""

import argparse
import hashlib
import json
import os
import re
import stat
import subprocess
import sys

FORMAT = "dotfiles-integration-snapshot/1"

# 丸ごとは除けないもの。設定や導入物があるため、除くと冪等性の不具合を見逃す
PROTECTED = (
    ".config",
    ".local",
    ".local/share",
    ".local/share/mise",
    ".local/share/mise/installs",
    ".local/bin",
    ".zsh",
    ".dotfiles",
    ".claude",
)

# 内容の一部（プラグインの名前と commit）を出してよい、ただ 1 つのファイル
LOCK = "nvim/lazy-lock.json"
LOCK_BYTES = 256 * 1024  # 読む大きさの上限
PLUGIN_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,99}")
COMMIT = re.compile(r"[0-9a-f]{40}")

TYPES = (
    (stat.S_ISDIR, "dir"),
    (stat.S_ISREG, "file"),
    (stat.S_ISLNK, "link"),
    (stat.S_ISFIFO, "fifo"),
    (stat.S_ISSOCK, "socket"),
    (stat.S_ISCHR, "char"),
    (stat.S_ISBLK, "block"),
)

# 差として表示する項目の名前。並びは表示の順
FIELDS = (
    ("mode", "権限"),
    ("uid", "UID"),
    ("gid", "GID"),
    ("target", "リンク先"),
    ("size", "大きさ"),
    ("sha256", "内容"),
    ("version", "版"),
    ("status", "状態"),
)


class SnapshotError(Exception):
    """一覧を作れない、または比べられない"""


def printable(text):
    """1 行で表示できる形にする。改行などの制御文字と、UTF-8 でないバイトは \\ で書く"""
    out = []
    for char in text:
        if char.isprintable():
            out.append(char)
        elif "\udc80" <= char <= "\udcff":
            out.append("\\x%02x" % (ord(char) - 0xDC00))
        else:
            out.append(char.encode("unicode_escape", "backslashreplace").decode("ascii"))
    return "".join(out)


# --- 作成 -------------------------------------------------------------------------


def hash_file(path, expected):
    """通常のファイルの大きさと SHA-256。読むあいだに別のものに替わったら失敗にする"""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC
    digest = hashlib.sha256()
    size = 0
    with os.fdopen(os.open(path, flags), "rb") as handle:
        info = os.fstat(handle.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_ino != expected.st_ino:
            raise OSError("読むあいだに、別のものに替わりました")
        while True:
            block = handle.read(1 << 20)
            if not block:
                break
            size += len(block)
            digest.update(block)
    if size != expected.st_size:
        raise OSError("読むあいだに、大きさが変わりました")
    return size, digest.hexdigest()


def describe(path):
    """1 件の記録。リンクはたどらず、FIFO、ソケット、デバイスは開かない"""
    info = os.lstat(path)
    for test, kind in TYPES:
        if test(info.st_mode):
            break
    else:
        raise OSError("種類が分かりません")
    record = {
        "type": kind,
        "mode": "%04o" % stat.S_IMODE(info.st_mode),
        "uid": info.st_uid,
        "gid": info.st_gid,
    }
    if kind == "link":
        record["target"] = os.readlink(path)
    elif kind == "file":
        record["size"], record["sha256"] = hash_file(path, info)
    return record


def walk(root, skip, label):
    """root と、その中のすべての記録。skip（root の中の 1 つの場所）には入らない"""
    records = {}
    pending = ["."]
    while pending:
        rel = pending.pop()
        path = root if rel == "." else os.path.join(root, rel)
        shown = label if rel == "." else label + "/" + rel
        try:
            record = describe(path)
            children = []
            if record["type"] == "dir":
                with os.scandir(path) as entries:
                    children = [entry.name for entry in entries]
        except OSError as error:
            raise SnapshotError(
                "読めません: %s（%s）" % (printable(shown), error.strerror or error)
            ) from error
        records[rel] = record
        for name in children:
            child = name if rel == "." else rel + "/" + name
            if child != skip:
                pending.append(child)
    return records


def packages():
    """dpkg-query による、名前、版、状態の一覧"""
    command = [
        "dpkg-query",
        "-W",
        "-f",
        "${Package}:${Architecture}\\t${Version}\\t${Status}\\n",
    ]
    try:
        result = subprocess.run(
            command,
            stdout=subprocess.PIPE,
            stdin=subprocess.DEVNULL,
            env=dict(os.environ, LC_ALL="C"),
            check=False,
        )
    except OSError as error:
        raise SnapshotError("dpkg-query を実行できません（%s）" % error.strerror) from error
    if result.returncode != 0:
        raise SnapshotError("dpkg-query が失敗しました（終了コード %d）" % result.returncode)
    records = {}
    for line in result.stdout.decode("utf-8", "surrogateescape").splitlines():
        fields = line.split("\t")
        if len(fields) != 3 or not all(fields):
            raise SnapshotError("dpkg-query の出力を読めません: " + printable(line))
        if fields[0] in records:
            raise SnapshotError("dpkg-query の出力に、同じ名前が 2 度あります: " + printable(line))
        records[fields[0]] = {"type": "package", "version": fields[1], "status": fields[2]}
    if not records:
        raise SnapshotError("dpkg-query の出力が空です")
    return records


def outside_file(path):
    """HOME の外の 1 つのファイル。無いことも記録する"""
    try:
        return describe(path)
    except FileNotFoundError:
        return {"type": "absent"}
    except OSError as error:
        raise SnapshotError(
            "読めません: %s（%s）" % (printable(path), error.strerror or error)
        ) from error


def real_directory(path):
    if not stat.S_ISDIR(os.lstat(path).st_mode):
        raise SnapshotError("ディレクトリではありません: " + printable(path))
    return os.path.realpath(path)


def create(options):
    output = os.path.join(
        os.path.realpath(os.path.dirname(options.output) or "."), os.path.basename(options.output)
    )
    if output.startswith(os.path.realpath(options.home) + os.sep):
        raise SnapshotError("一覧を HOME の中には保存しません")
    # 失敗したときに、前の一覧を新しいものと取り違えないよう、先に消す
    if os.path.lexists(output):
        os.unlink(output)
    home = real_directory(options.home)
    repo = real_directory(options.repo)
    if not repo.startswith(home + os.sep):
        raise SnapshotError("リポジトリが HOME の中にありません")

    repo_path = os.path.relpath(repo, home)
    data = {
        "format": FORMAT,
        "repo_path": repo_path,
        "home": walk(home, repo_path, "~"),
        "repo": walk(repo, None, "~/" + repo_path),
        "files": {path: outside_file(path) for path in options.file},
        "packages": packages(),
    }
    check_sections(data, options.output)

    temporary = output + ".tmp"
    try:
        with open(temporary, "w", encoding="ascii") as handle:
            json.dump(data, handle)
        os.replace(temporary, output)
    except BaseException:
        if os.path.lexists(temporary):
            os.unlink(temporary)
        raise
    print(
        "一覧を作りました: HOME %d 件、リポジトリ %d 件、パッケージ %d 件"
        % (len(data["home"]), len(data["repo"]), len(data["packages"]))
    )
    return 0


# --- 比較 -------------------------------------------------------------------------


def check_sections(data, name):
    """部分が欠けた一覧と、中身の無い一覧を使わない"""
    if not isinstance(data, dict) or data.get("format") != FORMAT:
        raise SnapshotError("状態の一覧ではありません: " + printable(name))
    for section in ("home", "repo", "files", "packages"):
        records = data.get(section)
        if not isinstance(records, dict) or not set(records) - {"."}:
            raise SnapshotError("一覧の %s が空です: %s" % (section, printable(name)))


def load(path):
    try:
        with open(path, encoding="ascii") as handle:
            data = json.load(handle)
    except OSError as error:
        raise SnapshotError("一覧を読めません: %s（%s）" % (printable(path), error.strerror)) from error
    except ValueError as error:
        raise SnapshotError("一覧が壊れています: " + printable(path)) from error
    check_sections(data, path)
    return data


def load_exclusions(path):
    """除くものの一覧。「# 理由」の行と、その直後の 1 件の組だけを受け付ける"""
    try:
        with open(path, encoding="utf-8", newline="\n") as handle:
            text = handle.read()
    except (OSError, ValueError) as error:
        raise SnapshotError("除くものの一覧を読めません: %s（%s）" % (printable(path), error)) from error
    entries = []
    reason = ""
    lines = text.split("\n")
    if lines[-1] == "":
        lines.pop()
    for number, line in enumerate(lines, 1):

        def reject(message):
            raise SnapshotError("%s:%d: %s" % (printable(path), number, message))

        if line.startswith("#"):
            reason = reason or line[1:].strip()
            continue
        if not line:
            reject("空の行は書けません")
        if line != line.strip() or not line.isprintable():
            reject("前後の空白と、制御文字は書けません")
        if "*" in line:
            reject("* は使えません")
        if line.startswith(("/", "~")):
            reject("HOME からの相対パスで書いてください")
        if any(part in ("", ".", "..") for part in line.split("/")):
            reject("パスの途中に、空、. 、.. は書けません（終わりの / も不要です）")
        if line in PROTECTED:
            reject("丸ごとは除けません: " + line)
        if line.startswith(".dotfiles/"):
            reject("リポジトリの中は除けません: " + line)
        if line in entries:
            reject("同じ行があります: " + line)
        if not reason:
            reject("直前の行に、# に続けて理由を書いてください")
        entries.append(line)
        reason = ""
    return entries


def is_excluded(path, entries):
    return any(path == entry or path.startswith(entry + "/") for entry in entries)


def changed_fields(old, new):
    if old["type"] != new["type"]:
        return "種類 %s -> %s" % (old["type"], new["type"])
    parts = []
    for key, label in FIELDS:
        if old.get(key) == new.get(key):
            continue
        if key == "sha256":
            parts.append(label)
        else:
            parts.append(
                "%s %s -> %s" % (label, printable(str(old.get(key))), printable(str(new.get(key))))
            )
    return "、".join(parts)


def differences(old, new, show):
    """(件数, 表示する行) を返す。増減したディレクトリの中身は、1 行にまとめる"""
    count = {"追加": 0, "削除": 0, "変更": 0}
    lines = []
    for path in sorted(set(old) | set(new), key=os.fsencode):
        if path in old and path in new:
            if old[path] != new[path]:
                count["変更"] += 1
                lines.append("変更 %s: %s" % (show(path), changed_fields(old[path], new[path])))
            continue
        kind, here, there = ("追加", new, old) if path in new else ("削除", old, new)
        count[kind] += 1
        parent = os.path.dirname(path)
        if parent in here and parent not in there:
            continue
        inside = sum(1 for other in here if other.startswith(path + "/") and other not in there)
        detail = here[path]["type"] + ("、中に %d 件" % inside if inside else "")
        lines.append("%s %s（%s）" % (kind, show(path), detail))
    return count, lines


def compare(options):
    entries = load_exclusions(options.exclude) if options.exclude else []
    old, new = load(options.old), load(options.new)
    if old.get("repo_path") != new.get("repo_path"):
        raise SnapshotError("2 つの一覧の、リポジトリの場所が違います")

    def under(top):
        return lambda path: top if path == "." else top + "/" + printable(path)

    sections = {
        "repo": under("リポジトリ"),
        "home": under("~"),
        "files": printable,
        "packages": lambda name: "パッケージ " + printable(name),
    }
    total = {"追加": 0, "削除": 0, "変更": 0}
    lines = []
    compared = excluded = 0
    for section, show in sections.items():
        if options.only and section != options.only:
            continue
        before, after = old[section], new[section]
        if section == "home" and entries:
            kept = [{p: r for p, r in s.items() if not is_excluded(p, entries)} for s in (before, after)]
            excluded += sum(1 for p in set(before) | set(after)
                            if is_excluded(p, entries) and before.get(p) != after.get(p))
            before, after = kept
        compared += len(set(before) | set(after))
        count, found = differences(before, after, show)
        for kind, number in count.items():
            total[kind] += number
        lines += found

    if lines:
        print("差: %d 件（%s）" % (
            sum(total.values()), "、".join("%s %d" % item for item in total.items())))
        for line in lines:
            print(line)
    else:
        print("差はありません（%d 件を比べました）" % compared)
    if excluded:
        print("exclude.txt によって除いた差: %d 件" % excluded)
    return 1 if lines else 0


def open_inside(top, path):
    """top の中の path を開く。途中のディレクトリも含めて、リンクをたどらない"""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC
    *parents, name = path.split("/")
    here = os.open(top, flags | os.O_DIRECTORY)
    try:
        for parent in parents:
            inner = os.open(parent, flags | os.O_DIRECTORY, dir_fd=here)
            os.close(here)
            here = inner
        return os.open(name, flags, dir_fd=here)
    finally:
        os.close(here)


def read_lock(top, expected):
    """top の中の LOCK を読み、{名前: 記録} を返す。expected は、一覧にある SHA-256。

    別のファイルの内容を読んで出すことが無いよう、リンク、ハードリンク、一覧と違う内容は使わない
    """
    try:
        with os.fdopen(open_inside(top, LOCK), "rb") as handle:
            info = os.fstat(handle.fileno())
            if not stat.S_ISREG(info.st_mode):
                raise ValueError("通常のファイルではありません")
            if info.st_nlink != 1:
                raise ValueError("ほかの名前のハードリンクがあります")
            data = handle.read(LOCK_BYTES + 1)
    except OSError as error:
        raise ValueError("読めません（%s）" % error.strerror) from error
    if len(data) > LOCK_BYTES:
        raise ValueError("大きいため、読みません")
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError("状態の一覧を作ったときの内容と一致しません")
    try:
        plugins = json.loads(data.decode("utf-8"))
    except (ValueError, RecursionError):
        plugins = None
    if not isinstance(plugins, dict) or not all(
        PLUGIN_NAME.fullmatch(name)
        and isinstance(record, dict)
        and isinstance(record.get("commit"), str)
        and COMMIT.fullmatch(record["commit"])
        for name, record in plugins.items()
    ):
        # 理由に内容を含めない
        raise ValueError("プラグインの名前と commit の一覧として読めません")
    return plugins


def lock_changes(before, after):
    lines = []
    for name in sorted(set(before) | set(after)):
        old, new = before.get(name), after.get(name)
        if old == new:
            continue
        commits = [record["commit"] if record else "なし" for record in (old, new)]
        if commits[0] != commits[1]:
            lines.append("%s: %s -> %s" % (name, commits[0], commits[1]))
        else:
            lines.append("%s: commit のほかの項目が変わりました" % name)
    return lines


def lock_diff(options):
    real_directory(options.original)
    old, new = (load(path)["repo"].get(LOCK, {}).get("sha256") for path in (options.old, options.new))
    if old is None or new is None or old == new:
        return 0
    try:
        lines = lock_changes(read_lock(options.original, old), read_lock(options.current, new))
    except ValueError as error:
        lines = ["%s の違いを出しません: %s" % (LOCK, error)]
    for line in lines[: options.limit]:
        print(line)
    if len(lines) > options.limit:
        print("（残りの %d 行は省略）" % (len(lines) - options.limit))
    return 0


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    parser = argparse.ArgumentParser(description="状態の一覧を作り、2 つの一覧を比べる")
    commands = parser.add_subparsers(dest="command", required=True)
    command = commands.add_parser("create")
    command.add_argument("--home", required=True)
    command.add_argument("--repo", required=True)
    command.add_argument("--file", action="append", required=True)
    command.add_argument("--output", required=True)
    command.set_defaults(run=create)
    command = commands.add_parser("compare")
    command.add_argument("--exclude")
    command.add_argument("--only", choices=["repo"])
    command.add_argument("old")
    command.add_argument("new")
    command.set_defaults(run=compare)
    command = commands.add_parser("lock-diff")
    command.add_argument("--original", required=True)
    command.add_argument("--current", required=True)
    command.add_argument("--limit", type=int, default=200)
    command.add_argument("old")
    command.add_argument("new")
    command.set_defaults(run=lock_diff)
    options = parser.parse_args()
    try:
        return options.run(options)
    except (SnapshotError, OSError) as error:
        print("error: %s" % error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
