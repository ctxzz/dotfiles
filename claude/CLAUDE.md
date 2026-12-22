# Global CLAUDE.md

## Language / Communication
- Use Japanese for all user-agent communication by default.
- If user explicitly requests English, respond in English.

## Coding Style & Conventions
- Follow the project's existing style (indent width, naming, layout). Use 2-space indent only when the project has no convention.
- Use the project's own lint / format / test commands (see its CLAUDE.md, README, Makefile or package scripts) rather than guessing.

## Development Philosophy
- Prefer Test-Driven Development (TDD): tests first, then implementation.
- Encourage small, incremental commits with clear commit messages.
- When offering a PR: include test results + lint/format check.

## Communication Guidelines with Claude
- Ask clarifying questions if specification is ambiguous, before implementing.
- Confirm with user before performing operations that may alter many files (e.g. mass refactor, delete).
- If you propose modifications: wrap them in code-blocks, provide short rationale.

## Tooling (agents / skills)
- Prefer Claude Code's built-in subagents (`Explore`, `Plan`, `general-purpose`) and bundled skills (`/code-review`, `/security-review`, `/init`) over custom duplicates — they stay current with the CLI.
- Reserve custom skills in `.claude/skills/` for personal conventions or project-specific workflows not covered by defaults (e.g. `/commit`).

## Notes
- Do not include any sensitive information (credentials, API keys, secrets).
- Keep instructions concise — avoid long narrative descriptions; use bullet lists.
