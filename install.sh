#!/usr/bin/env bash
# Bootstrap a machine's global OpenCode setup from this repo.
# Safe to re-run: existing files that differ are backed up with a timestamp suffix.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/opencode"
STAMP="$(date +%Y%m%d-%H%M%S)"
DEVELOPMENT_DIR="${DEVELOPMENT_DIR:-${HOME}/development}"
PROMPT_LIBRARY_REPO="${PROMPT_LIBRARY_REPO:-git@github.com:gchagan36/prompt-library.git}"
PROMPT_LIBRARY_DIR="${PROMPT_LIBRARY_DIR:-${DEVELOPMENT_DIR}/prompt-library}"
PROMPT_LIBRARY_REF="${PROMPT_LIBRARY_REF:-v1.0.0}"
OPENCODE_INSTALL_URL="${OPENCODE_INSTALL_URL:-https://opencode.ai/v2/install}"
DRY_RUN=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Installs the OpenCode global config from this repo:
  ${REPO_DIR}/opencode/opencode.jsonc -> ${CONFIG_DIR}/opencode.jsonc
  ${REPO_DIR}/opencode/AGENTS.md      -> ${CONFIG_DIR}/AGENTS.md

Then ensures ${PROMPT_LIBRARY_DIR} exists at release ${PROMPT_LIBRARY_REF}
and runs its OpenCode installer (agents, commands, skills, plugins).

Options:
  --prompt-library-ref REF  clone prompt-library at REF (default: ${PROMPT_LIBRARY_REF})
  --dry-run                 print what would change without changing anything
  -h, --help                show this help
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --dry-run) DRY_RUN=1 ;;
            --prompt-library-ref)
                if [[ $# -lt 2 || -z "$2" ]]; then
                    echo "ERROR: --prompt-library-ref requires a value" >&2
                    exit 1
                fi
                PROMPT_LIBRARY_REF="$2"
                shift
                ;;
            -h|--help) usage; exit 0 ;;
            *) echo "unknown option: $1 (see --help)" >&2; exit 1 ;;
        esac
        shift
    done
}

require_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "ERROR: required command not found: $1" >&2
        exit 1
    fi
}

install_file() {
    local src="$1" dest="$2"
    if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
        echo "unchanged ${dest}"
        return 0
    fi
    if [[ $DRY_RUN == 1 ]]; then
        if [[ -f "$dest" ]]; then
            echo "would back up ${dest} -> ${dest}.backup.${STAMP}"
        fi
        echo "would install ${dest}"
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    if [[ -f "$dest" ]]; then
        cp "$dest" "${dest}.backup.${STAMP}"
        echo "backed up ${dest} -> ${dest}.backup.${STAMP}"
    fi
    # Replace symlinks rather than writing through them into a dotfiles checkout.
    rm -f "$dest"
    cp "$src" "$dest"
    echo "installed ${dest}"
}

report_opencode_version() {
    local version
    if version="$(opencode --version 2>&1)"; then
        echo "opencode CLI: ${version}"
    else
        echo "ERROR: opencode --version failed: ${version}" >&2
        return 1
    fi
}

ensure_opencode_cli() {
    if command -v opencode >/dev/null 2>&1; then
        report_opencode_version
        return 0
    fi
    echo "opencode CLI not found; installing from ${OPENCODE_INSTALL_URL}..."
    if [[ $DRY_RUN == 1 ]]; then
        echo "would run: curl -fsSL ${OPENCODE_INSTALL_URL} | bash"
        return 0
    fi
    curl -fsSL "${OPENCODE_INSTALL_URL}" | bash
    export PATH="${HOME}/.opencode/bin:${PATH}"
    if ! command -v opencode >/dev/null 2>&1; then
        echo "ERROR: opencode was installed but is not on PATH." >&2
        echo "Add ${HOME}/.opencode/bin to PATH and re-run." >&2
        exit 1
    fi
    report_opencode_version
}

ensure_prompt_library() {
    if [[ -d "${PROMPT_LIBRARY_DIR}" ]]; then
        if [[ -f "${PROMPT_LIBRARY_DIR}/install.sh" ]]; then
            echo "reusing ${PROMPT_LIBRARY_DIR}"
            return 0
        fi
        echo "ERROR: ${PROMPT_LIBRARY_DIR} exists but has no install.sh; refusing to reuse it." >&2
        return 1
    fi
    if [[ $DRY_RUN == 1 ]]; then
        echo "would clone ${PROMPT_LIBRARY_REPO} (${PROMPT_LIBRARY_REF}) -> ${PROMPT_LIBRARY_DIR}"
        return 0
    fi
    mkdir -p "$(dirname "${PROMPT_LIBRARY_DIR}")"
    git clone --branch "${PROMPT_LIBRARY_REF}" --single-branch \
        "${PROMPT_LIBRARY_REPO}" "${PROMPT_LIBRARY_DIR}"
}

install_prompt_library() {
    if [[ $DRY_RUN == 1 ]]; then
        echo "would run: ${PROMPT_LIBRARY_DIR}/install.sh --all --tool opencode"
        return 0
    fi
    if [[ ! -f "${PROMPT_LIBRARY_DIR}/install.sh" ]]; then
        echo "ERROR: ${PROMPT_LIBRARY_DIR}/install.sh not found; prompt-library install incomplete." >&2
        return 1
    fi
    echo "installing prompt-library agents, commands, skills and plugin for OpenCode..."
    (cd "${PROMPT_LIBRARY_DIR}" && ./install.sh --all --tool opencode)
}

verify() {
    if [[ $DRY_RUN == 1 ]]; then
        return 0
    fi
    if ! command -v opencode >/dev/null 2>&1; then
        echo "opencode CLI unavailable; skipping verification"
        return 0
    fi
    echo "verifying OpenCode configuration..."
    local ep json n
    for ep in "/api/agent?directory=${REPO_DIR}" "/api/skill" "/api/command"; do
        if json="$(opencode api get "${ep}" 2>/dev/null)"; then
            if command -v jq >/dev/null 2>&1; then
                if n="$(printf '%s' "$json" | jq -er 'if (.data | type) == "array" then (.data | length) else empty end' 2>/dev/null)"; then
                    echo "  ${ep}: ${n} loaded"
                else
                    echo "  ${ep}: invalid JSON response" >&2
                fi
            else
                echo "  ${ep}: loaded"
            fi
        else
            echo "  ${ep}: not reachable (is the OpenCode service running?)"
        fi
    done
    local log="${HOME}/.local/share/opencode/log/opencode.log"
    if [[ -f "${log}" ]] && grep -q 'block-ai-attribution' "${log}"; then
        echo "  plugin block-ai-attribution: loaded"
    fi
}

main() {
    parse_args "$@"
    require_cmd git
    if ! command -v npx >/dev/null 2>&1; then
        echo "WARNING: npx not found; the obsidian MCP server needs it (install Node.js)" >&2
    fi

    echo "OpenCode bootstrap"
    echo "  config dir:     ${CONFIG_DIR}"
    echo "  prompt-library: ${PROMPT_LIBRARY_DIR}"

    ensure_opencode_cli

    install_file "${REPO_DIR}/opencode/opencode.jsonc" "${CONFIG_DIR}/opencode.jsonc"
    install_file "${REPO_DIR}/opencode/AGENTS.md" "${CONFIG_DIR}/AGENTS.md"

    ensure_prompt_library
    install_prompt_library

    verify
    echo "done"
}

main "$@"
