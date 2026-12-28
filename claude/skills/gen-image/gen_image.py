#!/usr/bin/env python3
"""Generate or edit an image via the Gemini API or OpenRouter.

Usage:
  gen_image.py "a red bicycle on a beach" -o out.png
  gen_image.py "make the sky purple" -i in.png -o out.png      # edit
  gen_image.py "..." --backend openrouter -m black-forest-labs/flux.2-pro

Auth (env): GEMINI_API_KEY (gemini) or OPENROUTER_API_KEY (openrouter).
Backend: --backend, else $GEN_IMAGE_BACKEND, else whichever key is set.
Models:  -m, else $GEMINI_IMAGE_MODEL / $OPENROUTER_IMAGE_MODEL, else sane defaults.
Prints the saved file path on success.

Output: refuses to write if anything already exists at the output path. With
--overwrite it replaces a regular file, but never a symlink or anything else.
This is checked before the API is called. The image is then saved in the directory
that was checked, and only if the output path is still as it was: something that has
appeared there since, or another file in place of the one to replace, is left alone.
A file that cannot be read is not replaced, because it cannot be watched for that.
A very short gap remains between the last check and the replacement (or the removal
of an unfinished file); a file put there in that gap is replaced (or removed).

Input: only regular files up to 20 MB (in total) that start like a PNG, JPEG, GIF, WebP or
HEIC image are sent; this is checked before the API is called. HEIC means the major
brands heic and heix, as in iPhone photos; other HEIF files (mif1, avif, ...) are
refused. Only the first bytes are looked at, so other data appended to an image is
not noticed. The check is there to stop a file that is not an image from being sent
by mistake.
"""
import argparse
import base64
import contextlib
import json
import os
import re
import secrets
import stat
import sys
import urllib.error
import urllib.request

MAX_IMAGE_BYTES = 20 * 1000 * 1000
HEIC_BRANDS = (b"heic", b"heix")  # major brands of still HEVC images


def _post(url, headers, body):
  req = urllib.request.Request(
    url, data=json.dumps(body).encode(),
    headers={"Content-Type": "application/json", **headers})
  try:
    with urllib.request.urlopen(req) as r:
      return json.loads(r.read())
  except urllib.error.HTTPError as e:
    sys.exit(f"HTTP {e.code}: {e.read().decode()[:2000]}")
  except urllib.error.URLError as e:
    sys.exit(f"network error: {e.reason}")


def _image_mime(head):
  """MIME type from the first bytes of a file, or None if it is not a known image."""
  if head.startswith(b"\x89PNG\r\n\x1a\n"):
    return "image/png"
  if head.startswith(b"\xff\xd8\xff"):
    return "image/jpeg"
  if head.startswith((b"GIF87a", b"GIF89a")):
    return "image/gif"
  if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
    return "image/webp"
  if head[4:8] == b"ftyp" and head[8:12] in HEIC_BRANDS:
    return "image/heic"
  return None


# Keep this and the parts it uses identical in gen_image.py and describe_image.py:
# python3 -I cannot import a module from the script's own directory.
def _read_b64(path, limit=MAX_IMAGE_BYTES):
  """Return (base64 data, MIME type, size) of an image file; exit if it is anything else.

  limit is what is left of MAX_IMAGE_BYTES when there are several inputs.
  """
  try:
    # O_NONBLOCK: do not hang on a FIFO. Everything below uses this one descriptor.
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY)
    try:
      st = os.fstat(fd)
      if not stat.S_ISREG(st.st_mode):
        sys.exit(f"error: input is not a regular file: {path}")
      size, data = st.st_size, b""
      if size <= limit:
        with os.fdopen(fd, "rb", closefd=False) as f:
          data = f.read(limit + 1)
        size = len(data)
    finally:
      os.close(fd)
  except OSError as e:
    sys.exit(f"error: cannot read input {path}: {e.strerror}")
  if size > limit:
    what = "input is" if limit == MAX_IMAGE_BYTES else "inputs are, in total,"
    sys.exit(f"error: {what} larger than {MAX_IMAGE_BYTES // 1000000} MB: {path}")
  if not data:
    sys.exit(f"error: input is empty: {path}")
  mime = _image_mime(data[:12])
  if mime is None:
    sys.exit(f"error: input is not a PNG, JPEG, GIF, WebP or HEIC image: {path}")
  return base64.b64encode(data).decode(), mime, size


def _need(var):
  v = os.environ.get(var)
  if not v:
    sys.exit(f"error: set {var}")
  return v


CREATE = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW


