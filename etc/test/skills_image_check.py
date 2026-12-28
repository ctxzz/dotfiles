#!/usr/bin/env python3
"""Network-free smoke tests for the image skills.

Loads gen_image.py / describe_image.py by path (their dirs contain a hyphen so
they are not importable as packages), stubs out the HTTP layer (`_post`), and
checks response parsing, the missing-key guard, backend auto-selection, and
which files the scripts read and write. Everything happens in temporary directories.
Exits non-zero if any check fails.
"""
import base64
import contextlib
import errno
import importlib.util
import inspect
import io
import os
import signal
import stat
import subprocess
import sys
import tempfile

ROOT = os.environ["DOTPATH"]
PNG = base64.b64encode(b"\x89PNG\r\n\x1a\nFAKE").decode()
fails = []


def load(path, name):
  spec = importlib.util.spec_from_file_location(name, path)
  mod = importlib.util.module_from_spec(spec)
  spec.loader.exec_module(mod)
  return mod


def check(name, cond):
  print(("ok   " if cond else "FAIL ") + name)
  if not cond:
    fails.append(name)


def clear_keys():
  for k in ("GEMINI_API_KEY", "OPENROUTER_API_KEY",
            "GEN_IMAGE_BACKEND", "IMAGE_LLM_BACKEND"):
    os.environ.pop(k, None)


gi = load(f"{ROOT}/claude/skills/gen-image/gen_image.py", "gen_image")
di = load(f"{ROOT}/claude/skills/review-image/describe_image.py", "describe_image")

# --- gen_image: response parsing saves decoded bytes ---
clear_keys()
os.environ["GEMINI_API_KEY"] = "x"
gi._post = lambda *a, **k: {
  "candidates": [{"content": {"parts": [{"inlineData": {"data": PNG}}]}}]}
with tempfile.TemporaryDirectory() as d:
  out = f"{d}/o.png"
  target = gi._check_out(out, False)
  gi.gen_gemini("prompt", [], None, target)
  target.close()
  with open(out, "rb") as f:
    check("gen_image.gemini saves decoded image", f.read() == base64.b64decode(PNG))

gi._post = lambda *a, **k: {
  "choices": [{"message": {"images": [
    {"image_url": {"url": "data:image/png;base64," + PNG}}]}}]}
os.environ["OPENROUTER_API_KEY"] = "x"
with tempfile.TemporaryDirectory() as d:
  out = f"{d}/o.png"
  target = gi._check_out(out, False)
  gi.gen_openrouter("prompt", [], None, target)
  target.close()
  check("gen_image.openrouter saves image", os.path.exists(out))

# --- missing-key guard ---
clear_keys()
try:
  gi._need("GEMINI_API_KEY")
  check("gen_image._need exits on missing key", False)
except SystemExit:
  check("gen_image._need exits on missing key", True)

# --- backend auto-selection (no network: stub gen_* to sentinels) ---
clear_keys()
os.environ["OPENROUTER_API_KEY"] = "x"
gi.gen_gemini = lambda *a: "GEMINI"
gi.gen_openrouter = lambda *a: "OPENROUTER"
buf = io.StringIO()
with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(buf):
  sys.argv = ["gen_image.py", "prompt", "-o", f"{d}/x.png"]
  gi.main()
check("gen_image picks openrouter when only OR key set",
      buf.getvalue().strip() == "OPENROUTER")

clear_keys()
with tempfile.TemporaryDirectory() as d:
  sys.argv = ["gen_image.py", "prompt", "-o", f"{d}/x.png"]
  try:
    gi.main()
    reason = ""
  except SystemExit as e:
    reason = str(e.code)
check("gen_image exits when no key/backend, because of the key",
      reason.startswith("error: set GEMINI_API_KEY"))

# --- describe_image: text extraction for both backends ---
with tempfile.TemporaryDirectory() as d:
  img = f"{d}/in.png"
  with open(img, "wb") as f:
    f.write(base64.b64decode(PNG))
  clear_keys()
  os.environ["GEMINI_API_KEY"] = "x"
  di._post = lambda *a, **k: {
    "candidates": [{"content": {"parts": [{"text": "hello"}]}}]}
  check("describe_image.gemini returns text", di.gemini(di._read_b64(img)[:2], "p", None) == "hello")

  os.environ["OPENROUTER_API_KEY"] = "x"
  di._post = lambda *a, **k: {"choices": [{"message": {"content": "world"}}]}
  check("describe_image.openrouter returns text",
        di.openrouter(di._read_b64(img)[:2], "p", None) == "world")

# --- helpers for running main() ---
GEN = f"{ROOT}/claude/skills/gen-image/gen_image.py"
DESCRIBE = f"{ROOT}/claude/skills/review-image/describe_image.py"
OLD, NEW = b"old contents", base64.b64decode(PNG)


class Result:
  """Outcome of a run: exit reason (None on success), stdout, request bodies."""


leaks = []  # arguments of the runs that left a descriptor open


