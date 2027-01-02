#!/usr/bin/env bash
#
# Packs the source of the voice engine's GPL and LGPL parts, to go beside the app
# on its release page. The LGPL wants it in the same place as the download, so
# linking to each project isn't enough. See NOTICE.
#
#   scripts/collect-voice-engine-sources.sh <VOICE_ENGINE_VERSIONS.txt> <out.tar.gz>
#
# Takes the version list build.sh puts in the app, so the source is for what was
# really bundled.

set -euo pipefail

versions_file="$1"
out="$2"

version_of() {
  awk -v name="$1" '$1 == name { print $2 }' "$versions_file"
}

# The libraries inside these two packages have versions of their own, which only
# the packages' build scripts say. Moving to a new one means going through those
# again and updating the lists below, along with the pins in build.sh.
require_version() {
  local name="$1" actual
  shift
  actual="$(version_of "$name")"
  local known
  for known in "$@"; do
    [[ "$actual" == "$known" ]] && return
  done
  echo "error: no source list for $name ${actual:-(missing)}, only $*. Update $0." >&2
  exit 1
}
require_version espeakng_loader 0.2.4
require_version espeak-ng 1.52.0
require_version soundfile 0.13.1 0.14.0

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
root="$work/voice-engine-sources"
mkdir -p "$root/espeak-ng" "$root/phonemizer" "$root/libsndfile"

fetch() {
  local path="$1" url="$2" sha256="${3:-}"
  echo "  $path"
  curl -fsSL --retry 5 --retry-all-errors --connect-timeout 20 --max-time 180 -o "$root/$path" "$url"
  if [[ -n "$sha256" ]]; then
    echo "$sha256  $root/$path" | shasum -a 256 -c - >/dev/null
  fi
}

# GitHub makes the archives of a commit on request and doesn't promise the same
# bytes each time, so those go by commit rather than checksum.
echo "Collecting voice engine sources..."
github="https://github.com"
fetch espeak-ng/espeak-ng-1.52.0.tar.gz \
  "$github/espeak-ng/espeak-ng/archive/4870adfa25b1a32b4361592f1be8a40337c58d6c.tar.gz"
# Compiled into espeak-ng, at the commit its cmake/deps.cmake names.
fetch espeak-ng/sonic.tar.gz \
  "$github/waywardgeek/sonic/archive/fbf75c3d6d846bad3bb3d456cbc5d07d9fd8c104.tar.gz"
# The scripts that built it.
fetch espeak-ng/espeakng-loader-0.2.4.tar.gz \
  "$github/thewh1teagle/espeakng-loader/archive/146599e29be3.tar.gz"

# Older builds have phonemizer-fork instead. Plain Python, so the version is all
# that's needed.
for package in phonemizer phonemizer_fork; do
  version="$(version_of "$package")"
  [[ -n "$version" ]] || continue
  read -r url sha256 < <(
    curl -fsSL --retry 5 --retry-all-errors --max-time 60 "https://pypi.org/pypi/$package/$version/json" \
      | python3 -c '
import json, sys
for file in json.load(sys.stdin)["urls"]:
    if file["packagetype"] == "sdist":
        print(file["url"], file["digests"]["sha256"])
'
  )
  fetch "phonemizer/$package-$version.tar.gz" "$url" "$sha256"
done
if [[ -z "$(ls "$root/phonemizer")" ]]; then
  echo "error: no phonemizer in $versions_file" >&2
  exit 1
fi

binaries="https://raw.githubusercontent.com/bastibe/libsndfile-binaries/a3e6f9769d0c7e91d2d036cf0fdbe5b4bbf18b87"
xiph="https://downloads.xiph.org/releases"
sourceforge="https://downloads.sourceforge.net/project"
fetch libsndfile/mac_build.sh "$binaries/mac_build.sh"
fetch libsndfile/darwin.cmake "$binaries/darwin.cmake"
fetch libsndfile/libsndfile-1.2.2.tar.xz "$github/libsndfile/libsndfile/releases/download/1.2.2/libsndfile-1.2.2.tar.xz" \
  3799ca9924d3125038880367bf1468e53a1b7e3686a934f098b7e1d286cdb80e
fetch libsndfile/lame-3.100.tar.gz "$sourceforge/lame/lame/3.100/lame-3.100.tar.gz" \
  ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
fetch libsndfile/mpg123-1.32.3.tar.bz2 "$sourceforge/mpg123/mpg123/1.32.3/mpg123-1.32.3.tar.bz2" \
  2d9913a57d4ee8f497a182c6e82582602409782a4fb481e989feebf4435867b4
fetch libsndfile/libogg-1.3.5.tar.gz "$xiph/ogg/libogg-1.3.5.tar.gz" \
  0eb4b4b9420a0f51db142ba3f9c64b333f826532dc0f48c6410ae51f4799b664
fetch libsndfile/libvorbis-1.3.7.tar.gz "$xiph/vorbis/libvorbis-1.3.7.tar.gz" \
  0e982409a9c3fc82ee06e08205b1355e5c6aa4c36bca58146ef399621b0ce5ab
fetch libsndfile/flac-1.4.3.tar.xz "$xiph/flac/flac-1.4.3.tar.xz" \
  6c58e69cd22348f441b861092b825e591d0b822e106de6eb0ee4d05d27205b70
fetch libsndfile/opus-1.4.tar.gz "$xiph/opus/opus-1.4.tar.gz" \
  c9b32b4253be5ae63d1ff16eea06b94b5f0f2951b7a02aceef58e3a3ce49c51f

cp "$versions_file" "$root/VOICE_ENGINE_VERSIONS.txt"
tar czf "$out" -C "$work" voice-engine-sources
echo "  Wrote $out"
