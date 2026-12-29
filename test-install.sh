#!/usr/bin/env bash
# Sandboxed tests for install.sh: fresh HOME, stubbed CLI, no network.
set -u

REPO_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0
FAIL=0
BASE_PATH="/usr/local/bin:/usr/bin:/bin"
SANDBOXES=()

cleanup() {
    local dir
    for dir in "${SANDBOXES[@]}"; do
        [[ -n "${dir}" ]] && rm -rf "${dir}"
    done
}
trap cleanup EXIT

pass() { PASS=$((PASS + 1)); echo "ok - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "not ok - $1"; }

assert_eq() { # expected actual message
    if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3 (expected [$1], got [$2])"; fi
}
assert_nonzero() { # rc message
    if [[ "$1" -ne 0 ]]; then pass "$2"; else fail "$2 (rc=0)"; fi
}
assert_file() { # path message
    if [[ -f "$1" ]]; then pass "$2"; else fail "$2 (missing $1)"; fi
}
assert_executable() { # path message
    if [[ -x "$1" ]]; then pass "$2"; else fail "$2 (not executable: $1)"; fi
}
assert_missing() { # path message
    if [[ ! -e "$1" ]]; then pass "$2"; else fail "$2 ($1 exists)"; fi
}
assert_contains() { # file pattern message
    if grep -q -- "$2" "$1" 2>/dev/null; then pass "$3"; else fail "$3 ($1 lacks '$2')"; fi
}
assert_not_contains() { # file pattern message
    if grep -q -- "$2" "$1" 2>/dev/null; then fail "$3 ($1 contains '$2')"; else pass "$3"; fi
}

write_stubs() {
    cat > "$STUB_DIR/opencode" <<'EOF'
#!/usr/bin/env bash
echo "opencode $*" >> "$STUB_LOG"
if [[ "${1:-}" == "api" && "${2:-}" == "get" ]]; then
    echo '{"location":{"directory":"."},"data":[]}'
    exit 0
fi
if [[ "${1:-}" == "--version" ]]; then echo "opencode v2.6.7"; exit 0; fi
exit 0
EOF
    cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "clone" ]]; then
    dest="${!#}"
    mkdir -p "$dest"
    cat > "$dest/install.sh" <<'INNER'
#!/usr/bin/env bash
echo "prompt-library $*" >> "$STUB_LOG"
touch "$STUB_MARK"
INNER
    chmod +x "$dest/install.sh"
fi
exit 0
EOF
    cat > "$STUB_DIR/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
out=""
prev=""
for arg in "$@"; do
    if [[ "$prev" == "-o" ]]; then out="$arg"; fi
    prev="$arg"
done
script="$(cat <<'INSTALL'
#!/usr/bin/env bash
mkdir -p "$HOME/.opencode/bin"
cat > "$HOME/.opencode/bin/opencode" <<'INNER'
#!/usr/bin/env bash
echo "opencode(v2) $*" >> "$STUB_LOG"
if [[ "${1:-}" == "api" ]]; then echo '{"data":[]}'; fi
exit 0
INNER
chmod +x "$HOME/.opencode/bin/opencode"
INSTALL
)"
if [[ -n "$out" ]]; then
    printf '%s\n' "$script" > "$out"
else
    printf '%s\n' "$script"
fi
EOF
    cat > "$STUB_DIR/cmd.exe" <<'EOF'
#!/usr/bin/env bash
echo "cmd.exe $*" >> "$STUB_LOG"
printf 'C:\\Users\\gchag\r\n'
EOF
    cat > "$STUB_DIR/wslpath" <<'EOF'
#!/usr/bin/env bash
echo "wslpath $*" >> "$STUB_LOG"
case "${1:-}" in
    'C:\Users\gchag') echo /mnt/c/Users/gchag ;;
    *) exit 1 ;;
esac
EOF
    chmod +x "$STUB_DIR/opencode" "$STUB_DIR/git" "$STUB_DIR/curl" \
        "$STUB_DIR/cmd.exe" "$STUB_DIR/wslpath"
}

