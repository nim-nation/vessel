#!/bin/sh
# The leaf invariant: vessel compiles with only its own src on the path, and
# its dependency closure never reaches stratus, siphon or breeze.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
tmp=$(mktemp -d /tmp/vessel-check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/probe.nim" <<'EOF'
import vessel
let g = newGraph()
discard g.len
EOF

cd "$root"
if ! "$nimony" c -p:"$root/src" --depfile:"$tmp/dep.nif" "$tmp/probe.nim" >/dev/null 2>&1; then
  echo "vessel-check: FAIL (probe did not compile)"
  exit 1
fi

if grep -Eq 'stratus|siphon|breeze' "$tmp/dep.nif"; then
  echo "vessel-check: FAIL (leaf reaches another package)"
  grep -E 'stratus|siphon|breeze' "$tmp/dep.nif" | head -20
  exit 1
fi

# Registration after seal is a wiring bug and must abort, even under -d:danger.
cat > "$tmp/after_seal.nim" <<'EOF'
import vessel
let g = newGraph()
let k = g.value(Singleton, "k", 1)
discard seal(g)
discard g.value(Singleton, "late", 2)
EOF
if "$nimony" c -r -d:danger -p:"$root/src" "$tmp/after_seal.nim" >"$tmp/after_seal.out" 2>&1; then
  echo "vessel-check: FAIL (registration after seal did not fail)"
  exit 1
fi
if ! grep -q "cannot register a provider after seal" "$tmp/after_seal.out"; then
  echo "vessel-check: FAIL (unexpected after-seal error)"
  cat "$tmp/after_seal.out"
  exit 1
fi

# Tests live in run-tests.sh, a separate CI job (test stage).
echo "vessel-check: ok"