def open_fds():
  return len(os.listdir("/dev/fd"))


def fake_reply(url, image):
  if "generativelanguage" in url:
    return {"candidates": [{"content": {"parts": [
      {"text": "ok"}, {"inlineData": {"data": image}}]}}]}
  return {"choices": [{"message": {"content": "ok", "images": [
    {"image_url": {"url": f"data:image/png;base64,{image}"}}]}}]}


def run_main(script, args, during_post=None, patch=None, backend="gemini", image=PNG):
  """Run main() of a fresh copy of the script with _post stubbed out."""
  mod, res = load(script, "fresh"), Result()
  res.posts = []

  def post(url, headers, body):
    res.posts.append(body)
    if during_post:
      during_post()
    return fake_reply(url, image)

  def too_slow(*_):
    raise RuntimeError("blocked for too long")

  mod._post = post
  if patch:
    patch(mod)
  clear_keys()
  os.environ["GEMINI_API_KEY"] = os.environ["OPENROUTER_API_KEY"] = "x"
  argv, sys.argv = sys.argv, [script, *args, "--backend", backend]
  buf, err = io.StringIO(), io.StringIO()
  fds = open_fds()
  signal.signal(signal.SIGALRM, too_slow)
  signal.alarm(10)
  try:
    with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(err):
      mod.main()
    res.error = None
  except SystemExit as e:
    res.error = str(e.code)
  except Exception as e:  # a traceback is not a proper refusal
    res.error = f"unexpected {type(e).__name__}: {e}"
  finally:
    signal.alarm(0)
    sys.argv = argv
    clear_keys()
  res.out, res.err = buf.getvalue(), err.getvalue()
  if open_fds() != fds:
    leaks.append(args)
  return res


def refused(res, path, posts=0):
  ok = (res.error is not None and res.error.startswith("error: ")
        and path in res.error and len(res.posts) == posts)
  if not ok:
    print(f"     got: {res.error!r}, {len(res.posts)} request(s)")
  return ok


def put(path, data):
  with open(path, "wb") as f:
    f.write(data)


def get(path):
  """Contents of the file, or None if there is none."""
  try:
    with open(path, "rb") as f:
      return f.read()
  except FileNotFoundError:
    return None


def tree(d):
  """Every entry below d with its type, link target and contents."""
  found = {}
  for base, dirs, files in os.walk(d):
    for name in dirs + files:
      p = os.path.join(base, name)
      mode = os.lstat(p).st_mode
      found[os.path.relpath(p, d)] = (
        stat.S_IFMT(mode),
        os.readlink(p) if stat.S_ISLNK(mode) else get(p) if stat.S_ISREG(mode) else None)
  return found


def make_fifo(path):
  try:
    os.mkfifo(path)
    return True
  except (AttributeError, OSError) as e:
    print(f"skip FIFO checks: cannot create one here ({e})")
    return False


def command(script, *args):
  """Run the script the way SKILL.md does, but without any API key."""
  env = {k: v for k, v in os.environ.items() if k == "PATH"}
  with tempfile.TemporaryDirectory() as cwd:
    return subprocess.run([sys.executable, "-I", script, *args], env=env, timeout=60,
                          cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, universal_newlines=True)


# --- gen_image: where it writes ---
def out_case(kind, d):
  """Create the output path of one table row and return it (None: cannot)."""
  out = f"{d}/out.png"
  if kind == "file":
    put(out, OLD)
  elif kind == "link":
    put(f"{d}/target", OLD)
    os.symlink("target", out)
  elif kind == "broken link":
    os.symlink("nowhere", out)
  elif kind == "directory":
    os.mkdir(out)
  elif kind == "FIFO":
    return out if make_fifo(out) else None
  elif kind == "missing parent":
    return f"{d}/none/out.png"
  elif kind == "parent is a file":
    put(f"{d}/plain", OLD)
    return f"{d}/plain/out.png"
  elif kind == "trailing slash":
    return f"{d}/new/"
  return out


WRITES = {("nothing", False), ("nothing", True), ("file", True)}
for kind in ("nothing", "file", "link", "broken link", "directory", "FIFO",
             "missing parent", "parent is a file", "trailing slash"):
  for overwrite in (False, True):
    label = f"output: {kind}, {'with' if overwrite else 'without'} --overwrite"
    with tempfile.TemporaryDirectory() as d:
      out = out_case(kind, d)
      if out is None:
        continue
      before = tree(d)
      res = run_main(GEN, ["p", "-o", out] + ["--overwrite"] * overwrite)
      if (kind, overwrite) in WRITES:
        check(f"{label}: writes the image",
              res.error is None and res.out == out + "\n" and get(out) == NEW)
        check(f"{label}: leaves nothing else behind", list(tree(d)) == ["out.png"])
      else:
        check(f"{label}: refuses without calling the API", refused(res, out))
        check(f"{label}: changes nothing", tree(d) == before)
        check(f"{label}: mentions --overwrite only when it helps",
              ("--overwrite" in str(res.error)) == (kind == "file"))

