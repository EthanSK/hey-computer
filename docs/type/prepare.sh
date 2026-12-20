#!/usr/bin/env bash
# Build Hey Mac’s website with the same pinned font and artwork checks locally
# and on Pages. Install the pure Python wheel in a temporary directory only.
set -euo pipefail
cd "$(dirname "$0")/../.."
case "${1:-}" in
  ""|--check) ;;
  *) echo "Usage: bash docs/type/prepare.sh [--check]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]]
font_dir="$(mktemp -d "${TMPDIR:-/tmp}/hey-mac-font.XXXXXXXX")"
trap 'rm -rf -- "$font_dir"' EXIT
python3 -m pip install --target "$font_dir" --no-compile \
  --only-binary=:all: --platform any --implementation py --abi none \
  --no-deps --require-hashes -r docs/type/requirements.txt
export PYTHONPATH="$font_dir" PYTHONDONTWRITEBYTECODE=1
python3 docs/type/make-display.py "$@"
if [[ $# == 0 ]]; then
  python3 scripts/prepare-site.py
fi
python3 scripts/prepare-site.py --check
python3 scripts/test-prepare-site.py
python3 docs/type/test-display.py
node --check docs/script.js
