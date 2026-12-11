#!/usr/bin/env bash
# usage: skwd-preview.sh EFFECT DURATION_MS FROM TO
# Renders a skwd-paper transition headless (no Wayland surface) into a cached
# animated WebP for the transition editor preview and prints its path.
set -euo pipefail
effect=$1 dur=$2 from=$3 to=$4
dir="${XDG_CACHE_HOME:-$HOME/.cache}/qs-skwd-preview"
mkdir -p "$dir"
key=$(printf '%s|%s|%s|%s' "$effect" "$dur" "$from" "$to" | sha1sum | cut -c1-16)
out="$dir/$key.webp"
if [ ! -s "$out" ]; then
    # Private temp file: two callers may render the same clip at once
    tmp=$(mktemp "$dir/.render.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    # vk renders in real time: the clip takes about DURATION_MS to produce
    skwd-wall-vk --preview-stream "$to" --transition-from "$from" --shader "$effect" \
        --duration-ms "$dur" --preview-size 480x270 --preview-fps 30 \
        --preview-once --stream-no-header --fill-mode fill 2>/dev/null \
    | ffmpeg -hide_banner -loglevel error -y -f rawvideo -pix_fmt rgba -s 480x270 -r 30 -i - \
        -vf "tpad=start_mode=clone:start_duration=0.6:stop_mode=clone:stop_duration=0.9" \
        -c:v libwebp_anim -loop 0 -quality 80 -compression_level 3 -f webp "$tmp"
    mv -f "$tmp" "$out"
    # ~2 MB per clip: keep the 40 most recent
    ls -t "$dir"/*.webp | tail -n +41 | xargs -r rm -f
fi
echo "$out"
