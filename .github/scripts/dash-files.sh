#!/bin/bash
# Makes video and audio files shaped like YouTube's (fragmented MP4: header,
# index, then 5 s pieces) in $1 and serves them with byte ranges on
# 127.0.0.1:8765, for the files player test (DashPlaybackTests). CI only.
set -e
DIR="$1"
mkdir -p "$DIR"
which ffmpeg > /dev/null || brew install ffmpeg > /dev/null
FLAGS="-movflags +empty_moov+default_base_moof+global_sidx"
for spec in 640x360:v360:700k 1280x720:v720:1600k; do
  IFS=: read -r size name rate <<< "$spec"
  ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=${size}:rate=30" -t 700 -c:v libx264 -preset ultrafast \
    -profile:v high -level 3.1 -pix_fmt yuv420p -g 150 -keyint_min 150 -sc_threshold 0 -b:v "$rate" -an \
    -f mp4 $FLAGS+frag_keyframe "$DIR/$name.mp4"
done
ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=440:sample_rate=44100" -t 700 -c:a aac -b:a 128k \
  -f mp4 $FLAGS -frag_duration 10000000 "$DIR/a.mp4"
nohup python3 "$(dirname "$0")/range-server.py" "$DIR" > /dev/null 2>&1 &
sleep 1
curl -s -o /dev/null -w "range server: %{http_code}\n" -H "Range: bytes=0-99" http://127.0.0.1:8765/v720.mp4