with tempfile.TemporaryDirectory() as d:
  res = run_main(GEN, ["p", "-o", ""])
  check("output: an empty path is refused without calling the API", refused(res, ""))
  os.mkdir(f"{d}/locked")
  os.chmod(f"{d}/locked", 0o500)
  if os.access(f"{d}/locked", os.W_OK):
    print("skip read-only directory check: this user can write there anyway")
  else:
    res = run_main(GEN, ["p", "-o", f"{d}/locked/out.png"])
    check("output: a read-only directory is refused without calling the API",
          refused(res, f"{d}/locked/out.png"))
  os.chmod(f"{d}/locked", 0o700)

  # the default output name goes through the same check
  put(f"{d}/generated.png", OLD)
  cwd = os.getcwd()
  os.chdir(d)
  try:
    res = run_main(GEN, ["p"])
  finally:
    os.chdir(cwd)
  check("output: the default name is checked too",
        refused(res, "generated.png") and get(f"{d}/generated.png") == OLD)

# permissions: like open() for a new file, unchanged for a replaced one
with tempfile.TemporaryDirectory() as d:
  umask = os.umask(0o027)
  run_main(GEN, ["p", "-o", f"{d}/new.png"])
  os.umask(umask)
  check("output: a new file follows the umask",
        stat.S_IMODE(os.stat(f"{d}/new.png").st_mode) == 0o640)
  put(f"{d}/old.png", OLD)
  os.chmod(f"{d}/old.png", 0o604)
  run_main(GEN, ["p", "-o", f"{d}/old.png", "--overwrite"])
  check("output: a replaced file keeps its permissions",
        stat.S_IMODE(os.stat(f"{d}/old.png").st_mode) == 0o604)

# Changes made between the check and the end of the save. They happen inside the
# stubbed _post (during the API call) or the patched _write, never in parallel.
def wrap_write(before=None, after=None, fail=False):
  """Patch _write: call before(), write (only partly when failing), call after()."""
  def patch(mod):
    real = mod._write

    def write(fd, data):
      if before:
        before()
      if fail:
        os.write(fd, data[:4])
      else:
        real(fd, data)
      if after:
        after()
      if fail:
        raise OSError(errno.ENOSPC, "disk full")

    mod._write = write
  return patch


def patch_os(**changes):
  """Patch the script's os module; everything not in changes is the real one."""
  def patch(mod):
    real = mod.os

    class Os:
      def __getattr__(self, name):
        return changes[name] if name in changes else getattr(real, name)

    mod.os = Os()
  return patch


def temp_files(d):
  return [p for p in tree(d) if os.path.basename(p).startswith(".gen_image-")]


THEIRS = b"written by someone else"

for overwrite in (False, True):
  suffix = " with --overwrite" if overwrite else ""
  for kind in ("file", "link", "broken link", "directory"):
    with tempfile.TemporaryDirectory() as d:
      seen = {}

      def appear():
        out_case(kind, d)
        seen.update(tree(d))

      res = run_main(GEN, ["p", "-o", f"{d}/out.png"] + ["--overwrite"] * overwrite,
                     during_post=appear)
      check(f"output: a {kind} that appears later is left alone{suffix}",
            refused(res, f"{d}/out.png", posts=1) and tree(d) == seen)

with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  put(f"{d}/target", THEIRS)

  def become_link():
    os.unlink(f"{d}/out.png")
    os.symlink("target", f"{d}/out.png")

  res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], during_post=become_link)
  check("output: a file that turns into a link is not replaced",
        refused(res, f"{d}/out.png", posts=1)
        and os.path.islink(f"{d}/out.png") and get(f"{d}/target") == THEIRS)

for when in ("during the API call", "while the temporary file is written"):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/out.png", OLD)
    put(f"{d}/other", THEIRS)

    def swap():
      os.replace(f"{d}/other", f"{d}/out.png")

    kw = ({"during_post": swap} if when == "during the API call"
          else {"patch": wrap_write(after=swap)})
    res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], **kw)
    check(f"output: a file swapped {when} is not replaced",
          refused(res, f"{d}/out.png", posts=1)
          and {k: v[1] for k, v in tree(d).items()} == {"out.png": THEIRS})

# deleting and creating often reuses the inode number; the file is still another one
def held_open(path):
  """Whether this process has the file open, which keeps its inode number taken."""
  st, held = os.stat(path), False
  for fd in os.listdir("/dev/fd"):
    with contextlib.suppress(OSError):
      held = held or os.path.samestat(os.fstat(int(fd)), st)
  return held


with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  held = []

  def recreate():
    held.append(held_open(f"{d}/out.png"))
    os.unlink(f"{d}/out.png")
    put(f"{d}/out.png", THEIRS)

  res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], during_post=recreate)
  check("output: a file deleted and created again is not replaced",
        refused(res, f"{d}/out.png", posts=1) and get(f"{d}/out.png") == THEIRS)
  check("output: the file to replace is kept open, so its number is not reused",
        held == [True])

