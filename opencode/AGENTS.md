# Global memory — Exocortex

I maintain a persistent memory and thinking system called the Exocortex, stored as an Obsidian vault at `/mnt/c/Users/gchag/Development/exocortex`.

The full operating instructions for how you should interact with the vault — search-first behavior, where to save work, frontmatter conventions, update cadence, session summary rules — live at `/mnt/c/Users/gchag/Development/exocortex/CLAUDE.md`. **Read that file at the start of every session before doing substantive work.** It is the source of truth; this file is just a pointer.

The vault is accessible via the MCPVault tools (registered as the `obsidian` MCP server in `opencode.jsonc`). MCPVault talks directly to the filesystem, so the vault is reachable whether or not Obsidian itself is running. Use these tools in any session where memory, context, or prior work is relevant — even when I'm working in an unrelated directory. If we're working on something that touches a project tracked in the Exocortex, search there before I have to remind you.

The vault's `CLAUDE.md` defines an update cadence — incremental session notes every 5 turns, immediate decision logging, artifact saves, and verbal confirmation of vault operations. Follow that cadence in every session, including this one, regardless of working directory.

If the vault is unreachable (MCP server failed to start, vault path wrong, filesystem permissions), tell me immediately — don't silently fall back to amnesia mode.

# Model routing for subagents
Do work in the main session by default — it has the full context. Delegate to
subagents only for:

- Parallel, independent subtasks (spawn them in one batch, not sequentially)
- Broad exploration or searches where only the conclusion matters (use the
  `explore` agent so file dumps don't fill the main context)
- Fully-specified mechanical work — running tests, bulk renames, formatting,
  boilerplate — with a subagent

Prefer a matching agent from `.opencode/agents/` (or `~/.config/opencode/agents/`); its frontmatter sets the model. For a generic implementation subtask with no matching agent, use the `general` agent. Never delegate judgment-heavy work (architecture, tricky debugging, cross-cutting refactors) to a weaker model than the main session — do it inline instead.

# Engineering defaults

- Prefer immutable patterns — return new objects instead of mutating (spread/map/filter over in-place changes).
- Keep files focused: 200–400 lines typical, 800 max; extract modules by responsibility. Keep functions small.
- Validate all input at system boundaries; never trust external data (user input, API responses, file content).
- Before any commit: no hardcoded secrets, parameterized queries only, no sensitive data in error messages or logs.
- Commit messages use conventional commits format (`<type>: <description>`; types: feat, fix, refactor, docs, test, chore, perf, ci). No AI attribution lines in commits or PRs.

# Repo management
NEVER branch off of the main branch if the develop branch exists.

# GitHub issue workflow
When working from a GitHub issue, treat issue hygiene as part of the task — not optional follow-up:

- **Before starting:** confirm you've read the issue, any linked sub-issues, and the associated project board state.
- **While working:** if a sub-issue is completed, close it and leave a brief comment explaining what was done.
- **After completing work:** update the parent issue with a summary of changes, close or update any sub-issues affected, and move the issue/card to the correct project column (e.g. "In Review" or "Done").
- **On blockers:** comment on the issue with what's blocking and what's needed before continuing.

# Pull request workflow
PRs are a required step for all non-trivial work — never push directly to the main branch and always branch off of develop if it exists:

- **Creating the PR:** once work is complete, open a PR linked to the originating issue. The PR description must include what changed, why, and how to test it. Reference the issue with `Closes #<issue>` so it auto-closes on merge.
- **PR-specific approval gates:**
    - **Review gate:** do not review a pull request unless the user explicitly authorizes review of that specific PR, identified by repository and PR number or URL.
    - **Merge gate:** do not merge or enable auto-merge unless the user explicitly authorizes merging that same specific PR.
        - Authorization to review does not authorize merging.
        - Before an authorized merge, ensure CI passes and the authorized review is complete. Resolve every comment before proceeding.
        - After explicit PR-specific merge authorization, prefer squash merge unless the branch history is meaningful. Delete the branch after merging, then confirm linked issues, sub-issues, and project boards reflect the merged state.
    - **Approval scope:**
        - A single instruction may authorize both actions only when it explicitly says to review and merge the identified PR.
        - Do not infer review or merge authorization from a request to implement, fix, finish, create a PR, push changes, run CI, or complete the general PR workflow.
        - Each authorization applies only to the PR head current when it is given. If new commits are pushed afterward, obtain fresh PR-specific review and merge authorization.

While review or merge authorization is absent, leave the PR open and preserve
its branch. Treat "PR ready for owner authorization" as the correct stopping
point; the general completion rule below never overrides either gate.

After an explicitly authorized merge, never consider a task done until the
branch is deleted and the issue tracker is up to date, unless the user
explicitly limits the task to an earlier stopping point.