make_sandbox() {
    SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/opencode-bootstrap-test.XXXXXX")"
    SANDBOXES+=("$SANDBOX")
    HOME_DIR="$SANDBOX/home"
    STUB_DIR="$SANDBOX/bin"
    TOOLS_DIR="$SANDBOX/system-bin"
    LOG="$SANDBOX/calls.log"
    MARK="$SANDBOX/prompt-library-ran"
    mkdir -p "$HOME_DIR" "$STUB_DIR" "$TOOLS_DIR" "$SANDBOX/repo/opencode"
    cp "$REPO_SRC/install.sh" "$SANDBOX/repo/install.sh"
    cp "$REPO_SRC/opencode/opencode.jsonc" "$REPO_SRC/opencode/AGENTS.md" "$SANDBOX/repo/opencode/"
    # Isolate the installer from host binaries (especially a real `opencode`).
    local cmd path
    for cmd in bash sh env dirname basename date cmp mkdir cp rm mv cat touch chmod grep find wc tr head tail mktemp jq sed; do
        path="$(PATH="$BASE_PATH" command -v "$cmd" 2>/dev/null || true)"
        if [[ -z "$path" ]]; then
            echo "ERROR: required test command not found on host: $cmd" >&2
            exit 1
        fi
        ln -s "$path" "$TOOLS_DIR/$cmd"
    done
    : > "$LOG"
    export STUB_LOG="$LOG" STUB_MARK="$MARK"
    write_stubs
}

run_install() {
    rm -f "$MARK"
    : > "$LOG"
    ( export HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" \
             XDG_DATA_HOME="$HOME_DIR/.local/share" \
             PATH="$STUB_DIR:$TOOLS_DIR" \
             DEVELOPMENT_DIR="$HOME_DIR/development" \
             PROMPT_LIBRARY_REPO="git@example.invalid:prompt-library.git" \
             PROMPT_LIBRARY_REF="" OPENCODE_INSTALL_URL="https://example.invalid/install" \
             PROMPT_LIBRARY_DIR="" ; \
      if [[ -n "${CUSTOM_PROMPT_LIBRARY_DIR:-}" ]]; then
          export PROMPT_LIBRARY_DIR="$CUSTOM_PROMPT_LIBRARY_DIR"
      fi; \
      if [[ -n "${CUSTOM_EXOCORTEX_PATH:-}" ]]; then
          export EXOCORTEX_PATH="$CUSTOM_EXOCORTEX_PATH"
      fi; \
      cd "$SANDBOX/repo" && bash ./install.sh "$@" ) > "$SANDBOX/out.log" 2>&1
    return $?
}

# --- 1. fresh install ---------------------------------------------------------
make_sandbox
run_install; rc=$?
assert_eq 0 "$rc" "fresh install exits 0"
assert_file "$HOME_DIR/.config/opencode/opencode.jsonc" "installs opencode.jsonc"
assert_file "$HOME_DIR/.config/opencode/AGENTS.md" "installs AGENTS.md"
assert_file "$MARK" "runs prompt-library installer"
assert_contains "$LOG" "prompt-library --all --tool opencode" "prompt-library invoked with --all --tool opencode"
assert_contains "$LOG" "git clone" "clones prompt-library when missing"
assert_contains "$LOG" "git clone --branch v1.0.0 --single-branch" "clones the pinned prompt-library release"
assert_contains "$LOG" "git@example.invalid:prompt-library.git" "clones the configured repository URL"
assert_contains "$LOG" "$HOME_DIR/development/prompt-library" "clones into the configured prompt-library directory"
assert_contains "$SANDBOX/out.log" "opencode CLI:" "reports opencode CLI version"
assert_contains "$HOME_DIR/.config/opencode/opencode.jsonc" "/mnt/c/Users/gchag/Development/exocortex" "renders the Exocortex path into opencode.jsonc"
assert_contains "$HOME_DIR/.config/opencode/opencode.jsonc" '"model": "openrouter/openrouter/auto"' "installs the OpenRouter auto-router as the default model"
assert_contains "$HOME_DIR/.config/opencode/AGENTS.md" "/mnt/c/Users/gchag/Development/exocortex/CLAUDE.md" "renders the Exocortex path into AGENTS.md"
assert_not_contains "$HOME_DIR/.config/opencode/AGENTS.md" "__EXOCORTEX_PATH__" "installed AGENTS.md has no placeholder"
assert_contains "$REPO_SRC/opencode/AGENTS.md" "__EXOCORTEX_PATH__" "repo template keeps the placeholder"
extra="$(find "$HOME_DIR/.config/opencode" -mindepth 1 -maxdepth 1 \
    ! -name 'opencode.jsonc' ! -name 'AGENTS.md' | wc -l | tr -d ' ')"
