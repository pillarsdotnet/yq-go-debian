#!/bin/bash
# Fetch everything the source build needs and write it as an orig tarball plus
# three components, so dpkg-buildpackage builds offline:
#
#   yq-go_<v>.orig.tar.gz         upstream's source, as a Go module
#   yq-go_<v>.orig-vendor.tar.gz  every dependency, from "go mod vendor",
#                                 made from the PATCHED go.mod so it matches
#                                 what the build resolves once dpkg-source
#                                 has applied debian/patches
#   yq-go_<v>.orig-man.tar.gz     upstream's manual page
#
# BUILT FROM SOURCE, NOT REPACKAGED, because upstream's binary carries the Go
# standard library it was built with, and the release that shipped 4.54.3 was
# built with a Go that has a published vulnerability (CVE-2026-97054, net/http).
# The scan in .forgejo/build-check refuses it, and rightly. Neither Ubuntu
# series carries a fixed Go: 26.04 has 1.26.8, 26.10 has 1.27.1, and the fix is
# in 1.26.11 and 1.27.4. So the toolchain is an apt package from this estate's
# own registry, built by the golang-toolchain repository, which carries 1.27.5
# - the advisories against 1.27.4 having followed two days behind it.
#
# THE SOURCE AND THE DEPENDENCIES ARE VERIFIED BY GO'S CHECKSUM DATABASE,
# sum.golang.org, which is an append-only public log - a much stronger check
# than a sum fetched from the same place as the file it covers.
#
# THE TOOLCHAIN IS VERIFIED THE SAME WAY, SOMEWHERE ELSE. It used to be
# fetched here as the golang.org/toolchain module and checked against that
# same log. It is now an apt package from this estate's own registry, built by
# the golang-toolchain repository, which fetches that very module and checks
# it against that very log before packaging it. So the transparency log still
# covers these bytes; the verification happens once, there, instead of during
# every build here, and this build needs no network for it.
#
# AN EXTERNAL REPOSITORY WAS TRIED FIRST, which is the standing preference and
# was the right order. ppa:longsleep/golang-backports carried 1.27.4 for both
# series on 2026-12-09, against an archive on 1.27.1, and this package was
# converted to take it from there. Six advisories landed against 1.27.4 two
# days later - CVE-2026-97044, -97047, -97048, -97049, -97050 and -97053, all
# fixed in 1.27.5 - that PPA still carried 1.27.4 for every suite it serves,
# and nothing reachable from apt could build this package into something
# publishable. That is the whole argument for an in-house toolchain, and it
# took two days to make itself.
#
# WHAT IT COSTS, named here rather than discovered later: a Go security
# release now has to be packaged and published in golang-toolchain before this
# package can be rebuilt against it. A build-time fetch needed only a version
# bump in this file. The weekly build and debian/watch in that repository
# exist so the lag is a red run rather than silence.
#
# The manual page is not in the module - upstream renders it with pandoc at
# release time - so it is fetched as a release asset and checked against
# upstream's published SHA-256, which needs decoding first: upstream's
# "checksums" carries THIRTY-ONE hashes per file, in a column order published
# separately in "checksums_hashes_order". The SHA-256 column is derived from
# that file rather than hardcoded, as upstream's own extract-checksum.sh does.
set -euo pipefail

version="${1:?usage: $0 <upstream-version>}"
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../.."
module="github.com/mikefarah/yq/v4"
work="$(mktemp -d)"
trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT

# WHICH GO, read from debian/control rather than written out here, so the
# toolchain is declared in one place only: apt installs what Build-Depends
# names, this uses what apt installed, and debian/rules reads the same line the
# same way. Ubuntu's versioned golang packages install outside PATH, under
# /usr/lib/go-<x.y>/bin, so the directory has to be named rather than found.
golang_pkg="$(grep -oE '\bgolang-1\.[0-9]+' "$here/control" | head -1 || true)"
if [ -z "$golang_pkg" ]; then
    echo "FATAL: debian/control's Build-Depends names no golang-1.<x>, so this" >&2
    echo "script cannot tell which toolchain apt was asked for." >&2
    exit 1
fi
GOROOT="/usr/lib/go-${golang_pkg#golang-}"
if [ ! -x "$GOROOT/bin/go" ]; then
    echo "FATAL: ${golang_pkg} is not installed - no ${GOROOT}/bin/go." >&2
    echo "Install this package's build dependencies first." >&2
    exit 1
fi
export GOROOT
export PATH="$GOROOT/bin:$PATH"
go version >&2

export GOPATH="$work/gopath" GOMODCACHE="$work/gopath/pkg/mod"
export GOFLAGS=-modcacherw GOTOOLCHAIN=local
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
echo "fetching ${module}@v${version}" >&2
cp -r "$(moddir "${module}@v${version}")" "$work/yq-${version}"
chmod -R u+w "$work/yq-${version}"
go mod download -json "${module}@v${version}" |
    sed -n 's/^\t"\(Path\|Version\|Sum\)": "\(.*\)",$/\2/p' |
    paste - - - > "$here/upstream/go-sums"

echo "vendoring dependencies against the patched go.mod" >&2
# A COPY IS PATCHED, AND THE TREE THAT BECOMES THE ORIG TARBALL IS NOT. The
# orig has to stay exactly as the module proxy served it, so the sums recorded
# in debian/upstream/go-sums still describe it and so dpkg-source can apply
# debian/patches at build time. The vendor component, though, has to match
# what the build actually resolves - which is the patched go.mod - because
# "go build -mod=vendor" holds vendor/modules.txt and go.mod to each other and
# fails when they disagree.
#
# Vendoring from the unpatched tree would ship the very version the patch
# exists to replace, and the vulnerability it carries with it.
cp -r "$work/yq-${version}" "$work/patched"
while read -r patch; do
    case "$patch" in ''|'#'*) continue ;; esac
    patch -d "$work/patched" -p1 --quiet < "$here/patches/$patch"
done < "$here/patches/series"
# go mod verify first, so a raised requirement whose sum does not match the
# checksum database fails here rather than in a build log.
(cd "$work/patched" && go mod verify && go mod vendor && mv vendor "$work/vendor")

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
pack man "$out/yq-go_${version}.orig-man.tar.gz"
