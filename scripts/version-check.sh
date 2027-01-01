#!/usr/bin/env bash
set -euo pipefail
version=$(grep '^version:' shard.yml | awk '{print $2}')
echo "Source version (shard.yml): $version"
echo ""
files=(
  "flake.nix"
  "README.md"
  "github-action/Dockerfile"
  ".github/workflows/release-sbom.yml"
  "src/app.cr"
)
ok=true
for file in "${files[@]}"; do
  if grep -q "$version" "$file"; then
    echo "  [OK] $file"
  else
    echo "  [MISMATCH] $file"
    ok=false
  fi
done
echo ""
if [ "$ok" = true ]; then
  echo "All files are in sync."
else
  echo "Some files have mismatched versions!"
  exit 1
fi
