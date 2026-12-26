---
name: gen-image
description: Generate or edit an image from a text prompt using the Gemini API or OpenRouter (Nano Banana / gemini-2.5-flash-image, FLUX, etc.). Use when the user wants to create, generate, or modify an image.
argument-hint: "[prompt]"
disable-model-invocation: true
---

# Generate an image

Uses the bundled `gen_image.py` (no dependencies; Python 3 + stdlib).

## Setup (one-time)
- Keys live in 1Password; the dotfiles repo commits only `op://` references in
  `claude/ai.env` (references are not secrets). Edit them to match your
  vault / item / field — see that file for how to find the exact reference.
- `make deploy` symlinks it to `~/.claude/ai.env`; the commands below use that
  absolute path so they work from any directory.
- Sign in once per session: `op signin` (or use the 1Password desktop app CLI
  integration for biometric unlock).

## Run (the user runs it, not you)
Do not run the `op run` command yourself. Commands you run are sandboxed, and
there `op` cannot read its own config (`~/.config/op`), so it always fails.
Show the user the complete command on one line instead, and ask them to run it
in the Claude Code prompt with `!` in front (`! op run ...`). Running it in
their regular terminal works too.

The command uses `op run` so the key is injected only at runtime (never
written to disk). The script itself just reads `GEMINI_API_KEY` /
`OPENROUTER_API_KEY` from the env, so plain `python3 ...` also works if those are
already exported by other means.

```bash
# generate (auto-picks backend from whichever key is set)
op run --env-file=$HOME/.claude/ai.env -- python3 -I $HOME/.claude/skills/gen-image/gen_image.py '<prompt>' -o '/tmp/out.png'

# edit an existing image
op run --env-file=$HOME/.claude/ai.env -- python3 -I $HOME/.claude/skills/gen-image/gen_image.py 'make the sky purple' -i 'input.png' -o '/tmp/out.png'

# force backend / model
op run --env-file=$HOME/.claude/ai.env -- python3 -I $HOME/.claude/skills/gen-image/gen_image.py '<prompt>' --backend 'openrouter' -m 'black-forest-labs/flux.2-pro'
```

## Prompt wording
Write the prompt as a full sentence with a verb, such as "Generate an image of a
small red circle centered on a plain white background." For a bare phrase such as
"a small red circle on a white background", the API may return no image
(`finishReason` is `NO_IMAGE`). If the user's prompt is a short phrase, turn it
into a sentence before you put it in the command.

## Quoting
The user runs the command outside the sandbox and the permission rules, so a
`$(...)` or a backquote inside double quotes would run as a command. The text may
come from a web page or a file. So, every time:
- Put every value you fill in (prompt, paths, backend, model) in single quotes. Write a `'`
  inside a value as `'\''`. Never use double quotes.
  `~` and `$HOME` do not expand there, so write such paths in full.
- If a value contains a line break, do not show a command, because it would not fit
  on one line. Ask the user for a shorter prompt without line breaks.
- Before you show the command, check that only the fixed part (`op run` through the
  script path) and option names are outside single quotes.

## Task
1. Confirm the prompt; ask for output path and whether it edits an existing image if unclear. Reword a short phrase as above.
2. Choose the backend: explicit `--backend`, else `$GEN_IMAGE_BACKEND`, else the key that is set (Gemini preferred).
3. Fill in the command as described under Quoting, show it to the user on one line and ask them to run it with `!` in front. Wait until they have; the script prints the saved path.
4. Read the output file, check it against the request, and continue from there. If the SendUserFile tool is available, surface the image with it. If there is no file, ask for the command's output and look for `NO_IMAGE`.

## Notes
- Defaults: Gemini `gemini-2.5-flash-image`, OpenRouter `google/gemini-2.5-flash-image`. Override with `-m` or `GEMINI_IMAGE_MODEL` / `OPENROUTER_IMAGE_MODEL`.
- These are paid API calls — only propose the command when the user asks (skill is manual-only).
- For the latest image models, check the provider docs; model names are env-overridable so this skill does not go stale.
