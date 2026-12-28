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
This is checked before the API is called, and again when the image is saved.

Input: only regular files up to 20 MB that start like a PNG, JPEG, GIF, WebP or
HEIC image are sent; this is checked before the API is called. Only the first
bytes are looked at, so other data appended to an image is not noticed. The check
is there to stop a file that is not an image from being sent by mistake.
"""
import argparse
import base64
import contextlib
import json
import os
import stat
import sys
import tempfile
import urllib.error
import urllib.request

MAX_IMAGE_BYTES = 20 * 1000 * 1000
HEIF_BRANDS = (b"heic", b"heix", b"hevc", b"hevx", b"mif1", b"msf1", b"heif")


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
  if head[4:8] == b"ftyp" and head[8:12] in HEIF_BRANDS:
    return "image/heif" if head[8:12] == b"heif" else "image/heic"
  return None


# Keep this and the parts it uses identical in gen_image.py and describe_image.py:
# python3 -I cannot import a module from the script's own directory.
def _read_b64(path):
  """Return (base64 data, MIME type) of an image file; exit if it is anything else."""
  try:
    # O_NONBLOCK: do not hang on a FIFO. Everything below uses this one descriptor.
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY)
    try:
      st = os.fstat(fd)
      if not stat.S_ISREG(st.st_mode):
        sys.exit(f"error: input is not a regular file: {path}")
      size, data = st.st_size, b""
      if size <= MAX_IMAGE_BYTES:
        with os.fdopen(fd, "rb", closefd=False) as f:
          data = f.read(MAX_IMAGE_BYTES + 1)
        size = len(data)
    finally:
      os.close(fd)
  except OSError as e:
    sys.exit(f"error: cannot read input {path}: {e.strerror}")
  if size > MAX_IMAGE_BYTES:
    sys.exit(f"error: input is larger than {MAX_IMAGE_BYTES // 1000000} MB: {path}")
  if not data:
    sys.exit(f"error: input is empty: {path}")
  mime = _image_mime(data[:12])
  if mime is None:
    sys.exit(f"error: input is not a PNG, JPEG, GIF, WebP or HEIC image: {path}")
  return base64.b64encode(data).decode(), mime


def _need(var):
  v = os.environ.get(var)
  if not v:
    sys.exit(f"error: set {var}")
  return v


def _check_out(out, overwrite):
  """Exit unless out may be written. Return its lstat, or None if nothing is there."""
  parent = os.path.dirname(out) or "."
  if not os.path.basename(out):
    sys.exit(f"error: output path has no file name: {out}")
  if not os.path.isdir(parent):
    sys.exit(f"error: output directory does not exist or is not a directory: {out}")
  if not os.access(parent, os.W_OK | os.X_OK):
    sys.exit(f"error: output directory is not writable: {out}")
  try:
    st = os.lstat(out)
  except FileNotFoundError:
    return None
  except OSError as e:
    sys.exit(f"error: cannot check output path {out}: {e.strerror}")
  if stat.S_ISLNK(st.st_mode):
    sys.exit(f"error: output path is a symlink, not writing to it: {out}")
  if not stat.S_ISREG(st.st_mode):
    sys.exit(f"error: output path exists and is not a regular file: {out}")
  if not overwrite:
    sys.exit(f"error: output file already exists: {out} (pass --overwrite to replace it)")
  return st


def _write(fd, data):
  with os.fdopen(fd, "wb") as f:
    f.write(data)


def _save(out, b64, overwrite=False):
  data = base64.b64decode(b64)
  old = _check_out(out, overwrite)  # things may have changed during the API call
  made = None  # the file we created and must remove on failure
  try:
    if old is None:
      fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o666)
      made = out
      _write(fd, data)
    else:
      fd, made = tempfile.mkstemp(prefix=".gen_image-", dir=os.path.dirname(out) or ".")
      _write(fd, data)
      os.chmod(made, stat.S_IMODE(old.st_mode) & 0o777)
      _check_out(out, overwrite)
      os.replace(made, out)  # replaces the name itself, never a symlink's target
    made = None
  except OSError as e:
    sys.exit(f"error: cannot write {out}: {e.strerror}")
  finally:
    if made is not None:
      with contextlib.suppress(OSError):
        os.unlink(made)


def gen_gemini(prompt, images, model, out, overwrite=False):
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
      if inline and inline.get("data"):
        _save(out, inline["data"], overwrite)
        return out
  sys.exit("no image in response:\n" + json.dumps(payload)[:2000])


def gen_openrouter(prompt, images, model, out, overwrite=False):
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
        _save(out, url.split(",", 1)[1], overwrite)
        return out
  sys.exit("no image in response:\n" + json.dumps(payload)[:2000])


def main():
  ap = argparse.ArgumentParser(description="Generate or edit an image (Gemini / OpenRouter).")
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
  _check_out(a.out, a.overwrite)
  images = [_read_b64(p) for p in a.input]

  backend = a.backend or os.environ.get("GEN_IMAGE_BACKEND") or (
    "gemini" if os.environ.get("GEMINI_API_KEY")
    else "openrouter" if os.environ.get("OPENROUTER_API_KEY")
    else None)
  if not backend:
    sys.exit("error: set GEMINI_API_KEY or OPENROUTER_API_KEY (or pass --backend)")

  fn = gen_gemini if backend == "gemini" else gen_openrouter
  print(fn(a.prompt, images, a.model, a.out, a.overwrite))


if __name__ == "__main__":
  main()
