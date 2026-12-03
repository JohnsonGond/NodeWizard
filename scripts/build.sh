#!/usr/bin/env bash
# Build script: bundles src/*.sh into single-file nodewizard.sh + nodewizard.sh.sha256
# Usage:
#   ./scripts/build.sh          # Rebuild nodewizard.sh and nodewizard.sh.sha256
#   ./scripts/build.sh --check  # Verify nodewizard.sh & checksum match src/ (for CI)

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="${ROOT_DIR}/src"
OUT_FILE="${ROOT_DIR}/nodewizard.sh"
SHA_FILE="${ROOT_DIR}/nodewizard.sh.sha256"

build_to_file() {
    local target="$1"
    local -a modules=()
    while IFS= read -r f; do
        modules+=("$f")
    done < <(LC_ALL=C find "$SRC_DIR" -maxdepth 1 -type f -name '[0-9][0-9]-*.sh' | sort)

    if [[ ${#modules[@]} -eq 0 ]]; then
        echo "[ERR] No source modules found in ${SRC_DIR}" >&2
        exit 1
    fi

    : > "$target"
    local first=true
    for mod in "${modules[@]}"; do
        if [[ "$first" == "true" ]]; then
            cat "$mod" >> "$target"
            first=false
        else
            printf '\n' >> "$target"
            cat "$mod" >> "$target"
        fi
    done
    chmod +x "$target"
    bash -n "$target"
}

if [[ "${1:-}" == "--check" ]]; then
    tmp_dir=$(mktemp -d)
    trap 'rm -rf "$tmp_dir"' EXIT
    tmp_out="${tmp_dir}/nodewizard.sh"
    build_to_file "$tmp_out"

    if [[ ! -f "$OUT_FILE" ]]; then
        echo "[ERR] ${OUT_FILE} is missing. Run ./scripts/build.sh" >&2
        exit 1
    fi
    if ! diff -u "$OUT_FILE" "$tmp_out"; then
        echo "[ERR] nodewizard.sh is out of sync with src/. Run ./scripts/build.sh" >&2
        exit 1
    fi
    if [[ ! -f "$SHA_FILE" ]]; then
        echo "[ERR] ${SHA_FILE} is missing. Run ./scripts/build.sh" >&2
        exit 1
    fi
    (cd "$ROOT_DIR" && sha256sum -c "$SHA_FILE" >/dev/null) || {
        echo "[ERR] nodewizard.sh.sha256 mismatch. Run ./scripts/build.sh" >&2
        exit 1
    }
    echo "[OK] Build check passed: nodewizard.sh and nodewizard.sh.sha256 match src/"
    exit 0
fi

build_to_file "$OUT_FILE"
(cd "$ROOT_DIR" && sha256sum nodewizard.sh > "$SHA_FILE")
echo "[OK] Built $(basename "$OUT_FILE") ($(wc -l < "$OUT_FILE") lines) and $(basename "$SHA_FILE")"