assert_eq 0 "$extra" "installs only the expected config files"
assert_missing "$HOME_DIR/.local/share/opencode" "does not write OpenCode state"
assert_contains "$SANDBOX/out.log" "verifying OpenCode configuration" "runs verification after install"
assert_contains "$SANDBOX/out.log" "/api/agent" "verify queries the agent API"
assert_contains "$LOG" "opencode api get /api/agent --param directory=" "verify calls the agent API"
assert_contains "$LOG" "opencode api get /api/skill" "verify calls the skill API"
assert_contains "$LOG" "opencode api get /api/command" "verify calls the command API"

# --- 2. re-run is a no-op -----------------------------------------------------
run_install; rc=$?
assert_eq 0 "$rc" "re-run exits 0"
backups="$(find "$HOME_DIR/.config/opencode" -name '*.backup.*' | wc -l | tr -d ' ')"
assert_eq 0 "$backups" "re-run leaves no backup files"
assert_not_contains "$LOG" "git clone" "re-run does not re-clone prompt-library"

# --- 3. drifted file is backed up before overwrite ----------------------------
printf '{ "model": "drifted" }\n' > "$HOME_DIR/.config/opencode/opencode.jsonc"
run_install; rc=$?
assert_eq 0 "$rc" "drift install exits 0"
backup="$(find "$HOME_DIR/.config/opencode" -name 'opencode.jsonc.backup.*' | head -1)"
if [[ -n "$backup" ]]; then pass "drifted file backed up"; else fail "drifted file backed up"; fi
if [[ -n "$backup" ]] && grep -q drifted "$backup"; then pass "backup keeps drifted content"; else fail "backup keeps drifted content"; fi
if grep -q '/mnt/c/Users/gchag/Development/exocortex' "$HOME_DIR/.config/opencode/opencode.jsonc" \
    && ! grep -q drifted "$HOME_DIR/.config/opencode/opencode.jsonc" \
    && ! grep -q '__EXOCORTEX_PATH__' "$HOME_DIR/.config/opencode/opencode.jsonc"; then
    pass "drifted file replaced by rendered repo version"
else
    fail "drifted file replaced by rendered repo version"
fi

# --- 4. --dry-run changes nothing ---------------------------------------------
make_sandbox
run_install --dry-run; rc=$?
assert_eq 0 "$rc" "--dry-run exits 0"
assert_missing "$HOME_DIR/.config/opencode/opencode.jsonc" "--dry-run does not write config"
assert_missing "$HOME_DIR/development/prompt-library" "--dry-run does not clone prompt-library"
assert_contains "$SANDBOX/out.log" "would install" "--dry-run reports would install"
assert_contains "$SANDBOX/out.log" "skipping verification (dry-run)" "--dry-run does not claim to verify"

# --- 5. missing CLI triggers the official installer ---------------------------
make_sandbox
rm -f "$STUB_DIR/opencode"            # imagine a fresh machine: no opencode on PATH
run_install; rc=$?
assert_eq 0 "$rc" "missing-CLI install exits 0"
assert_contains "$LOG" "--proto =https" "downloads the OpenCode installer over HTTPS only"
assert_contains "$LOG" "-fsSL" "downloads the OpenCode installer with curl"
assert_file "$HOME_DIR/.config/opencode/opencode.jsonc" "still installs config after CLI install"
assert_executable "$HOME_DIR/.opencode/bin/opencode" "CLI installed under ~/.opencode/bin"

