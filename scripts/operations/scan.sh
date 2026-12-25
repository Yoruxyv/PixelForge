#!/usr/bin/env bash
set -euo pipefail
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
curl -fsSL --retry 3 https://github.com/aquasecurity/trivy/releases/download/v0.69.3/trivy_0.69.3_Linux-64bit.tar.gz -o "$dir/trivy.tgz"
echo "1816b632dfe529869c740c0913e36bd1629cb7688bd5634f4a858c1d57c88b75  $dir/trivy.tgz" | sha256sum -c -
tar -xzf "$dir/trivy.tgz" -C "$dir" trivy
rc=0
for app in frontend backend; do
  ref="pixelforge/$app:$GITHUB_SHA"
  docker image inspect -f '{{.Id}} {{.Config.User}}' "$ref" | tee -a evidence/images.txt
  user=$(docker image inspect -f '{{.Config.User}}' "$ref")
  [[ -n "$user" && "$user" != root && "$user" != 0 ]]
  "$dir/trivy" image --image-src docker --scanners vuln --severity CRITICAL \
    --ignore-unfixed --no-progress --exit-code 1 --output "evidence/$app.txt" "$ref" || rc=1
  if [[ -f "evidence/$app.txt" ]]; then cat "evidence/$app.txt"; fi
done
exit "$rc"
