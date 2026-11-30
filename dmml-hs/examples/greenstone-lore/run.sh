#!/usr/bin/env bash
# Greenstone lore: check the world, then walk each trail through it.
#
# For each trail, this lays the world down in a fresh git repository, then
# walks the trail one leg at a time. After each leg it tries every
# revelation machine whose fact is still hidden, fires whatever now holds,
# and repeats until a full pass fires nothing (a caller-driven cascade,
# the same shape as examples/cascade-demo/run.sh). Every commit, walked or
# fired, is kept in out/<trail>/ in the order it happened (the world
# files themselves are left out: they're world/), with the walk's order,
# DMML's own snapshot of the end state, and the depth report.
#
# Usage, from dmml-hs/:
#   DMML_BIN=<dir with the dmml-hs binaries> examples/greenstone-lore/run.sh
# DMML_BIN defaults to cabal's build of each binary. CheckDepth.hs runs
# through `cabal exec -- runghc`, so cabal and GHC need to be on PATH.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HS="$(cd "$HERE/../.." && pwd)"
bin() {
  if [ -n "${DMML_BIN:-}" ]; then echo "$DMML_BIN/$1"; else (cd "$HS" && cabal list-bin "$1"); fi
}
VALIDATE="$(bin validate-commit)"
FIRE="$(bin fire-transition)"
RENDER="$(bin render-snapshot)"
DECLARED="$(bin check-declared)"
LITERALS="$(bin check-guard-literals)"
CITATIONS="$(bin check-citations)"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
(cd "$HS" && cabal exec -v0 -- ghc -v0 -O0 -outputdir "$BUILD" -o "$BUILD/check-depth" "$HERE/CheckDepth.hs")
depth() { "$BUILD/check-depth" "$@"; }

MACHINES=("$HERE"/machines/*.dmml)
WORLD=("$HERE"/world/*.dmml)

echo "== Checking the world"
for f in "${WORLD[@]}" "$HERE"/trails/*/*.dmml; do
  "$VALIDATE" "$f" >/dev/null || { "$VALIDATE" "$f"; exit 1; }
done
echo "validate-commit: every world and trail commit parses"
"$DECLARED" "${WORLD[@]}" "$HERE"/trails/*/*.dmml
"$LITERALS" "${MACHINES[@]}"
echo
depth "${WORLD[@]}" "${MACHINES[@]}"

transitions_of() { sed -n 's/^  transition \([A-Za-z0-9]*\)().*/\1/p' "$1"; }

FIRED_ALL="$BUILD/fired"
: > "$FIRED_ALL"

for trail_dir in "$HERE"/trails/*/; do
  trail="$(basename "$trail_dir")"
  out="$HERE/out/$trail"
  work="$(mktemp -d)"
  echo
  echo "== Walking the $trail trail"
  git -C "$work" init -q
  n=0
  add() { # add <source file> <name>: lay a commit down as the next file in the walk
    local name
    name="$(printf '%03d' "$n")-$2.dmml"
    cp "$1" "$work/$name"
    git -C "$work" add "$name"
    git -C "$work" -c commit.gpgsign=false commit -q -m "$2"
    n=$((n + 1))
  }
  for f in "${WORLD[@]}"; do add "$f" "world-$(basename "$f" .dmml | sed 's/^[0-9]*-//')"; done
  declare -A known=()
  for leg in "$trail_dir"*.dmml; do
    legname="$(basename "$leg" .dmml)"
    add "$leg" "walk-$(echo "$legname" | sed 's/^[0-9]*-//')"
    echo "  $legname"
    while :; do
      fired_this_pass=0
      for m in "${MACHINES[@]}"; do
        fact="$(basename "$m" .dmml)"
        [ -n "${known[$fact]:-}" ] && continue
        for t in $(transitions_of "$m"); do
          worlds=()
          for w in "$work"/*.dmml; do worlds+=(--world "$(basename "$w")"); done
          if commit="$(cd "$work" && "$FIRE" "$m" "$t" learns "${worlds[@]}" $(printf -- '--machine %s ' "${MACHINES[@]}") 2>&1)"; then
            printf '%s\n' "$commit" > "$work/.fired"
            add "$work/.fired" "learn-$fact"
            rm -f "$work/.fired"
            known[$fact]=1
            echo "    fact/$fact  ($t)"
            echo "$fact $t" >> "$FIRED_ALL"
            fired_this_pass=1
            break
          elif ! grep -q "guards do not currently hold" <<<"$commit"; then
            echo "    fact/$fact $t refused for a reason other than its guards:"
            echo "$commit" | sed 's/^/      /'
            exit 1
          fi
        done
      done
      [ "$fired_this_pass" -eq 0 ] && break
    done
  done
  unset known
  rm -rf "$out"
  mkdir -p "$out"
  for f in "$work"/*.dmml; do case "$f" in *-world-*) ;; *) cp "$f" "$out/" ;; esac; done
  git -C "$work" log --reverse --format='%s' > "$out/walk.log"
  (cd "$work" && "$CITATIONS" ./*.dmml)
  (cd "$work" && "$RENDER" ./*.dmml "${MACHINES[@]}") > "$out/snapshot.txt"
  echo
  (cd "$work" && depth ./*.dmml "${MACHINES[@]}") | tee "$out/depth.txt" | sed -n '1,7p'
  rm -rf "$work"
done

echo
echo "== Every transition, across all trails"
never=0
for m in "${MACHINES[@]}"; do
  fact="$(basename "$m" .dmml)"
  for t in $(transitions_of "$m"); do
    if ! grep -qx "$fact $t" "$FIRED_ALL"; then echo "  never fired: fact/$fact $t"; never=1; fi
  done
done
[ "$never" -eq 0 ] && echo "  every transition fired on at least one trail"
exit "$never"
