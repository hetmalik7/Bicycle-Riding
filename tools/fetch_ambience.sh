#!/usr/bin/env bash
# Re-download and convert the CC0 world ambience beds used by Phase D.
# Sources and license proof are recorded in LICENSES.md. Requires curl + ffmpeg.
#
#   bash tools/fetch_ambience.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/assets/audio/ambience"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/bike-audio.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
UA="${UA:-Mozilla/5.0}"
mkdir -p "$OUT"

echo "Downloading CC0 ambience sources..."
curl -fsSL -A "$UA" --max-time 120 \
	"https://opengameart.org/sites/default/files/amb_morning_0.ogg" \
	-o "$TMP/amb_morning.ogg"
curl -fsSL -A "$UA" --max-time 120 \
	"https://opengameart.org/sites/default/files/crickets_1.mp3" \
	-o "$TMP/crickets.mp3"
curl -fsSL -A "$UA" --max-time 180 \
	"https://archive.org/download/soundica-fs-550756-water-stream/550756.mp3" \
	-o "$TMP/water_stream.mp3"
# 74 MB source; only the first 10 MB (~34 s of 48 kHz 24-bit stereo) is needed.
curl -fsSL -A "$UA" --max-time 180 -r 0-10000000 \
	"https://opengameart.org/sites/default/files/park_ambience_wind.wav" \
	-o "$TMP/park_wind.wav"

echo "Encoding day_birds.ogg, day_wind.ogg, night_crickets.ogg and stream_water.ogg..."
# Day birds: full 63 s recording, already looped by the author; +5 dB level.
ffmpeg -y -loglevel error -i "$TMP/amb_morning.ogg" -vn \
	-af "volume=5dB" -c:a libvorbis -q:a 3 "$OUT/day_birds.ogg"
# Night crickets: 11 s loopable recording, +10 dB level.
ffmpeg -y -loglevel error -i "$TMP/crickets.mp3" -vn \
	-af "volume=10dB" -c:a libvorbis -q:a 4 "$OUT/night_crickets.ogg"
# Stream: take 33 s (from 1:40) and crossfade so the last 2 s flow into the
# start, producing a seamless 31 s water loop; +3 dB level.
ffmpeg -y -loglevel error -ss 100 -t 33 -i "$TMP/water_stream.mp3" -vn \
	-filter_complex "[0:a]asplit=2[a][b];[a]atrim=start=31:end=33,asetpts=PTS-STARTPTS[tail];[b]atrim=start=0:end=31,asetpts=PTS-STARTPTS[body];[tail][body]acrossfade=d=2:c1=tri:c2=tri,volume=3dB[out]" \
	-map "[out]" -c:a libvorbis -q:a 3 "$OUT/stream_water.ogg"
# Day wind: first 33 s of the quiet field recording, 2 s crossfade into a
# seamless 31 s loop, raised +14 dB to sit beside the birds bed.
ffmpeg -y -loglevel error -t 33 -i "$TMP/park_wind.wav" -vn \
	-filter_complex "[0:a]asplit=2[a][b];[a]atrim=start=31:end=33,asetpts=PTS-STARTPTS[tail];[b]atrim=start=0:end=31,asetpts=PTS-STARTPTS[body];[tail][body]acrossfade=d=2:c1=tri:c2=tri,volume=14dB[out]" \
	-map "[out]" -c:a libvorbis -q:a 3 "$OUT/day_wind.ogg"

echo "Done: $OUT"
