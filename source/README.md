# Patched Winlator source (source of truth)

These files are the fully resolved, patched upstream sources.
CI clones Winlator v11.2.0, applies fixes, then **writes the result
back here** so `source/` on `main` is always the real editable tree.

Edit these files directly. Next CI run overlays them onto upstream.
