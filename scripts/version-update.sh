#!/usr/bin/env bash
set -euo pipefail
old_version=$(grep '^version:' shard.yml | awk '{print $2}')
new_version="${1:?Usage: ruto version-update -- VERSION}"
echo "Updating version: $old_version -> $new_version"
echo ""
sed -i '' "s/^version: .*/version: $new_version/" shard.yml
echo "  [UPDATED] shard.yml"
sed -i '' "s/version = \"$old_version\"/version = \"$new_version\"/" flake.nix
echo "  [UPDATED] flake.nix"
sed -i '' "s|cyclonedx-cr@v$old_version|cyclonedx-cr@v$new_version|g" README.md
echo "  [UPDATED] README.md"
sed -i '' "s|cyclonedx-cr:v$old_version|cyclonedx-cr:v$new_version|" github-action/Dockerfile
echo "  [UPDATED] github-action/Dockerfile"
sed -i '' "s|cyclonedx-cr@v$old_version|cyclonedx-cr@v$new_version|g" .github/workflows/release-sbom.yml
echo "  [UPDATED] .github/workflows/release-sbom.yml"
sed -i '' "s|VERSION            = \"$old_version\"|VERSION            = \"$new_version\"|" src/app.cr
echo "  [UPDATED] src/app.cr"
echo ""
echo "Done! Run 'ruto version-check' to verify."