# permissions changed after the check: neither undone nor carried over
for when in ("during the API call", "while the temporary file is written"):
  for old_mode, new_mode in ((0o644, 0o600), (0o600, 0o644)):
    with tempfile.TemporaryDirectory() as d:
      put(f"{d}/out.png", OLD)
      os.chmod(f"{d}/out.png", old_mode)

      def change_mode():
        os.chmod(f"{d}/out.png", new_mode)

      kw = ({"during_post": change_mode} if when == "during the API call"
            else {"patch": wrap_write(after=change_mode)})
      res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], **kw)
      check(f"output: {old_mode:04o} changed to {new_mode:04o} {when} stays, and stops it",
            refused(res, f"{d}/out.png", posts=1)
            and stat.S_IMODE(os.stat(f"{d}/out.png").st_mode) == new_mode
            and {k: v[1] for k, v in tree(d).items()} == {"out.png": OLD})

# a file that cannot be kept open could be swapped unnoticed: refused before the API call
def recreate_in(d):
  def recreate():
    os.unlink(f"{d}/out.png")
    put(f"{d}/out.png", THEIRS)
  return recreate


for mode in (0o000, 0o200):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/out.png", OLD)
    os.chmod(f"{d}/out.png", mode)
    if os.access(f"{d}/out.png", os.R_OK):
      print(f"skip output with mode {mode:04o}: this user can read it anyway")
      continue
    res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"],
                   during_post=recreate_in(d))
    check(f"output: a file with mode {mode:04o} is refused without calling the API",
          refused(res, f"{d}/out.png") and "cannot be read" in res.error)
    kept = stat.S_IMODE(os.stat(f"{d}/out.png").st_mode)
    os.chmod(f"{d}/out.png", 0o600)
    check(f"output: a file with mode {mode:04o} is left as it was",
          kept == mode and get(f"{d}/out.png") == OLD)


def unreadable_output(mod):
  """The same without real permissions, so that it is also checked as root."""
  real = mod.os

  def fake_open(path, flags, *args, **kw):
    if path == "out.png" and not flags & real.O_CREAT:
      raise PermissionError(errno.EACCES, "Permission denied")
    return real.open(path, flags, *args, **kw)

  patch_os(open=fake_open, supports_dir_fd=real.supports_dir_fd | {fake_open})(mod)


with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"],
                 during_post=recreate_in(d), patch=unreadable_output)
  check("output: a file that cannot be opened is refused without calling the API",
        refused(res, f"{d}/out.png") and "cannot be read" in res.error
        and get(f"{d}/out.png") == OLD)

with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"],
                 during_post=lambda: os.unlink(f"{d}/out.png"))
  check("output: a file that disappears is not created again",
        refused(res, f"{d}/out.png", posts=1) and tree(d) == {})

# the parent is a link to a directory, and is pointed elsewhere during the API call
for overwrite in (False, True):
  with tempfile.TemporaryDirectory() as d:
    for sub in ("first", "second"):
      os.mkdir(f"{d}/{sub}")
    if overwrite:
      put(f"{d}/first/out.png", OLD)
      put(f"{d}/second/out.png", THEIRS)
    os.symlink("first", f"{d}/dir")

    def repoint():
      os.unlink(f"{d}/dir")
      os.symlink("second", f"{d}/dir")

    res = run_main(GEN, ["p", "-o", f"{d}/dir/out.png"] + ["--overwrite"] * overwrite,
                   during_post=repoint)
    check("output: the directory that was checked is the one written to"
          f"{' with --overwrite' if overwrite else ''}",
          res.error is None and get(f"{d}/first/out.png") == NEW
          and {k: v[1] for k, v in tree(f"{d}/second").items()}
          == ({"out.png": THEIRS} if overwrite else {}))

# "..": the system resolves it after the link, not on the text of the path
with tempfile.TemporaryDirectory() as d:
  os.makedirs(f"{d}/real/sub")
  put(f"{d}/real/image.png", OLD)
  put(f"{d}/image.png", THEIRS)
  os.symlink("real/sub", f"{d}/via")
  temps = []
  res = run_main(GEN, ["p", "-o", f"{d}/via/../image.png", "--overwrite"],
                 patch=wrap_write(before=lambda: temps.extend(temp_files(d))))
  check("output: via/../image.png replaces the file the system resolves it to",
        res.error is None and get(f"{d}/real/image.png") == NEW
        and get(f"{d}/image.png") == THEIRS)
  check("output: the temporary file is next to that file, and is gone afterwards",
        [os.path.dirname(t) for t in temps] == ["real"] and temp_files(d) == [])

for name in (".", ".."):
  with tempfile.TemporaryDirectory() as d:
    os.mkdir(f"{d}/sub")
    res = run_main(GEN, ["p", "-o", f"{d}/sub/{name}"])
    check(f"output: the name {name} is refused as a name",
          refused(res, f"{d}/sub/{name}") and "no file name" in res.error)

