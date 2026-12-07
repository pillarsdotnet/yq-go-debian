#!/bin/bash
# Fetch everything the source build needs and write it as an orig tarball plus
# three components, so dpkg-buildpackage builds offline:
#
#   yq-go_<v>.orig.tar.gz         upstream's source, as a Go module
#   yq-go_<v>.orig-vendor.tar.gz  every dependency, from "go mod vendor"
#   yq-go_<v>.orig-go.tar.gz      the Go toolchain the build uses
#   yq-go_<v>.orig-man.tar.gz     upstream's manual page
#
# BUILT FROM SOURCE, NOT REPACKAGED, because upstream's binary carries the Go
# standard library it was built with, and the release that shipped 4.54.3 was
# built with a Go that has a published vulnerability (CVE-2026-97054, net/http).
# The scan in .forgejo/build-check refuses it, and rightly. Neither Ubuntu
# series carries a fixed Go: 26.04 has 1.26.8, 26.10 has 1.27.1, and the fix is
# in 1.26.11 and 1.27.4. So the toolchain is Go's own release, fetched here.
#
# THE SOURCE, THE DEPENDENCIES AND THE TOOLCHAIN ARE ALL VERIFIED BY GO'S
# CHECKSUM DATABASE, sum.golang.org, which is an append-only public log - a
# much stronger check than a sum fetched from the same place as the file it
# covers. The toolchain is published there as the module golang.org/toolchain,
# which is how "go" itself switches versions. That is why the host running this
# needs a "go" (golang-go, in Build-Depends for that reason): any version from
# 1.21 on can fetch and verify a newer one.
#
# The manual page is not in the module - upstream renders it with pandoc at
# release time - so it is fetched as a release asset and checked against
# upstream's published SHA-256, which needs decoding first: upstream's
# "checksums" carries THIRTY-ONE hashes per file, in a column order published
# separately in "checksums_hashes_order". The SHA-256 column is derived from
# that file rather than hardcoded, as upstream's own extract-checksum.sh does.
set -euo pipefail

# Raise this when Go publishes a fix the scan asks for; it is independent of
# the yq version.
GO_VERSION=1.27.4

version="${1:?usage: $0 <upstream-version>}"
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../.."
module="github.com/mikefarah/yq/v4"
work="$(mktemp -d)"
trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT

export GOPATH="$work/gopath" GOMODCACHE="$work/gopath/pkg/mod"
export GOFLAGS=-modcacherw GOTOOLCHAIN="go${GO_VERSION}"
export GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org
export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH="$(dpkg-parsechangelog -l "$here/changelog" -STimestamp)"

# Reproducible archives, dated from debian/changelog rather than 1970.
pack() { # <directory under $work> <output>
    tar -C "$work" --sort=name --owner=0 --group=0 --numeric-owner \
        --mtime="@$SOURCE_DATE_EPOCH" -cf - "$1" | gzip -n > "$2"
    echo "wrote $(basename "$2")" >&2
}
moddir() { # <module@version> -> its verified directory in the module cache
    go mod download -json "$1" | sed -n 's/^\t"Dir": "\(.*\)",$/\1/p'
}

mkdir -p "$here/upstream"
echo "fetching ${module}@v${version} and Go ${GO_VERSION}" >&2
cp -r "$(moddir "${module}@v${version}")" "$work/yq-${version}"
cp -r "$(moddir "golang.org/toolchain@v0.0.1-go${GO_VERSION}.linux-amd64")" \
    "$work/go"
chmod -R u+w "$work/yq-${version}" "$work/go"
go mod download -json "${module}@v${version}" \
    "golang.org/toolchain@v0.0.1-go${GO_VERSION}.linux-amd64" |
    sed -n 's/^\t"\(Path\|Version\|Sum\)": "\(.*\)",$/\2/p' |
    paste - - - > "$here/upstream/go-sums"

echo "vendoring dependencies" >&2
(cd "$work/yq-${version}" && go mod vendor && mv vendor "$work/vendor")

echo "fetching the manual page" >&2
base="https://github.com/mikefarah/yq/releases/download/v${version}"
mkdir "$work/assets" "$work/man"
for asset in yq_man_page_only.tar.gz checksums checksums_hashes_order; do
    curl -fsSL -o "$work/assets/$asset" "${base}/${asset}"
done
cd "$work/assets"
column="$(awk '/^SHA-256$/{print NR + 1; exit}' checksums_hashes_order)"
if [ -z "$column" ]; then
    echo "REFUSING: checksums_hashes_order does not list SHA-256." >&2
    echo "Upstream changed the format; read it before trusting this." >&2
    exit 1
fi
expected="$(awk -v c="$column" '$1 == "yq_man_page_only.tar.gz" {print $c}' \
    checksums)"
if [ -z "$expected" ]; then
    echo "REFUSING: yq_man_page_only.tar.gz has no line in upstream's checksums." >&2
    exit 1
fi
printf '%s  %s\n' "$expected" yq_man_page_only.tar.gz > extracted.sha256
sha256sum --check --strict extracted.sha256
cp extracted.sha256 "$here/upstream/checksums"
tar -xzf yq_man_page_only.tar.gz -C "$work/man"
test -f "$work/man/yq.1" || { echo "REFUSING: no yq.1 in the man page asset." >&2; exit 1; }

pack "yq-${version}" "$out/yq-go_${version}.orig.tar.gz"
pack vendor "$out/yq-go_${version}.orig-vendor.tar.gz"
pack go "$out/yq-go_${version}.orig-go.tar.gz"
pack man "$out/yq-go_${version}.orig-man.tar.gz"