# --- 6. CLI help and invalid options ------------------------------------------
make_sandbox
run_install --help; rc=$?
assert_eq 0 "$rc" "--help exits 0"
assert_contains "$SANDBOX/out.log" "Usage:" "--help prints usage"
assert_contains "$SANDBOX/out.log" "Environment:" "--help documents environment overrides"
run_install --bogus; rc=$?
assert_nonzero "$rc" "unknown option exits non-zero"
assert_contains "$SANDBOX/out.log" "unknown option" "unknown option prints an error"

# --- 7. invalid existing prompt-library directory -----------------------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
run_install; rc=$?
assert_nonzero "$rc" "invalid prompt-library directory exits non-zero"
assert_contains "$SANDBOX/out.log" "has no install.sh" "invalid prompt-library directory reports an error"

# --- 8. prompt-library installer failure propagates ---------------------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
printf '#!/usr/bin/env bash\nexit 1\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
run_install; rc=$?
assert_nonzero "$rc" "prompt-library installer failure propagates"

# --- 9. curl succeeds but CLI still missing on PATH ---------------------------
make_sandbox
rm -f "$STUB_DIR/opencode"
cat > "$STUB_DIR/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
out=""
prev=""
for arg in "$@"; do
    if [[ "$prev" == "-o" ]]; then out="$arg"; fi
    prev="$arg"
done
printf '#!/usr/bin/env bash\nexit 0\n' > "${out:-/dev/null}"
EOF
chmod +x "$STUB_DIR/curl"
run_install; rc=$?
assert_nonzero "$rc" "installer with no resulting CLI exits non-zero"
assert_contains "$SANDBOX/out.log" "not on PATH" "missing post-install CLI reports PATH error"

# --- 10. jq failure during verify is reported and fails the install ----------
make_sandbox
cat > "$STUB_DIR/jq" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$STUB_DIR/jq"
run_install; rc=$?
assert_nonzero "$rc" "jq failure during verify exits non-zero"
assert_contains "$SANDBOX/out.log" "invalid JSON response" "jq failure is reported as an invalid response"
assert_contains "$SANDBOX/out.log" "verification failed" "verify failure is reported in summary"

# --- 11. PROMPT_LIBRARY_DIR override ------------------------------------------
make_sandbox
CUSTOM_PROMPT_LIBRARY_DIR="$HOME_DIR/custom-pl"
run_install; rc=$?
unset CUSTOM_PROMPT_LIBRARY_DIR
assert_eq 0 "$rc" "custom PROMPT_LIBRARY_DIR exits 0"
assert_file "$HOME_DIR/custom-pl/install.sh" "custom PROMPT_LIBRARY_DIR is cloned"

# --- 12. custom prompt-library release ----------------------------------------
make_sandbox
run_install --prompt-library-ref v2.0.0; rc=$?
assert_eq 0 "$rc" "custom prompt-library ref exits 0"
assert_contains "$LOG" "git clone --branch v2.0.0 --single-branch" "clones the requested prompt-library release"

# --- 13. backup of drifted file respects symlinks -----------------------------
make_sandbox
mkdir -p "$HOME_DIR/.config/opencode" "$SANDBOX/dotfiles"
printf '{ "model": "dotfiles" }\n' > "$SANDBOX/dotfiles/opencode.jsonc"
ln -s "$SANDBOX/dotfiles/opencode.jsonc" "$HOME_DIR/.config/opencode/opencode.jsonc"
run_install; rc=$?
assert_eq 0 "$rc" "symlinked config install exits 0"
if [[ -L "$HOME_DIR/.config/opencode/opencode.jsonc" ]]; then
    fail "symlinked config is replaced with a regular file"
