#!/usr/bin/env bash
# A fresh, case-sensitive Linux workspace, never an existing development tree.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd -P)
[[ $# == 1 && ! -e $1 ]] || { echo 'Usage: bash firmware/build.sh NEW_BUILD_DIRECTORY' >&2; exit 2; }
[[ $(uname -s) == Linux ]] || { echo 'Use a Linux builder (case-sensitive filesystem).' >&2; exit 2; }
mkdir -p "$1"
cd "$1"
work=$PWD
jobs=${JOBS:-$(nproc)}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || exit 2
export GIT_TERMINAL_PROMPT=0
while read -r repo revision extra; do
    [[ -n $repo && $repo != \#* ]] || continue
    [[ $repo =~ ^(immortalwrt|openwrt)/[a-z]+$ && $revision =~ ^[0-9a-f]{40}$ && -z $extra ]] || exit 2
    if [[ $repo == immortalwrt/immortalwrt ]]; then
        git init -q source
        cd source
        git remote add origin "https://github.com/$repo.git"
        git fetch --depth=1 origin "$revision"
        git -c advice.detachedHead=false checkout -q --detach FETCH_HEAD
        [[ $(git rev-parse HEAD) == "$revision" ]]
        : > feeds.conf
    else
        printf 'src-git %s https://github.com/%s.git^%s\n' "${repo#*/}" "$repo" "$revision" >> feeds.conf
    fi
done < "$root/versions.lock"
[[ $PWD == "$work/source" ]]
bash "$root/board/prepare.sh" "$PWD"
./scripts/feeds update -a
while read -r type name url; do
    [[ $type == src-git && $(git -C "feeds/$name" rev-parse HEAD) == "${url##*^}" ]]
done < feeds.conf
./scripts/feeds install -a
bash "$root/assemble.sh" "$PWD"
make defconfig
python3 "$root/verify.py" config .config
make -j"$jobs" download
if ! make -j"$jobs" V=s >"$work/compile.log" 2>&1; then
    grep -B 20 -m 1 -E 'make(\[[0-9]+\])?: \*\*\* |^ *ERROR: package/' "$work/compile.log" | cut -c1-500 || :
    grep -E 'error:|fatal:|ERROR:|\*\*\*|No space left|Error [1-9]' "$work/compile.log" | tail -60 | cut -c1-400 || :
    tail -60 "$work/compile.log" | cut -c1-400
    exit 1
fi
if ! python3 "$root/verify.py" image "$PWD" "$work/candidate"; then
    output=bin/targets/mediatek/filogic
    ls -lh "$output"
    cat "$output"/*.manifest
    exit 1
fi
