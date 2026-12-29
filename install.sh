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
EXOCORTEX_PATH="${EXOCORTEX_PATH:-}"
DRY_RUN=0
RENDER_DIR=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Installs the OpenCode global config from this repo:
  ${REPO_DIR}/opencode/opencode.jsonc -> ${CONFIG_DIR}/opencode.jsonc
  ${REPO_DIR}/opencode/AGENTS.md      -> ${CONFIG_DIR}/AGENTS.md

Then ensures ${PROMPT_LIBRARY_DIR} exists (cloning release ${PROMPT_LIBRARY_REF}
if missing; reusing an existing checkout as-is) and runs its OpenCode installer
(agents, commands, skills, plugins).

Options:
  --prompt-library-ref REF  clone prompt-library at REF when missing (default: ${PROMPT_LIBRARY_REF})
  --dry-run                 print what would change without changing anything
  -h, --help                show this help

Environment:
  DEVELOPMENT_DIR           parent directory for prompt-library (default: ${HOME}/development)
  PROMPT_LIBRARY_DIR        prompt-library checkout path (default: ${DEVELOPMENT_DIR}/prompt-library)
  PROMPT_LIBRARY_REPO       prompt-library git URL (default: ${PROMPT_LIBRARY_REPO})
  PROMPT_LIBRARY_REF        release to clone (default: ${PROMPT_LIBRARY_REF})
  OPENCODE_INSTALL_URL      OpenCode installer URL (default: ${OPENCODE_INSTALL_URL})
  EXOCORTEX_PATH            Exocortex vault path override (default: %USERPROFILE%\\Development\\exocortex via cmd.exe/wslpath)
  XDG_CONFIG_HOME           config base directory (default: ${HOME}/.config)
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --dry-run) DRY_RUN=1 ;;
            --prompt-library-ref)
                if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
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

resolve_exocortex_path() {
    if [[ -n "${EXOCORTEX_PATH}" ]]; then
        printf '%s\n' "${EXOCORTEX_PATH}"
        return 0
    fi
    if ! command -v cmd.exe >/dev/null 2>&1 || ! command -v wslpath >/dev/null 2>&1; then
        echo "ERROR: cannot resolve the Exocortex path (need cmd.exe and wslpath); set EXOCORTEX_PATH." >&2
        return 1
    fi
    local win_profile wsl_profile
    win_profile="$(cmd.exe /c echo %USERPROFILE% 2>/dev/null | tr -d '\r')"
    if [[ -z "${win_profile}" || "${win_profile}" == *'%USERPROFILE%'* ]]; then
        echo "ERROR: could not determine the Windows user profile; set EXOCORTEX_PATH." >&2
        return 1
    fi
    if ! wsl_profile="$(wslpath "${win_profile}" 2>/dev/null)"; then
        echo "ERROR: wslpath could not convert ${win_profile}; set EXOCORTEX_PATH." >&2
        return 1
    fi
    printf '%s/Development/exocortex\n' "${wsl_profile}"
}

