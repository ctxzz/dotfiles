#!/usr/bin/env python3
"""Describe / analyze an image with an LLM via the Gemini API or OpenRouter.

Usage:
  describe_image.py shot.png
  describe_image.py ui.png -p "Critique this UI's accessibility and layout"
  describe_image.py x.png --backend openrouter -m anthropic/claude-sonnet-4.5

Auth (env): GEMINI_API_KEY (gemini) or OPENROUTER_API_KEY (openrouter).
Backend: --backend, else $IMAGE_LLM_BACKEND, else whichever key is set.
Prints the model's text answer to stdout.

Input: only regular files up to 20 MB that start like a PNG, JPEG, GIF, WebP or
HEIC image are sent; this is checked before the API is called. HEIC means the major
brands heic and heix, as in iPhone photos; other HEIF files (mif1, avif, ...) are
refused. Only the first bytes are looked at, so other data appended to an image is
not noticed. The check is there to stop a file that is not an image from being sent
by mistake.
"""
import argparse
import base64
import json
import os
import stat
import sys
import urllib.error
import urllib.request

MAX_IMAGE_BYTES = 20 * 1000 * 1000
HEIC_BRANDS = (b"heic", b"heix")  # major brands of still HEVC images

DEFAULT_PROMPT = ("Describe this image in detail: key elements, any text, "
                  "layout, style, and anything notable or unusual.")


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


def gemini(image, prompt, model):
  model = model or os.environ.get("GEMINI_VISION_MODEL", "gemini-2.5-flash")
  data, mime = image
  payload = _post(
    f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
    {"x-goog-api-key": _need("GEMINI_API_KEY")},
    {"contents": [{"parts": [
      {"text": prompt},
      {"inline_data": {"mime_type": mime, "data": data}}]}]})
  out = [part["text"]
         for cand in payload.get("candidates", [])
         for part in cand.get("content", {}).get("parts", [])
         if part.get("text")]
  return "\n".join(out) or json.dumps(payload)[:2000]


def openrouter(image, prompt, model):
  model = model or os.environ.get("OPENROUTER_VISION_MODEL", "google/gemini-2.5-flash")
  data, mime = image
  payload = _post(
    "https://openrouter.ai/api/v1/chat/completions",
    {"Authorization": f"Bearer {_need('OPENROUTER_API_KEY')}"},
    {"model": model, "messages": [{"role": "user", "content": [
      {"type": "text", "text": prompt},
      {"type": "image_url", "image_url": {"url": f"data:{mime};base64,{data}"}}]}]})
  msg = payload.get("choices", [{}])[0].get("message", {})
  return msg.get("content") or json.dumps(payload)[:2000]


def main():
  ap = argparse.ArgumentParser(description="Describe an image with an LLM (Gemini / OpenRouter).",
                               allow_abbrev=False)
  ap.add_argument("image")
  ap.add_argument("-p", "--prompt", default=DEFAULT_PROMPT)
  ap.add_argument("--backend", choices=["gemini", "openrouter"])
  ap.add_argument("-m", "--model")
  a = ap.parse_args()

  image = _read_b64(a.image)[:2]  # before the key and the paid API call

  backend = a.backend or os.environ.get("IMAGE_LLM_BACKEND") or (
    "gemini" if os.environ.get("GEMINI_API_KEY")
    else "openrouter" if os.environ.get("OPENROUTER_API_KEY")
    else None)
  if not backend:
    sys.exit("error: set GEMINI_API_KEY or OPENROUTER_API_KEY (or pass --backend)")

  fn = gemini if backend == "gemini" else openrouter
  print(fn(image, a.prompt, a.model))


if __name__ == "__main__":
  main()
