#!/usr/bin/env python3
"""Network-free smoke tests for the image skills.

Loads gen_image.py / describe_image.py by path (their dirs contain a hyphen so
they are not importable as packages), stubs out the HTTP layer (`_post`), and
checks response parsing, the missing-key guard, backend auto-selection, and
which files the scripts write. Everything happens in temporary directories.
Exits non-zero if any check fails.
"""
import base64
import contextlib
import errno
import importlib.util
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
  gi.gen_gemini("prompt", [], None, out)
  with open(out, "rb") as f:
    check("gen_image.gemini saves decoded image", f.read() == base64.b64decode(PNG))

gi._post = lambda *a, **k: {
  "choices": [{"message": {"images": [
    {"image_url": {"url": "data:image/png;base64," + PNG}}]}}]}
os.environ["OPENROUTER_API_KEY"] = "x"
with tempfile.TemporaryDirectory() as d:
  out = f"{d}/o.png"
  gi.gen_openrouter("prompt", [], None, out)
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
sys.argv = ["gen_image.py", "prompt", "-o", "/tmp/x.png"]
buf, old = io.StringIO(), sys.stdout
sys.stdout = buf
gi.main()
sys.stdout = old
check("gen_image picks openrouter when only OR key set",
      buf.getvalue().strip() == "OPENROUTER")

clear_keys()
sys.argv = ["gen_image.py", "prompt"]
try:
  gi.main()
  check("gen_image exits when no key/backend", False)
except SystemExit:
  check("gen_image exits when no key/backend", True)

# --- describe_image: text extraction for both backends ---
with tempfile.TemporaryDirectory() as d:
  img = f"{d}/in.png"
  with open(img, "wb") as f:
    f.write(b"\x89PNGdata")
  clear_keys()
  os.environ["GEMINI_API_KEY"] = "x"
  di._post = lambda *a, **k: {
    "candidates": [{"content": {"parts": [{"text": "hello"}]}}]}
  check("describe_image.gemini returns text", di.gemini(img, "p", None) == "hello")

  os.environ["OPENROUTER_API_KEY"] = "x"
  di._post = lambda *a, **k: {"choices": [{"message": {"content": "world"}}]}
  check("describe_image.openrouter returns text",
        di.openrouter(img, "p", None) == "world")

# --- helpers for running main() ---
GEN = f"{ROOT}/claude/skills/gen-image/gen_image.py"
DESCRIBE = f"{ROOT}/claude/skills/review-image/describe_image.py"
OLD, NEW = b"old contents", base64.b64decode(PNG)


class Result:
  """Outcome of a run: exit reason (None on success), stdout, request bodies."""


def fake_reply(url):
  if "generativelanguage" in url:
    return {"candidates": [{"content": {"parts": [
      {"text": "ok"}, {"inlineData": {"data": PNG}}]}}]}
  return {"choices": [{"message": {"content": "ok", "images": [
    {"image_url": {"url": "data:image/png;base64," + PNG}}]}}]}


def run_main(script, args, during_post=None, patch=None, backend="gemini"):
  """Run main() of a fresh copy of the script with _post stubbed out."""
  mod, res = load(script, "fresh"), Result()
  res.posts = []

  def post(url, headers, body):
    res.posts.append(body)
    if during_post:
      during_post()
    return fake_reply(url)

  def too_slow(*_):
    raise RuntimeError("blocked for too long")

  mod._post = post
  if patch:
    patch(mod)
  clear_keys()
  os.environ["GEMINI_API_KEY"] = os.environ["OPENROUTER_API_KEY"] = "x"
  argv, sys.argv = sys.argv, [script, *args, "--backend", backend]
  buf = io.StringIO()
  signal.signal(signal.SIGALRM, too_slow)
  signal.alarm(10)
  try:
    with contextlib.redirect_stdout(buf):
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
  res.out = buf.getvalue()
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
  with open(path, "rb") as f:
    return f.read()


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
  return subprocess.run([sys.executable, "-I", script, *args], env=env, timeout=60,
                        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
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
  cwd = os.getcwd()
  os.chdir(d)
  put("generated.png", OLD)
  res = run_main(GEN, ["p"])
  check("output: the default name is checked too",
        refused(res, "generated.png") and get("generated.png") == OLD)
  os.chdir(cwd)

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

# something appears at the output path while the API is working
for kind in ("file", "link", "broken link", "directory"):
  for overwrite in (False, True):
    if (kind, overwrite) == ("file", True):
      continue
    with tempfile.TemporaryDirectory() as d:
      seen = {}

      def appear():
        out_case(kind, d)
        seen.update(tree(d))

      res = run_main(GEN, ["p", "-o", f"{d}/out.png"] + ["--overwrite"] * overwrite,
                     during_post=appear)
      check(f"output: a {kind} that appears later is left alone"
            f"{' with --overwrite' if overwrite else ''}",
            refused(res, f"{d}/out.png", posts=1) and tree(d) == seen)

with tempfile.TemporaryDirectory() as d:
  put(f"{d}/out.png", OLD)
  put(f"{d}/target", OLD)

  def become_link():
    os.unlink(f"{d}/out.png")
    os.symlink("target", f"{d}/out.png")

  res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], during_post=become_link)
  check("output: a file that turns into a link is not replaced",
        refused(res, f"{d}/out.png", posts=1)
        and os.path.islink(f"{d}/out.png") and get(f"{d}/target") == OLD)


# failures while writing
def fail_replace(mod):
  real = mod.os

  class Os:
    def __getattr__(self, name):
      return getattr(real, name)

    def replace(self, *a, **k):
      raise OSError(errno.EIO, "replace failed")

  mod.os = Os()


def fail_write(mod):
  def write(fd, data):
    with os.fdopen(fd, "wb") as f:
      f.write(data[:4])
    raise OSError(errno.ENOSPC, "disk full")

  mod._write = write


for name, patch in (("os.replace", fail_replace), ("the write", fail_write)):
  with tempfile.TemporaryDirectory() as d:
    put(f"{d}/out.png", OLD)
    before = tree(d)
    res = run_main(GEN, ["p", "-o", f"{d}/out.png", "--overwrite"], patch=patch)
    check(f"output: the old file survives when {name} fails",
          refused(res, f"{d}/out.png", posts=1) and tree(d) == before)
with tempfile.TemporaryDirectory() as d:
  res = run_main(GEN, ["p", "-o", f"{d}/out.png"], patch=fail_write)
  check("output: no partial new file is left when the write fails",
        refused(res, f"{d}/out.png", posts=1) and tree(d) == {})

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

if fails:
  print(f"\n{len(fails)} check(s) failed: {', '.join(fails)}")
  sys.exit(1)
print("\nall image-skill checks passed")