render_template() { # src out
    local src="$1" out="$2" escaped
    escaped="${EXOCORTEX_PATH//\\/\\\\}"
    escaped="${escaped//&/\\&}"
    escaped="${escaped//|/\\|}"
    sed "s|__EXOCORTEX_PATH__|${escaped}|g" "${src}" > "${out}"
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
    # Stage then rename: replaces symlinks rather than writing through them,
    # and avoids leaving the destination missing if the copy fails.
    local tmp="${dest}.new.$$"
    if ! cp "$src" "$tmp"; then
        rm -f "$tmp"
        echo "ERROR: failed to stage ${dest}" >&2
        return 1
    fi
    if ! mv -f "$tmp" "$dest"; then
        rm -f "$tmp"
        echo "ERROR: failed to install ${dest}" >&2
        return 1
    fi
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
        echo "would run: curl --proto '=https' -fsSL ${OPENCODE_INSTALL_URL} | bash"
        return 0
    fi
    require_cmd curl
    local installer
    installer="$(mktemp)"
    if ! curl --proto '=https' --tlsv1.2 -fsSL "${OPENCODE_INSTALL_URL}" -o "${installer}"; then
        rm -f "${installer}"
        echo "ERROR: failed to download the OpenCode installer from ${OPENCODE_INSTALL_URL}" >&2
        exit 1
    fi
    if [[ ! -s "${installer}" ]]; then
        rm -f "${installer}"
        echo "ERROR: downloaded OpenCode installer is empty (${OPENCODE_INSTALL_URL})" >&2
        exit 1
    fi
    if ! bash "${installer}"; then
        rm -f "${installer}"
        echo "ERROR: OpenCode installer failed (${OPENCODE_INSTALL_URL})" >&2
        exit 1
    fi
    rm -f "${installer}"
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
        if [[ ! -f "${PROMPT_LIBRARY_DIR}/install.sh" ]]; then
            echo "ERROR: ${PROMPT_LIBRARY_DIR} exists but has no install.sh; refusing to reuse it." >&2
            return 1
        fi
        if ! git -C "${PROMPT_LIBRARY_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
            echo "ERROR: ${PROMPT_LIBRARY_DIR} is not a git checkout; refusing to reuse it." >&2
            return 1
        fi
        echo "reusing ${PROMPT_LIBRARY_DIR}"
        local current
        if current="$(git -C "${PROMPT_LIBRARY_DIR}" describe --tags --exact-match 2>/dev/null)"; then
            if [[ -n "${PROMPT_LIBRARY_REF}" && "${current}" != "${PROMPT_LIBRARY_REF}" ]]; then
                echo "WARNING: existing checkout is at ${current}, not requested ${PROMPT_LIBRARY_REF}; reusing as-is." >&2
            fi
        else
            echo "WARNING: existing checkout at ${PROMPT_LIBRARY_DIR} has no exact tag; reusing as-is (requested ${PROMPT_LIBRARY_REF:-any})." >&2
        fi
        return 0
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
        echo "skipping verification (dry-run)"
        return 0
    fi
    echo "verifying OpenCode configuration..."
    if ! command -v jq >/dev/null 2>&1; then
        echo "  cannot validate API responses (jq not found)" >&2
        return 1
    fi
    local failed=0 ep json n
    for ep in "/api/agent" "/api/skill" "/api/command"; do
        local -a args=(api get "${ep}")
        if [[ "${ep}" == "/api/agent" ]]; then
            args+=(--param "directory=${REPO_DIR}")
        fi
        if json="$(opencode "${args[@]}" 2>&1)"; then
            if n="$(printf '%s' "${json}" | jq -er 'if (.data | type) == "array" then (.data | length) else empty end' 2>/dev/null)"; then
                echo "  ${ep}: ${n} loaded"
            else
                echo "  ${ep}: invalid JSON response" >&2
                failed=1
            fi
        else
            echo "  ${ep}: not reachable (is the OpenCode service running?): ${json}" >&2
            failed=1
        fi
    done
    local data_dir="${XDG_DATA_HOME:-${HOME}/.local/share}"
    local log="${data_dir}/opencode/log/opencode.log"
    if [[ -f "${log}" ]] && grep -q 'block-ai-attribution' "${log}"; then
        echo "  plugin block-ai-attribution: loaded"
    else
        echo "  plugin block-ai-attribution: not confirmed (no evidence in ${log})" >&2
    fi
    return "${failed}"
}

main() {
    parse_args "$@"
    require_cmd git
    if ! command -v npx >/dev/null 2>&1; then
        echo "WARNING: npx not found; the obsidian MCP server needs it (install Node.js)" >&2
    fi

    EXOCORTEX_PATH="$(resolve_exocortex_path)"

    echo "OpenCode bootstrap"
    echo "  config dir:     ${CONFIG_DIR}"
    echo "  prompt-library: ${PROMPT_LIBRARY_DIR}"
    echo "  exocortex:      ${EXOCORTEX_PATH}"

    ensure_opencode_cli

    RENDER_DIR="$(mktemp -d)"
    trap 'rm -rf "${RENDER_DIR}"' EXIT
    render_template "${REPO_DIR}/opencode/opencode.jsonc" "${RENDER_DIR}/opencode.jsonc"
    render_template "${REPO_DIR}/opencode/AGENTS.md" "${RENDER_DIR}/AGENTS.md"
    install_file "${RENDER_DIR}/opencode.jsonc" "${CONFIG_DIR}/opencode.jsonc"
    install_file "${RENDER_DIR}/AGENTS.md" "${CONFIG_DIR}/AGENTS.md"

    ensure_prompt_library
    install_prompt_library

    if ! verify; then
        echo "ERROR: verification failed; files were installed but OpenCode did not report healthy." >&2
        exit 1
    fi
    echo "done"
}

main "$@"