# the name of the temporary file is taken over after the write
for how in ("link", "file"):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/out.png", OLD)
    os.chmod(f"{d}/out.png", 0o604)
    os.mkdir(f"{d}/elsewhere")
    put(f"{d}/elsewhere/victim", THEIRS)
    os.chmod(f"{d}/elsewhere/victim", 0o640)

    def take_over():
      for t in temp_files(d):
        os.unlink(f"{d}/{t}")
        if how == "link":
          os.symlink("elsewhere/victim", f"{d}/{t}")
        else:
          put(f"{d}/{t}", THEIRS)

    res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"],
                   patch=wrap_write(after=take_over))
    check(f"output: a temporary name taken over by a {how} is not moved into place",
          refused(res, f"{d}/out.png", posts=1)
          and not os.path.islink(f"{d}/out.png") and get(f"{d}/out.png") == OLD)
    check(f"output: a temporary name taken over by a {how} is not removed",
          len(temp_files(d)) == 1 and "not removing" in res.err)
    check(f"output: the victim of that {how} keeps its permissions and contents",
          get(f"{d}/elsewhere/victim") == THEIRS
          and stat.S_IMODE(os.stat(f"{d}/elsewhere/victim").st_mode) == 0o640)

# the new file is moved away while it is written, something else takes its name
with tempfile.TemporaryDirectory() as d:
  def move_away():
    os.rename(f"{d}/out.png", f"{d}/moved")
    put(f"{d}/out.png", THEIRS)

  res = run_main(GEN, ["p", "-o", f"{d}/out.png"],
                 patch=wrap_write(after=move_away, fail=True))
  check("output: cleaning up does not remove someone else's file",
        refused(res, f"{d}/out.png", posts=1) and "not removing" in res.err
        and get(f"{d}/out.png") == THEIRS)

# the same without a failure: the path would not show the generated image
for how in ("link", "file", "nothing"):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/victim", THEIRS)

    def move_and_take():
      os.rename(f"{d}/out.png", f"{d}/moved")
      if how == "link":
        os.symlink("victim", f"{d}/out.png")
      elif how == "file":
        put(f"{d}/out.png", THEIRS)

    res = run_main(GEN, ["p", "-o", f"{d}/out.png"], patch=wrap_write(before=move_and_take))
    check(f"output: a new file moved away, with {how} in its place, is not a success",
          refused(res, f"{d}/out.png", posts=1) and res.out == "")
    check(f"output: ... and {how} at that path is left as it was",
          get(f"{d}/victim") == THEIRS and "not removing" in res.err
          and os.path.islink(f"{d}/out.png") == (how == "link")
          and get(f"{d}/out.png") == (None if how == "nothing" else THEIRS))


# what the API returns: checked before the output is touched
BAD_BASE64 = {
  "characters that are not Base64": "!!!!",
  "Base64 with a stray character": PNG[:8] + "!" + PNG[8:],
  "Base64 that is cut off": PNG.rstrip("=")[:-2] + "A",
  "text that is not ASCII": "\u753b\u50cf",
  "an empty string": "",
  "only white space": " \n",
}
for backend in ("gemini", "openrouter"):
  for kind, image in BAD_BASE64.items():
    for overwrite in (False, True):
      with tempfile.TemporaryDirectory() as d:
        if overwrite:
          put(f"{d}/out.png", OLD)
        before = tree(d)
        res = run_main(GEN, ["p", "-o", f"{d}/out.png"] + ["--overwrite"] * overwrite,
                       backend=backend, image=image)
        check(f"response: {backend} returns {kind}: nothing is written"
              f"{' with --overwrite' if overwrite else ''}",
              refused(res, f"{d}/out.png", posts=1) and tree(d) == before
              and (not image.strip() or image not in res.error))
  with tempfile.TemporaryDirectory() as d:
    res = run_main(GEN, ["p", "-o", f"{d}/out.png"], backend=backend,
                   image=f" {PNG[:8]}\r\n{PNG[8:]}\n")
    check(f"response: {backend} returns Base64 with line breaks: it is saved",
          res.error is None and get(f"{d}/out.png") == NEW)
with tempfile.TemporaryDirectory() as d:
  res = run_main(GEN, ["p", "-o", f"{d}/out.png"], image=123)
  check("response: data that is not text is refused",
        refused(res, f"{d}/out.png", posts=1) and tree(d) == {})


# failures while writing
def failing_replace(*a, **k):
  raise OSError(errno.EIO, "replace failed")


for name, patch in (("os.replace", patch_os(replace=failing_replace)),
                    ("the write", wrap_write(fail=True))):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/out.png", OLD)
    before = tree(d)
    res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], patch=patch)
    check(f"output: the old file survives when {name} fails",
          refused(res, f"{d}/out.png", posts=1) and tree(d) == before)
