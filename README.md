# opencode-bootstrap

Standard OpenCode configuration for bootstrapping a new machine or resetting
`~/.config/opencode` to a known-good state.

## What it installs

| Repo file | Installs to | Purpose |
|---|---|---|
| `opencode/opencode.jsonc` | `~/.config/opencode/opencode.jsonc` | Default model, obsidian MCP server, force-push deny permissions |
| `opencode/AGENTS.md` | `~/.config/opencode/AGENTS.md` | Global instructions (tool-neutral port of `claude-bootstrap/claude/CLAUDE.md`) |

The obsidian MCP vault path in `opencode/opencode.jsonc` is machine-specific;
edit it on another machine.

The installer then ensures `~/development/prompt-library` exists (cloning
release `v1.0.0` if missing, otherwise reusing the existing checkout as-is) and
runs `./install.sh --all --tool opencode` there, which installs the library's
agents, commands, skills and the `block-ai-attribution` plugin into
`~/.config/opencode/`. Override the release with
`PROMPT_LIBRARY_REF` or `--prompt-library-ref REF`.

## Quickstart

```bash
git clone git@github.com:gchagan36/opencode-bootstrap.git ~/development/opencode-bootstrap
cd ~/development/opencode-bootstrap
./install.sh
```

Re-running is safe: any existing `opencode.jsonc` / `AGENTS.md` that differs is
backed up with a timestamp suffix before being overwritten. Pass `--dry-run` to
preview changes without touching anything.

If the `opencode` CLI is missing, `install.sh` runs the official installer
(`curl -fsSL https://opencode.ai/v2/install | bash`) and adds `~/.opencode/bin`
to `PATH` for the rest of the run.

## Deliberately NOT tracked here

- `~/.config/opencode/cli.json` — TUI preferences; nothing configured yet
- `service.json` — background-service password; machine-local
- auth, sessions and state under `~/.local/share/opencode/` — machine-local
- Agents, commands, skills, plugins — owned by `prompt-library` (installed by
  its own `install.sh --all --tool opencode`), not vendored here

## Global instructions and `AGENTS.md` drift

`opencode/AGENTS.md` is a port of `claude-bootstrap/claude/CLAUDE.md`
(the source of truth for global guidance). OpenCode would fall back to
`~/.claude/CLAUDE.md` if `~/.config/opencode/AGENTS.md` were absent; committing
the port keeps the OpenCode setup independent of a Claude Code install. When
the claude-bootstrap copy changes, port the change here — the two copies are
not synchronised automatically.

## Verifying

```bash
opencode api get "/api/agent?directory=$PWD"
opencode api get /api/skill
opencode api get /api/command
```

`install.sh` runs these at the end and reports what loaded.

## Updating

Edit files under `opencode/`, re-run `./install.sh`, commit. When changing
config directly in `~/.config/opencode/`, copy it back here so the repo stays
the source of truth.

## Tests

```bash
./test-install.sh
```

Runs against a temporary `HOME` with stubbed `opencode`/`git`/`curl`, so it
never touches your real config or the network.