else
    pass "symlinked config is replaced with a regular file"
fi
if grep -q dotfiles "$SANDBOX/dotfiles/opencode.jsonc"; then
    pass "dotfiles source is left untouched"
else
    fail "dotfiles source is left untouched"
fi

# --- 14. git clone failure propagates -----------------------------------------
make_sandbox
cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "clone" ]]; then
    echo "fatal: could not read from remote repository" >&2
    exit 128
fi
exit 0
EOF
chmod +x "$STUB_DIR/git"
run_install; rc=$?
assert_nonzero "$rc" "git clone failure exits non-zero"
assert_missing "$HOME_DIR/development/prompt-library" "failed clone leaves no prompt-library directory"

# --- 15. --prompt-library-ref requires a non-option value ---------------------
make_sandbox
run_install --prompt-library-ref; rc=$?
assert_nonzero "$rc" "missing --prompt-library-ref value exits non-zero"
assert_contains "$SANDBOX/out.log" "requires a value" "missing ref value prints an error"
run_install --prompt-library-ref ""; rc=$?
assert_nonzero "$rc" "empty --prompt-library-ref value exits non-zero"
run_install --prompt-library-ref --dry-run; rc=$?
assert_nonzero "$rc" "--prompt-library-ref rejects a following flag"
assert_contains "$SANDBOX/out.log" "requires a value" "rejected flag value prints an error"

# --- 16. verify reports unreachable API as a failure --------------------------
make_sandbox
cat > "$STUB_DIR/opencode" <<'EOF'
#!/usr/bin/env bash
echo "opencode $*" >> "$STUB_LOG"
if [[ "${1:-}" == "--version" ]]; then echo "opencode v2.6.7"; exit 0; fi
if [[ "${1:-}" == "api" ]]; then echo "connection refused" >&2; exit 1; fi
exit 0
EOF
chmod +x "$STUB_DIR/opencode"
run_install; rc=$?
assert_nonzero "$rc" "unreachable API fails verification"
assert_contains "$SANDBOX/out.log" "not reachable" "unreachable API is reported"

# --- 17. verify fails closed when jq is unavailable ---------------------------
make_sandbox
rm -f "$TOOLS_DIR/jq"
run_install; rc=$?
assert_nonzero "$rc" "verify without jq exits non-zero"
assert_contains "$SANDBOX/out.log" "jq not found" "missing jq is reported"

# --- 18. plugin check uses XDG_DATA_HOME and reports absence ------------------
make_sandbox
mkdir -p "$HOME_DIR/.local/share/opencode/log"
printf 'loaded plugin block-ai-attribution\n' > "$HOME_DIR/.local/share/opencode/log/opencode.log"
run_install; rc=$?
assert_eq 0 "$rc" "install with plugin log exits 0"
assert_contains "$SANDBOX/out.log" "plugin block-ai-attribution: loaded" "plugin load is detected from the log"
make_sandbox
run_install; rc=$?
assert_eq 0 "$rc" "install without plugin log exits 0"
assert_contains "$SANDBOX/out.log" "plugin block-ai-attribution: not confirmed" "missing plugin log is reported"

# --- 19. dry-run covers drift, existing prompt-library, and missing CLI -------
make_sandbox
mkdir -p "$HOME_DIR/.config/opencode" "$HOME_DIR/development/prompt-library"
printf '{ "model": "drifted" }\n' > "$HOME_DIR/.config/opencode/opencode.jsonc"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
rm -f "$STUB_DIR/opencode"
run_install --dry-run; rc=$?
assert_eq 0 "$rc" "complex --dry-run exits 0"
assert_contains "$SANDBOX/out.log" "would back up" "--dry-run reports backup of drifted file"
assert_contains "$SANDBOX/out.log" "would run: curl --proto" "--dry-run reports CLI installer"
assert_contains "$SANDBOX/out.log" "would run: .*prompt-library/install.sh --all --tool opencode" "--dry-run reports prompt-library installer"
assert_contains "$HOME_DIR/.config/opencode/opencode.jsonc" "drifted" "--dry-run leaves drifted config untouched"
assert_missing "$HOME_DIR/.local/share/opencode" "--dry-run does not create state dir"

