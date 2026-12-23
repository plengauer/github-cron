#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")"
version="$(grep '^Version: ' meta/debian/control | cut -d ' ' -f 2)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
cp -r src/. "$root"
cp -r meta/debian "$root"/DEBIAN
chmod -R u=rwX,go=rX "$root"
dpkg-deb --root-owner-group -Zxz --build "$root" github-cron_"$version"_all.deb