class _Target:
  """Where the image goes, as it was when _check_out looked.

  parent is a descriptor of the directory. Everything after the check works on it and
  a plain file name, so it stays the same directory whatever happens to the path. old
  is the lstat of the file to replace, or None if nothing was there. old_fd keeps that
  file open, so that a new file cannot get its inode number.
  """

  def __init__(self, path, name, parent):
    self.path, self.name, self.parent = path, name, parent
    self.old = self.old_fd = None

  def lstat(self, name):
    try:
      return os.stat(name, dir_fd=self.parent, follow_symlinks=False)
    except FileNotFoundError:
      return None

  def close(self):
    for fd in (self.old_fd, self.parent):
      if fd is not None:
        with contextlib.suppress(OSError):
          os.close(fd)


def _same_file(a, b):
  return a is not None and (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino)


def _check_out(out, overwrite):
  """Return a _Target for out, to be closed by the caller; exit if out must not be written."""
  # Split only. Normalizing the text would resolve "link/.." to another directory.
  parent, name = os.path.split(out)
  if name in ("", ".", ".."):
    sys.exit(f"error: output path has no file name: {out}")
  if not {os.open, os.stat, os.access, os.rename, os.unlink} <= os.supports_dir_fd:
    sys.exit(f"error: this system cannot save safely (no dir_fd support): {out}")
  try:
    fd = os.open(parent or ".", os.O_RDONLY | os.O_DIRECTORY)
  except OSError as e:
    sys.exit(f"error: cannot open output directory of {out}: {e.strerror}")
  target = _Target(out, name, fd)
  try:
    _inspect(target, overwrite)
  except BaseException:
    target.close()
    raise
  return target


def _inspect(target, overwrite):
  out = target.path
  try:
    if not os.access(".", os.W_OK | os.X_OK, dir_fd=target.parent):
      sys.exit(f"error: output directory is not writable: {out}")
    st = target.lstat(target.name)
    if st is None:
      return
    if stat.S_ISLNK(st.st_mode):
      sys.exit(f"error: output path is a symlink, not writing to it: {out}")
    if not stat.S_ISREG(st.st_mode):
      sys.exit(f"error: output path exists and is not a regular file: {out}")
    if not overwrite:
      sys.exit(f"error: output file already exists: {out} (pass --overwrite to replace it)")
    try:
      target.old_fd = os.open(target.name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW,
                              dir_fd=target.parent)
    except PermissionError:
      # Without old_fd another file could take its inode number during the API call.
      sys.exit(f"error: output file cannot be read, so it cannot be replaced safely: {out}")
    if not _same_file(st, os.fstat(target.old_fd)):
      sys.exit(f"error: output path is changing, not writing to it: {out}")
    target.old = st
  except OSError as e:
    sys.exit(f"error: cannot check output path {out}: {e.strerror}")


def _write(fd, data):
  with os.fdopen(fd, "wb", closefd=False) as f:
    f.write(data)


def _remove_own(target, name, fd):
  """Remove name after a failure, but only if it is still the file we created (fd)."""
  try:
    if _same_file(target.lstat(name), os.fstat(fd)):
      os.unlink(name, dir_fd=target.parent)
      return
    reason = "it is no longer the file this script created"
  except OSError as e:
    reason = e.strerror
  print(f"warning: not removing {name} in the directory of {target.path}: {reason}",
        file=sys.stderr)


def _save_new(target, data):
  try:
    fd = os.open(target.name, CREATE, 0o666, dir_fd=target.parent)
  except FileExistsError:
    # Also with --overwrite: that was about a file seen by the check.
    sys.exit(f"error: something appeared at the output path: {target.path}")
  saved = False
  try:
    _write(fd, data)
    if not _same_file(target.lstat(target.name), os.fstat(fd)):
      sys.exit(f"error: the new file was moved while it was written: {target.path}")
    saved = True
  finally:
    if not saved:
      _remove_own(target, target.name, fd)
    os.close(fd)


def _open_temp(target):
  for _ in range(5):
    name = f".gen_image-{secrets.token_hex(8)}"
    with contextlib.suppress(FileExistsError):
      return name, os.open(name, CREATE, 0o600, dir_fd=target.parent)
  sys.exit(f"error: cannot find a free temporary name in the directory of {target.path}")


