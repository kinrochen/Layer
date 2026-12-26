#!/bin/bash
# Offline render on macOS. See README.md for build and plugin capture prerequisites.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=".work/promo"
dest="dist/Promo"
mkdir -p "$work/mac" "$dest" .work/module-cache
cache="$PWD/.work/module-cache"
if [[ "${1:-}" != "--reuse-assets" ]]; then
    xcrun swift -module-cache-path "$cache" Scripts/promo/assets/icons.swift
    node Scripts/promo/train.cjs
fi
test -s "$work/mac/Finder.png" && test -s "$work/train/285.png" || {
    echo 'Prepare the desktop and train assets by running render.sh without --reuse-assets.' >&2
    exit 1
}
python3 Scripts/promo/score.py "$work/score.wav"
xcrun swiftc -O -whole-module-optimization -module-cache-path "$cache" Scripts/promo/*.swift -o "$work/render"

encode() {
    local format="$1" dimensions="$2" name="$3"
    "$work/render" "$format" cover
    "$work/render" "$format" | ffmpeg -hide_banner -loglevel error -stats -y \
        -f rawvideo -pixel_format rgba -video_size "$dimensions" -framerate 60 -i pipe:0 -i "$work/score.wav" \
        -vf 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p' -colorspace bt709 \
        -color_primaries bt709 -color_trc bt709 -c:v libx264 -preset medium -crf 17 -g 120 \
        -c:a aac -b:a 192k -ar 48000 -movflags +faststart -metadata title="Layer · 给你的 Mac 添张边桌" \
        "$work/$name.mp4"
    mv "$work/$format-cover.jpg" "$dest/$name.jpg"
    mv "$work/$name.mp4" "$dest/$name.mp4"
}
encode wide 1920x1080 Layer-Web
encode portrait 1080x1920 Layer-Vertical

# Smaller copies for the website, only requested after a visitor clicks Play.
web_copy() {
    local name="$1" dimensions="$2"
    ffmpeg -hide_banner -loglevel error -y -i "$dest/$name.mp4" \
        -vf "fps=30,scale=${dimensions}:flags=lanczos" -c:v libx264 -crf 19 -preset slow -g 60 \
        -c:a copy -movflags +faststart "$dest/$name-720p.mp4"
}
web_copy Layer-Web 1280:720
web_copy Layer-Vertical 720:1280
