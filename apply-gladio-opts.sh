#!/usr/bin/env bash
# Apply Gladio command-transport optimizations to the cloned upstream tree.
# Expected argument: path to the complete Winlator source root (e.g. winlator-11.2-complete)
set -euo pipefail

src_root="${1:?source root required}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

gladio_src="$src_root/gladio"
gladio_renderer="$src_root/app/app/src/main/cpp/gladiorenderer"

test -d "$gladio_src/src" || { echo "Gladio submodule missing at $gladio_src"; exit 1; }

# --- Client-side Gladio (command transport) ---
install -m 644 "$script_dir/patches/gladio-main.c.new"   "$gladio_src/src/main.c"
install -m 644 "$script_dir/patches/gladio-gl_calls.c.new" "$gladio_src/src/gl_calls.c"
install -m 644 "$script_dir/patches/gladio.h.new"       "$gladio_src/include/gladio.h"

# Verify key markers landed
grep -q 'hasUnboundClientAttribs' "$gladio_src/src/gl_calls.c" \
  || { echo "hasUnboundClientAttribs missing after apply"; exit 1; }
grep -q 'packFromMin' "$gladio_src/src/main.c" \
  || { echo "packFromMin missing after apply"; exit 1; }
grep -q 'Single-transaction write' "$gladio_src/include/gladio.h" \
  || { echo "gl_send single-transaction marker missing"; exit 1; }

echo "Gladio optimizations applied:"
echo "  - DrawArrays unused-prefix elimination (first→0 + sliced upload)"
echo "  - Indexed client-side min/max packing + index rebase"
echo "  - Legacy per-vertex gather into single contiguous upload"
echo "  - gl_send header+payload single ring transaction"
echo "  (Texture metadata+payload batch deferred — needs coordinated server change)"
