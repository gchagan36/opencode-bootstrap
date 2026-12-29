# opencode-bootstrap

Standard OpenCode configuration for bootstrapping a new machine or resetting
`~/.config/opencode` to a known-good state.

## What it installs

| Repo file | Installs to | Purpose |
|---|---|---|
| `opencode/opencode.jsonc` | `~/.config/opencode/opencode.jsonc` | Default model, obsidian MCP server (pinned mcpvault), force-push deny permissions |
| `opencode/AGENTS.md` | `~/.config/opencode/AGENTS.md` | Global instructions (OpenCode port of `claude-bootstrap/claude/CLAUDE.md`) |

The Exocortex paths in `opencode/opencode.jsonc` and `opencode/AGENTS.md` are
templates (`__EXOCORTEX_PATH__`). `install.sh` resolves them by asking Windows
for `%USERPROFILE%` (`cmd.exe /c echo %USERPROFILE%`) and converting it with
`wslpath`, then appending `/Development/exocortex`. Override with
`EXOCORTEX_PATH=/path/to/vault` if the vault lives elsewhere.

The installer then ensures `~/development/prompt-library` exists (cloning
release `v1.0.0` if missing, otherwise reusing the existing checkout as-is) and
runs `./install.sh --all --tool opencode` there, which installs the library's
agents, commands, skills and the `block-ai-attribution` plugin into
`~/.config/opencode/`. Override the release for a fresh clone with
`PROMPT_LIBRARY_REF` or `--prompt-library-ref REF`; an existing checkout is
never re-checked-out (a warning is printed if its tag differs from the
requested ref).

Other environment overrides: `XDG_CONFIG_HOME` (config base),
`DEVELOPMENT_DIR` (parent of prompt-library), `PROMPT_LIBRARY_DIR` (checkout
path), `PROMPT_LIBRARY_REPO` (git URL), `OPENCODE_INSTALL_URL` (installer
URL), and `EXOCORTEX_PATH` (Exocortex vault path). Run `./install.sh --help`
for the full list.

## Quickstart

```bash
git clone git@github.com:gchagan36/opencode-bootstrap.git ~/development/opencode-bootstrap
cd ~/development/opencode-bootstrap
./install.sh
```

Re-running is safe: any existing `opencode.jsonc` / `AGENTS.md` that differs is
backed up with a timestamp suffix before being overwritten. Pass `--dry-run` to
preview changes without touching anything.

If the `opencode` CLI is missing, `install.sh` downloads the official installer
over HTTPS (`https://opencode.ai/v2/install`), runs it, and adds
`~/.opencode/bin` to `PATH` for the rest of the run.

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
opencode api get /api/agent --param "directory=$PWD"
opencode api get /api/skill
opencode api get /api/command
```

Run these from the repository directory (or pass its path as `directory`).
`install.sh` runs the same calls with `directory` set to the repo directory and
reports what loaded. Verification errors
(unreachable API, invalid response, or missing `jq`) make the script exit
non-zero. Plugin verification reads the log under `XDG_DATA_HOME` (or
`~/.local/share`).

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
