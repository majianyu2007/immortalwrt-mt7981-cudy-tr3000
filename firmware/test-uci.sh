#!/usr/bin/env bash
# Build only the native CLI; no router, root privileges or system installation.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd -P)
mkdir "${1:?new scratch directory required}"
cd "$1"
work=$PWD
revision=66127cd76c5d0bd46d5a90302cc6110f53a4e2f8
git init -q src
git -C src fetch -q --depth=1 https://github.com/openwrt/uci.git "$revision"
git -C src -c advice.detachedHead=false checkout -q --detach FETCH_HEAD
[[ $(git -C src rev-parse HEAD) == "$revision" ]]
# uci_config.h.in only switches optional debug macros. The CLI needs no blob API.
touch uci_config.h
cc -O2 -I. -Isrc src/{libuci,file,util,delta,parse,cli}.c -o uci
cd "$root/.."
PATH="$work:$PATH" sh firmware/migration/test.sh