with tempfile.TemporaryDirectory() as d:
  res = run_main(GEN, ["p", "-o", f"{d}/out.png"], patch=wrap_write(fail=True))
  check("output: no partial new file is left when the write fails",
        refused(res, f"{d}/out.png", posts=1) and tree(d) == {})

with tempfile.TemporaryDirectory() as d:
  res = run_main(GEN, ["p", "-o", f"{d}/out.png"], patch=patch_os(supports_dir_fd=set()))
  check("output: refuses to run where dir_fd is not supported",
        refused(res, f"{d}/out.png") and tree(d) == {})

# a taken temporary name is not reused, and is tried again only a few times
for free, label in ((True, "another name is tried"), (False, "it gives up")):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/out.png", OLD)
    put(f"{d}/.gen_image-taken", THEIRS)

    class Secrets:
      calls = 0

      def token_hex(self, *_):
        Secrets.calls += 1
        return "free" if free and Secrets.calls > 1 else "taken"

    def use_names(mod):
      mod.secrets = Secrets()

    res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], patch=use_names)
    want = NEW if free else OLD
    check(f"output: when the temporary name is taken, {label}",
          (res.error is None if free else refused(res, f"{d}/out.png", posts=1))
          and {k: v[1] for k, v in tree(d).items()}
          == {"out.png": want, ".gen_image-taken": THEIRS})


# every operation on the output goes through the descriptor of its directory
def record_os(log):
  def patch(mod):
    real, wrapped = mod.os, {}

    def wrap(name):
      def call(*args, **kw):
        log.append((name, args, kw))
        return getattr(real, name)(*args, **kw)
      return call

    for name in ("open", "stat", "lstat", "access", "chmod", "unlink", "remove",
                 "rename", "replace", "link", "symlink", "mkdir"):
      wrapped[name] = wrap(name)
    wrapped["supports_dir_fd"] = {
      wrapped.get(f.__name__, f) for f in real.supports_dir_fd}
    patch_os(**wrapped)(mod)
  return patch


for overwrite in (False, True):
  with tempfile.TemporaryDirectory() as d:
    if overwrite:
      put(f"{d}/out.png", OLD)
    log = []
    res = run_main(GEN, ["p", "-o", f"{d}/out.png"] + ["--overwrite"] * overwrite,
                   patch=record_os(log))
    paths = [(n, a, k) for n, a, k in log if any("/" in str(x) for x in a)]
    used = [(n, k) for n, a, k in log if (n, a, k) not in paths]
    print("     dir_fd operations: " + " ".join(n for n, _ in used))
    check("output: only the parent directory is opened by path"
          f"{' with --overwrite' if overwrite else ''}",
          res.error is None and [(n, a[0]) for n, a, _ in paths] == [("open", d)])
    check("output: every other operation uses its descriptor"
          f"{' with --overwrite' if overwrite else ''}",
          used and all({"dir_fd"} <= set(k) or {"src_dir_fd", "dst_dir_fd"} <= set(k)
                       for _, k in used))

# --- both scripts: which files they read ---
def ftyp(brand):
  return b"\0\0\0\x18ftyp" + brand + b"\0\0\0\0"


IMAGES = {
  "PNG": (b"\x89PNG\r\n\x1a\nx", "image/png"),
  "JPEG": (b"\xff\xd8\xff\xe0x", "image/jpeg"),
  "GIF87a": (b"GIF87ax", "image/gif"),
  "GIF89a": (b"GIF89ax", "image/gif"),
  "WebP": (b"RIFF\x10\0\0\0WEBPVP8 ", "image/webp"),
  "heic": (ftyp(b"heic"), "image/heic"),
  "heix": (ftyp(b"heix"), "image/heic"),
}

NOT_IMAGES = {
  "text": b"SECRET=value\n",
  "a truncated PNG signature": b"\x89PNG\r\n",
  "RIFF that is not WebP": b"RIFF\x10\0\0\0WAVEfmt ",
  "a video with an ftyp box": ftyp(b"isom"),
  # not only, or not certainly, a still HEVC image; the major brand decides
  **{f"HEIF with the major brand {b}": ftyp(b.encode()) + b"mif1heic"
     for b in ("mif1", "msf1", "hevc", "hevx", "heif", "avif", "HEIC")},
  "heic outside an ftyp box": b"\0\0\0\x18free" + b"heic",
  "an image signature after the first byte": b" \x89PNG\r\n\x1a\n",
}
SCRIPTS = {"gen_image": GEN, "describe_image": DESCRIBE}


# why each kind is refused, so that one check cannot stand in for another
REASONS = {
  "an empty file": "is empty",
  "a directory": "not a regular file",
  "a device": "not a regular file",
  "a FIFO": "not a regular file",
  "a broken link": "cannot read",
  "a missing file": "cannot read",
  "a file over the size limit": "larger than 20 MB",
}


def in_args(name, d, *inputs):
  if name == "describe_image":
    return list(inputs)
  return ["p", "-o", f"{d}/new-output.png"] + [x for i in inputs for x in ("-i", i)]