# --- 20. missing git prerequisite is reported ---------------------------------
make_sandbox
rm -f "$STUB_DIR/git" "$TOOLS_DIR/git"
run_install; rc=$?
assert_nonzero "$rc" "missing git exits non-zero"
assert_contains "$SANDBOX/out.log" "required command not found: git" "missing git is reported"

# --- 21. existing prompt-library checkout warns on ref mismatch ---------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "-C" && "${3:-}" == "describe" ]]; then echo "v0.9.0"; exit 0; fi
exit 0
EOF
chmod +x "$STUB_DIR/git"
run_install --prompt-library-ref v2.0.0; rc=$?
assert_eq 0 "$rc" "reused checkout with mismatched ref exits 0"
assert_contains "$SANDBOX/out.log" "WARNING: existing checkout is at v0.9.0" "ref mismatch on reused checkout warns"

# --- 22. reused checkout with matching ref does not warn ----------------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "-C" && "${3:-}" == "describe" ]]; then echo "v1.0.0"; exit 0; fi
exit 0
EOF
chmod +x "$STUB_DIR/git"
run_install; rc=$?
assert_eq 0 "$rc" "reused checkout with matching ref exits 0"
assert_not_contains "$SANDBOX/out.log" "WARNING: existing checkout" "matching ref on reused checkout does not warn"

# --- 23. reused checkout that is not a git repository is rejected -------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "-C" && "${3:-}" == "rev-parse" ]]; then exit 128; fi
exit 0
EOF
chmod +x "$STUB_DIR/git"
run_install; rc=$?
assert_nonzero "$rc" "non-git prompt-library directory exits non-zero"
assert_contains "$SANDBOX/out.log" "is not a git checkout" "non-git prompt-library directory reports an error"

# --- 24. reused checkout with no exact tag warns ------------------------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "-C" && "${3:-}" == "describe" ]]; then exit 128; fi
exit 0
EOF
chmod +x "$STUB_DIR/git"
run_install; rc=$?
assert_eq 0 "$rc" "untagged reused checkout exits 0"
assert_contains "$SANDBOX/out.log" "has no exact tag" "untagged reused checkout warns"

# --- 25. clone producing an incomplete checkout fails -------------------------
make_sandbox
cat > "$STUB_DIR/git" <<'EOF'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_LOG"
if [[ "${1:-}" == "clone" ]]; then
    dest="${!#}"
    mkdir -p "$dest"
fi
exit 0
EOF
chmod +x "$STUB_DIR/git"
run_install; rc=$?
assert_nonzero "$rc" "incomplete cloned checkout exits non-zero"
assert_contains "$SANDBOX/out.log" "install incomplete" "incomplete cloned checkout reports an error"

# --- 26. malformed verify JSON is reported ------------------------------------
make_sandbox
cat > "$STUB_DIR/opencode" <<'EOF'
#!/usr/bin/env bash
echo "opencode $*" >> "$STUB_LOG"
if [[ "${1:-}" == "--version" ]]; then echo "opencode v2.6.7"; exit 0; fi
if [[ "${1:-}" == "api" ]]; then echo "not-json"; exit 0; fi
exit 0
EOF
chmod +x "$STUB_DIR/opencode"
run_install; rc=$?
assert_nonzero "$rc" "malformed verify JSON exits non-zero"
assert_contains "$SANDBOX/out.log" "invalid JSON response" "malformed verify JSON is reported"

# --- 27. OpenCode CLI installation failure branches ---------------------------
make_sandbox
rm -f "$STUB_DIR/opencode" "$STUB_DIR/curl" "$TOOLS_DIR/curl"
run_install; rc=$?
assert_nonzero "$rc" "missing curl during CLI install exits non-zero"
assert_contains "$SANDBOX/out.log" "required command not found: curl" "missing curl is reported"