def _replace(target, data):
  temp, fd = _open_temp(target)
  saved = False
  try:
    _write(fd, data)
    os.fchmod(fd, stat.S_IMODE(target.old.st_mode) & 0o777)
    # Nothing in the standard library joins these checks and the replace into one step.
    now = target.lstat(target.name)
    if not (_same_file(now, target.old) and stat.S_ISREG(now.st_mode)):
      sys.exit(f"error: output file is not the one that was checked: {target.path}")
    if stat.S_IMODE(now.st_mode) != stat.S_IMODE(target.old.st_mode):
      sys.exit(f"error: permissions of the output file were changed: {target.path}")
    if not _same_file(target.lstat(temp), os.fstat(fd)):
      sys.exit(f"error: the temporary file was changed, not replacing {target.path}")
    os.replace(temp, target.name, src_dir_fd=target.parent, dst_dir_fd=target.parent)
    saved = True
  finally:
    if not saved:
      _remove_own(target, temp, fd)
    os.close(fd)


def _decode(target, b64):
  """Decode the image from the response, strictly: b64decode skips unknown characters."""
  try:
    data = base64.b64decode(re.sub(r"[ \t\n\r\f\v]", "", b64), validate=True)
  except (TypeError, ValueError):
    sys.exit(f"error: the API returned invalid image data, not writing {target.path}")
  if not data:
    sys.exit(f"error: the API returned empty image data, not writing {target.path}")
  return data


def _save(target, b64):
  data = _decode(target, b64)
  try:
    if target.old is None:
      _save_new(target, data)
    else:
      _replace(target, data)
  except OSError as e:
    sys.exit(f"error: cannot write {target.path}: {e.strerror}")


def gen_gemini(prompt, images, model, target):
  model = model or os.environ.get("GEMINI_IMAGE_MODEL", "gemini-2.5-flash-image")
  parts = [{"text": prompt}]
  for data, mime in images:
    parts.append({"inline_data": {"mime_type": mime, "data": data}})
  payload = _post(
    f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
    {"x-goog-api-key": _need("GEMINI_API_KEY")},
    {"contents": [{"parts": parts}],
     "generationConfig": {"responseModalities": ["IMAGE"]}})
  for cand in payload.get("candidates", []):
    for part in cand.get("content", {}).get("parts", []):
      inline = part.get("inlineData") or part.get("inline_data")
      if inline and inline.get("data") is not None:
        _save(target, inline["data"])
        return target.path
  sys.exit("no image in response:\n" + json.dumps(payload)[:2000])


def gen_openrouter(prompt, images, model, target):
  model = model or os.environ.get("OPENROUTER_IMAGE_MODEL", "google/gemini-2.5-flash-image")
  content = [{"type": "text", "text": prompt}]
  for data, mime in images:
    content.append({"type": "image_url", "image_url": {"url": f"data:{mime};base64,{data}"}})
  payload = _post(
    "https://openrouter.ai/api/v1/chat/completions",
    {"Authorization": f"Bearer {_need('OPENROUTER_API_KEY')}"},
    {"model": model, "modalities": ["image", "text"],
     "messages": [{"role": "user", "content": content}]})
  for choice in payload.get("choices", []):
    for img in choice.get("message", {}).get("images", []) or []:
      url = (img.get("image_url") or {}).get("url", "")
      if url.startswith("data:"):
        _save(target, url.partition(",")[2])
        return target.path
  sys.exit("no image in response:\n" + json.dumps(payload)[:2000])


def main():
  # No abbreviations: --overwrite must be written out in full.
  ap = argparse.ArgumentParser(description="Generate or edit an image (Gemini / OpenRouter).",
                               allow_abbrev=False)
  ap.add_argument("prompt")
  ap.add_argument("-o", "--out", default="generated.png")
  ap.add_argument("--overwrite", action="store_true",
                  help="replace the output file if it already exists (never a symlink)")
  ap.add_argument("-i", "--input", action="append", default=[],
                  help="input image to edit (repeatable)")
  ap.add_argument("--backend", choices=["gemini", "openrouter"])
  ap.add_argument("-m", "--model")
  a = ap.parse_args()

  # Before the key and the paid API call.
  target = _check_out(a.out, a.overwrite)
  try:
    images, left = [], MAX_IMAGE_BYTES  # the limit is for all inputs together
    for path in a.input:
      data, mime, size = _read_b64(path, left)
      images.append((data, mime))
      left -= size

    backend = a.backend or os.environ.get("GEN_IMAGE_BACKEND") or (
      "gemini" if os.environ.get("GEMINI_API_KEY")
      else "openrouter" if os.environ.get("OPENROUTER_API_KEY")
      else None)
    if not backend:
      sys.exit("error: set GEMINI_API_KEY or OPENROUTER_API_KEY (or pass --backend)")

    fn = gen_gemini if backend == "gemini" else gen_openrouter
    print(fn(a.prompt, images, a.model, target))
  finally:
    target.close()


if __name__ == "__main__":
  main()