def sent(body):
  """The (mime, bytes) pairs in a request body of either backend."""
  if "contents" in body:
    parts = [p["inline_data"] for p in body["contents"][0]["parts"] if "inline_data" in p]
    return [(p["mime_type"], base64.b64decode(p["data"])) for p in parts]
  urls = [c["image_url"]["url"] for c in body["messages"][0]["content"] if "image_url" in c]
  return [(u[len("data:"):u.index(";")], base64.b64decode(u.split(",", 1)[1])) for u in urls]


def grow(path, size):
  put(path, IMAGES["PNG"][0])
  os.truncate(path, size)  # sparse: takes no real space


def device_stat(mod):
  """Make every opened file look like a device (creating a real one needs root)."""
  real = mod.os

  class Os:
    def __getattr__(self, attr):
      return getattr(real, attr)

    def fstat(self, fd):
      st = list(real.fstat(fd))
      st[stat.ST_MODE] = stat.S_IFCHR | 0o600
      return real.stat_result(st)

  mod.os = Os()


def record_reads(reads, claim=None):
  """Record the arguments of every read of an input; let fstat claim another size."""
  def patch(mod):
    real = mod.os

    class File:
      def __init__(self, f):
        self.f = f

      def __enter__(self):
        return self

      def __exit__(self, *_):
        self.f.close()

      def __getattr__(self, attr):
        return getattr(self.f, attr)

      def read(self, *args):
        reads.append(args)
        return self.f.read(*args)

    def fdopen(*args, **kw):
      return File(real.fdopen(*args, **kw))

    def read(fd, *args):
      reads.append(args)
      return real.read(fd, *args)

    def fstat(fd):
      st = list(real.fstat(fd))
      if claim is not None:
        st[stat.ST_SIZE] = claim
      return real.stat_result(st)

    patch_os(fdopen=fdopen, read=read, fstat=fstat)(mod)
  return patch


LIMIT = 20 * 1000 * 1000
for name, script in SCRIPTS.items():
  for backend in ("gemini", "openrouter"):
    with tempfile.TemporaryDirectory() as d:
      for kind, (data, mime) in IMAGES.items():
        path = f"{d}/{kind}.txt"  # the name must not matter
        put(path, data)
        res = run_main(script, in_args(name, d, path), backend=backend)
        check(f"{name} {backend}: sends {kind} as {mime} whatever the file name",
              res.error is None and [sent(b) for b in res.posts] == [[(mime, data)]])
        if os.path.exists(f"{d}/new-output.png"):
          os.unlink(f"{d}/new-output.png")

  with tempfile.TemporaryDirectory() as d:
    good = f"{d}/good.png"
    put(good, NEW)
    os.symlink("good.png", f"{d}/link")
    res = run_main(script, in_args(name, d, f"{d}/link"))
    check(f"{name}: follows a link to an image",
          res.error is None and sent(res.posts[0]) == [("image/png", NEW)])

  with tempfile.TemporaryDirectory() as d:
    bad = {}
    for kind, data in NOT_IMAGES.items():
      bad[kind] = f"{d}/{kind}.png"
      put(bad[kind], data)
    bad["an empty file"] = f"{d}/empty.png"
    put(bad["an empty file"], b"")
    bad["a directory"] = f"{d}/dir.png"
    os.mkdir(bad["a directory"])
    bad["a link to a file that is not an image"] = f"{d}/link.png"
    os.symlink("text.png", f"{d}/link.png")
    bad["a broken link"] = f"{d}/broken.png"
    os.symlink("nowhere", f"{d}/broken.png")
    bad["a missing file"] = f"{d}/missing.png"
    bad["a file over the size limit"] = f"{d}/big.png"
    grow(f"{d}/big.png", LIMIT + 1)
    bad["a device"] = f"{d}/device.png"
    put(bad["a device"], NEW)
    if make_fifo(f"{d}/fifo.png"):
      bad["a FIFO"] = f"{d}/fifo.png"
    for kind, path in bad.items():
      res = run_main(script, in_args(name, d, path),
                     patch=device_stat if kind == "a device" else None)
      check(f"{name}: refuses {kind} without calling the API",
            refused(res, path) and REASONS.get(kind, "is not a PNG") in res.error)
      if os.path.exists(f"{d}/new-output.png"):  # one failure must not cause the next
        os.unlink(f"{d}/new-output.png")
    r = command(script, *in_args(name, d, bad["text"]))
    check(f"command: {name} reports a bad input before the missing key",
          r.returncode != 0 and bad["text"] in r.stderr and "API_KEY" not in r.stderr
          and "SECRET" not in r.stderr and r.stdout == "")

  with tempfile.TemporaryDirectory() as d:
    grow(f"{d}/max.png", LIMIT)
    res = run_main(script, in_args(name, d, f"{d}/max.png"))
    check(f"{name}: accepts a file of exactly the size limit",
          res.error is None and len(sent(res.posts[0])[0][1]) == LIMIT)

    if os.path.exists(f"{d}/new-output.png"):
      os.unlink(f"{d}/new-output.png")
    grow(f"{d}/max.png", LIMIT + 1)
    reads = []
    res = run_main(script, in_args(name, d, f"{d}/max.png"), patch=record_reads(reads))
    check(f"{name}: does not read a file over the size limit at all",
          refused(res, f"{d}/max.png") and reads == [])
    # a file that grows after its size was checked
    res = run_main(script, in_args(name, d, f"{d}/max.png"),
                   patch=record_reads(reads, claim=10))
    check(f"{name}: stops reading at the size limit",
          refused(res, f"{d}/max.png") and reads == [(LIMIT + 1,)])