make_sandbox
rm -f "$STUB_DIR/opencode"
cat > "$STUB_DIR/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
exit 1
EOF
chmod +x "$STUB_DIR/curl"
run_install; rc=$?
assert_nonzero "$rc" "failed installer download exits non-zero"
assert_contains "$SANDBOX/out.log" "failed to download the OpenCode installer" "failed download is reported"

make_sandbox
rm -f "$STUB_DIR/opencode"
cat > "$STUB_DIR/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
out=""
prev=""
for arg in "$@"; do
    if [[ "$prev" == "-o" ]]; then out="$arg"; fi
    prev="$arg"
done
: > "${out:-/dev/null}"
EOF
chmod +x "$STUB_DIR/curl"
run_install; rc=$?
assert_nonzero "$rc" "empty installer download exits non-zero"
assert_contains "$SANDBOX/out.log" "installer is empty" "empty download is reported"

make_sandbox
rm -f "$STUB_DIR/opencode"
cat > "$STUB_DIR/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
out=""
prev=""
for arg in "$@"; do
    if [[ "$prev" == "-o" ]]; then out="$arg"; fi
    prev="$arg"
done
printf '#!/usr/bin/env bash\nexit 1\n' > "${out:-/dev/null}"
EOF
chmod +x "$STUB_DIR/curl"
run_install; rc=$?
assert_nonzero "$rc" "failing installer script exits non-zero"
assert_contains "$SANDBOX/out.log" "OpenCode installer failed" "failing installer script is reported"

make_sandbox
cat > "$STUB_DIR/opencode" <<'EOF'
#!/usr/bin/env bash
echo "opencode $*" >> "$STUB_LOG"
if [[ "${1:-}" == "--version" ]]; then echo "version failed" >&2; exit 1; fi
exit 0
EOF
chmod +x "$STUB_DIR/opencode"
run_install; rc=$?
assert_nonzero "$rc" "opencode --version failure exits non-zero"
assert_contains "$SANDBOX/out.log" "opencode --version failed" "version failure is reported"

# --- 28. EXOCORTEX_PATH override wins over cmd.exe/wslpath --------------------
make_sandbox
CUSTOM_EXOCORTEX_PATH="/custom/vault"
run_install; rc=$?
unset CUSTOM_EXOCORTEX_PATH
assert_eq 0 "$rc" "EXOCORTEX_PATH override exits 0"
assert_contains "$HOME_DIR/.config/opencode/opencode.jsonc" "/custom/vault" "override is rendered into opencode.jsonc"
assert_contains "$HOME_DIR/.config/opencode/AGENTS.md" "/custom/vault/CLAUDE.md" "override is rendered into AGENTS.md"
assert_not_contains "$LOG" "cmd.exe" "override skips cmd.exe resolution"

# --- 29. missing cmd.exe/wslpath fails with guidance --------------------------
make_sandbox
rm -f "$STUB_DIR/cmd.exe" "$STUB_DIR/wslpath"
run_install; rc=$?
assert_nonzero "$rc" "missing path resolver exits non-zero"
assert_contains "$SANDBOX/out.log" "set EXOCORTEX_PATH" "missing path resolver suggests EXOCORTEX_PATH"

# --- 30. unresolvable USERPROFILE fails closed --------------------------------
make_sandbox
cat > "$STUB_DIR/cmd.exe" <<'EOF'
#!/usr/bin/env bash
echo "cmd.exe $*" >> "$STUB_LOG"
printf '%%USERPROFILE%%\r\n'
EOF
chmod +x "$STUB_DIR/cmd.exe"
run_install; rc=$?
assert_nonzero "$rc" "literal USERPROFILE exits non-zero"
assert_contains "$SANDBOX/out.log" "could not determine the Windows user profile" "literal USERPROFILE is reported"

echo
echo "passed ${PASS}, failed ${FAIL}"
[[ $FAIL -eq 0 ]]
