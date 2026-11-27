#!/bin/bash
# Fetch the upstream tarball, verify it against upstream's published SHA-256,
# and put it where dpkg-buildpackage expects the orig tarball.
#
# THIS IS WHERE THE AUTHORITATIVE CHECK HAPPENS, because dpkg-source unpacks the
# orig before debian/rules runs and the build therefore never sees the tarball.
#
# THE CHECKSUM FILE NEEDS DECODING FIRST. Upstream's "checksums" is not a
# sha256sum-format file: each line is a filename followed by THIRTY-ONE hashes
# of that file - CRC32, MD4, MD5, SHA1, TIGER, TTH, BTIH, ED2K, AICH,
# WHIRLPOOL, RIPEMD-160, three GOST variants, HAS-160, SHA-224, SHA-256,
# SHA-384, SHA-512, two EDON-R, four SHA3, CRC32C, two SNEFRU and two BLAKE2 -
# and the order of those columns is published SEPARATELY, in
# "checksums_hashes_order". "sha256sum --check" cannot read it at all.
#
# So the column is DERIVED from the order file rather than hardcoded. It is
# field 19 today (SHA-256 being the 18th hash, after the filename), but a
# hardcoded 19 would silently start verifying some other algorithm's digest if
# upstream ever reorders the file - and comparing a SHA-256 against, say, a
# SHA-384 column fails in a way that looks like a corrupted download. Upstream's
# own extract-checksum.sh derives it the same way.
set -euo pipefail

version="${1:?usage: $0 <upstream-version>}"
here="$(cd "$(dirname "$0")" && pwd)"
target="yq_linux_amd64.tar.gz"
base="https://github.com/mikefarah/yq/releases/download/v${version}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cd "$work"
for asset in "$target" checksums checksums_hashes_order; do
    echo "fetching $asset" >&2
    curl -fsSL -o "$asset" "${base}/${asset}"
done

# Which field holds SHA-256: the hash's position in the order file, plus one
# for the filename that starts each checksums line.
column="$(awk '/^SHA-256$/{print NR + 1; exit}' checksums_hashes_order)"
if [ -z "$column" ]; then
    echo "REFUSING: checksums_hashes_order does not list SHA-256." >&2
    echo "Upstream changed the format; read it before trusting this." >&2
    exit 1
fi
echo "SHA-256 is field $column of the checksums line" >&2

expected="$(awk -v c="$column" -v f="$target" '$1 == f {print $c}' checksums)"
if [ -z "$expected" ]; then
    echo "REFUSING: $target has no line in upstream's checksums." >&2
    exit 1
fi

# Rewritten into the ordinary format so sha256sum can do the comparison, rather
# than comparing strings by hand.
printf '%s  %s\n' "$expected" "$target" > extracted.sha256
echo "verifying against upstream's published SHA-256" >&2
sha256sum --check --strict extracted.sha256

cp extracted.sha256 "$here/upstream/checksums"
cp "$target" "$here/../../yq-go_${version}.orig.tar.gz"
echo "wrote ../yq-go_${version}.orig.tar.gz" >&2

echo "NOTE: debian/upstream/binary-sha256 is NOT updated by this script." >&2
echo "After unpacking the new orig, refresh it with:" >&2
echo "  sha256sum yq_linux_amd64 > debian/upstream/binary-sha256" >&2