with tempfile.TemporaryDirectory() as d:
  put(f"{d}/good.png", NEW)
  put(f"{d}/bad.png", b"text")
  for order in (["good", "bad"], ["bad", "good"]):
    res = run_main(GEN, in_args("gen_image", d, *(f"{d}/{n}.png" for n in order)))
    check(f"gen_image: one bad input out of two stops everything ({order[0]} first)",
          refused(res, f"{d}/bad.png"))
  res = run_main(GEN, in_args("gen_image", d, f"{d}/good.png", f"{d}/good.png"))
  check("gen_image: two good inputs are both sent",
        res.error is None and sent(res.posts[0]) == [("image/png", NEW)] * 2)

# several inputs share one limit
with tempfile.TemporaryDirectory() as d:
  grow(f"{d}/a.png", LIMIT - 100)
  grow(f"{d}/b.png", 100)
  grow(f"{d}/c.png", 101)
  put(f"{d}/tiny.png", NEW)
  res = run_main(GEN, in_args("gen_image", d, f"{d}/a.png", f"{d}/b.png"))
  check("gen_image: inputs of exactly the limit in total are sent",
        res.error is None and [len(b) for _, b in sent(res.posts[0])] == [LIMIT - 100, 100])
  os.unlink(f"{d}/new-output.png")
  reads = []
  res = run_main(GEN, in_args("gen_image", d, f"{d}/a.png", f"{d}/c.png", f"{d}/tiny.png"),
                 patch=record_reads(reads))
  check("gen_image: inputs over the limit in total stop everything",
        refused(res, f"{d}/c.png") and "in total" in res.error)
  check("gen_image: reading stops at the input that exceeds the total",
        reads == [(LIMIT + 1,)])
  reads = []
  res = run_main(GEN, in_args("gen_image", d, f"{d}/a.png", f"{d}/c.png"),
                 patch=record_reads(reads, claim=10))
  check("gen_image: what is read is limited by the rest of the total",
        refused(res, f"{d}/c.png") and reads == [(LIMIT + 1,), (101,)])

# python3 -I cannot import a shared module, so both files carry the same code
gi, di = load(GEN, "gen_image"), load(DESCRIBE, "describe_image")
for fn in ("_image_mime", "_read_b64"):
  check(f"both scripts have the same {fn}",
        inspect.getsource(getattr(gi, fn)) == inspect.getsource(getattr(di, fn)))
for const in ("MAX_IMAGE_BYTES", "HEIC_BRANDS"):
  check(f"both scripts have the same {const}", getattr(gi, const) == getattr(di, const))

# abbreviated options: --overwrite must be spelled out
with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  for option in ("--ov", "--over", "--overwrit"):
    res = run_main(GEN, ["p", "-o", f"{d}/out.png", option])
    check(f"gen_image: {option} is not taken for --overwrite",
          res.error == "2" and f"unrecognized arguments: {option}" in res.err
          and res.posts == [] and tree(d) == {"out.png": (stat.S_IFREG, OLD)})
  put(f"{d}/in.png", NEW)
  res = run_main(DESCRIBE, [f"{d}/in.png", "--prom", "p"])
  check("describe_image: --prom is not taken for --prompt",
        res.error == "2" and "unrecognized arguments: --prom" in res.err and res.posts == [])

# as a command, without a key: the reason is the output path, not the key
with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  r = command(GEN, "p", "-o", f"{d}/out.png")
  check("command: an existing output is reported before the missing key",
        r.returncode != 0 and f"{d}/out.png" in r.stderr and "API_KEY" not in r.stderr
        and r.stdout == "" and get(f"{d}/out.png") == OLD)
  r = command(GEN, "p", "-o", f"{d}/new.png")
  check("command: a missing key is still reported",
        r.returncode != 0 and "API_KEY" in r.stderr and not os.path.exists(f"{d}/new.png"))
  r = command(GEN, "--help")
  check("command: --help lists --overwrite", r.returncode == 0 and "--overwrite" in r.stdout)

check("every run closes the descriptors it opened", leaks == [])

if fails:
  print(f"\n{len(fails)} check(s) failed: {', '.join(fails)}")
  sys.exit(1)
print("\nall image-skill checks passed")
