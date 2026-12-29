#!/usr/bin/env bash
# Sandboxed tests for install.sh: fresh HOME, stubbed CLI, no network.
set -u

REPO_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0
FAIL=0
BASE_PATH="/usr/local/bin:/usr/bin:/bin"

pass() { PASS=$((PASS + 1)); echo "ok - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "not ok - $1"; }

assert_eq() { # expected actual message
    if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3 (expected [$1], got [$2])"; fi
}
assert_file() { # path message
    if [[ -f "$1" ]]; then pass "$2"; else fail "$2 (missing $1)"; fi
}
assert_missing() { # path message
    if [[ ! -e "$1" ]]; then pass "$2"; else fail "$2 ($1 exists)"; fi
}
assert_contains() { # file pattern message
    if grep -q -- "$2" "$1" 2>/dev/null; then pass "$3"; else fail "$3 ($1 lacks '$2')"; fi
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
cat <<'INSTALL'
#!/usr/bin/env bash
mkdir -p "$HOME/.opencode/bin"
printf '#!/usr/bin/env bash\necho "opencode(v2) $*" >> "$STUB_LOG"\nexit 0\n' > "$HOME/.opencode/bin/opencode"
chmod +x "$HOME/.opencode/bin/opencode"
INSTALL
EOF
    chmod +x "$STUB_DIR/opencode" "$STUB_DIR/git" "$STUB_DIR/curl"
}

make_sandbox() {
    SANDBOX="$(mktemp -d)"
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
    for cmd in bash sh env dirname basename date cmp mkdir cp rm cat touch chmod grep find wc tr head tail mktemp jq; do
        path="$(PATH="$BASE_PATH" command -v "$cmd" 2>/dev/null || true)"
        [[ -n "$path" ]] && ln -s "$path" "$TOOLS_DIR/$cmd"
    done
    : > "$LOG"
    export STUB_LOG="$LOG" STUB_MARK="$MARK"
    write_stubs
}

run_install() {
    rm -f "$MARK"
    ( export HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" \
             PATH="$STUB_DIR:$TOOLS_DIR" \
             DEVELOPMENT_DIR="$HOME_DIR/development"; \
      if [[ -n "${CUSTOM_PROMPT_LIBRARY_DIR:-}" ]]; then
          export PROMPT_LIBRARY_DIR="$CUSTOM_PROMPT_LIBRARY_DIR"
      fi; \
      cd "$SANDBOX/repo" && bash ./install.sh "$@" ) > "$SANDBOX/out.log" 2>&1
    local rc=$?
    OUT="$(cat "$SANDBOX/out.log")"
    return $rc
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
assert_missing "$HOME_DIR/.config/opencode/service.json" "does not write service.json"
assert_missing "$HOME_DIR/.local/share/opencode" "does not write OpenCode state"
assert_contains "$SANDBOX/out.log" "verifying OpenCode configuration" "runs verification after install"
assert_contains "$SANDBOX/out.log" "/api/agent" "verify queries the agent API"

# --- 2. re-run is a no-op -----------------------------------------------------
cp "$LOG" "$SANDBOX/calls-before.log"
run_install; rc=$?
assert_eq 0 "$rc" "re-run exits 0"
backups="$(find "$HOME_DIR/.config/opencode" -name '*.backup.*' | wc -l | tr -d ' ')"
assert_eq 0 "$backups" "re-run leaves no backup files"
assert_eq "$(grep -c 'git clone' "$LOG")" "$(grep -c 'git clone' "$SANDBOX/calls-before.log")" "re-run does not re-clone prompt-library"

# --- 3. drifted file is backed up before overwrite ----------------------------
printf '{ "model": "drifted" }\n' > "$HOME_DIR/.config/opencode/opencode.jsonc"
run_install; rc=$?
assert_eq 0 "$rc" "drift install exits 0"
backup="$(find "$HOME_DIR/.config/opencode" -name 'opencode.jsonc.backup.*' | head -1)"
if [[ -n "$backup" ]]; then pass "drifted file backed up"; else fail "drifted file backed up"; fi
if [[ -n "$backup" ]] && grep -q drifted "$backup"; then pass "backup keeps drifted content"; else fail "backup keeps drifted content"; fi
if cmp -s "$SANDBOX/repo/opencode/opencode.jsonc" "$HOME_DIR/.config/opencode/opencode.jsonc"; then
    pass "drifted file replaced by repo version"
else
    fail "drifted file replaced by repo version"
fi

# --- 4. --dry-run changes nothing ---------------------------------------------
make_sandbox
run_install --dry-run; rc=$?
assert_eq 0 "$rc" "--dry-run exits 0"
assert_missing "$HOME_DIR/.config/opencode/opencode.jsonc" "--dry-run does not write config"
assert_missing "$HOME_DIR/development/prompt-library" "--dry-run does not clone prompt-library"
if grep -q "would install" "$SANDBOX/out.log"; then pass "--dry-run reports would install"; else fail "--dry-run reports would install"; fi

# --- 5. missing CLI triggers the official installer ---------------------------
make_sandbox
rm -f "$STUB_DIR/opencode"            # imagine a fresh machine: no opencode on PATH
run_install; rc=$?
assert_eq 0 "$rc" "missing-CLI install exits 0"
assert_contains "$LOG" "curl -fsSL" "runs the OpenCode installer when CLI is missing"
assert_file "$HOME_DIR/.config/opencode/opencode.jsonc" "still installs config after CLI install"
if [[ -x "$HOME_DIR/.opencode/bin/opencode" ]]; then pass "CLI installed under ~/.opencode/bin"; else fail "CLI installed under ~/.opencode/bin"; fi

# --- 6. CLI help and invalid options ------------------------------------------
make_sandbox
run_install --help; rc=$?
assert_eq 0 "$rc" "--help exits 0"
assert_contains "$SANDBOX/out.log" "Usage:" "--help prints usage"
run_install --bogus; rc=$?
if [[ $rc -ne 0 ]]; then pass "unknown option exits non-zero"; else fail "unknown option exits non-zero"; fi
assert_contains "$SANDBOX/out.log" "unknown option" "unknown option prints an error"

# --- 7. invalid existing prompt-library directory -----------------------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
run_install; rc=$?
if [[ $rc -ne 0 ]]; then pass "invalid prompt-library directory exits non-zero"; else fail "invalid prompt-library directory exits non-zero"; fi
assert_contains "$SANDBOX/out.log" "has no install.sh" "invalid prompt-library directory reports an error"

# --- 8. prompt-library installer failure propagates ---------------------------
make_sandbox
mkdir -p "$HOME_DIR/development/prompt-library"
printf '#!/usr/bin/env bash\nexit 1\n' > "$HOME_DIR/development/prompt-library/install.sh"
chmod +x "$HOME_DIR/development/prompt-library/install.sh"
run_install; rc=$?
if [[ $rc -ne 0 ]]; then pass "prompt-library installer failure propagates"; else fail "prompt-library installer failure propagates"; fi

# --- 9. curl succeeds but CLI still missing on PATH ---------------------------
make_sandbox
rm -f "$STUB_DIR/opencode"
cat > "$STUB_DIR/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
echo '#!/usr/bin/env bash'
echo 'exit 0'
EOF
chmod +x "$STUB_DIR/curl"
run_install; rc=$?
if [[ $rc -ne 0 ]]; then pass "installer with no resulting CLI exits non-zero"; else fail "installer with no resulting CLI exits non-zero"; fi
assert_contains "$SANDBOX/out.log" "not on PATH" "missing post-install CLI reports PATH error"

# --- 10. malformed verify JSON is not reported as loaded ----------------------
make_sandbox
cat > "$STUB_DIR/jq" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$STUB_DIR/jq"
run_install; rc=$?
assert_eq 0 "$rc" "malformed verify JSON still exits 0"
assert_contains "$SANDBOX/out.log" "invalid JSON response" "malformed verify JSON is reported"

# --- 11. PROMPT_LIBRARY_DIR override ------------------------------------------
make_sandbox
CUSTOM_PROMPT_LIBRARY_DIR="$HOME_DIR/custom-pl"
run_install; rc=$?
unset CUSTOM_PROMPT_LIBRARY_DIR
assert_eq 0 "$rc" "custom PROMPT_LIBRARY_DIR exits 0"
assert_file "$HOME_DIR/custom-pl/install.sh" "custom PROMPT_LIBRARY_DIR is cloned"

# --- 11b. custom prompt-library release ---------------------------------------
make_sandbox
run_install --prompt-library-ref v2.0.0; rc=$?
assert_eq 0 "$rc" "custom prompt-library ref exits 0"
assert_contains "$LOG" "git clone --branch v2.0.0 --single-branch" "clones the requested prompt-library release"

# --- 12. backup of drifted file respects symlinks -----------------------------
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

echo
echo "passed ${PASS}, failed ${FAIL}"
[[ $FAIL -eq 0 ]]
