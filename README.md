# yq-go-debian

Independent Debian packaging for [mikefarah/yq](https://github.com/mikefarah/yq),
the Go YAML/JSON/XML processor, **built from upstream's source with Go's own
toolchain**.

## Why it is built from source

Upstream's release binary carries the Go standard library it was built with,
and the one that shipped 4.54.3 was built with Go 1.27.3, which has
CVE-2026-97054 in `net/http`. The scan that gates publishing refuses it. Neither
Ubuntu series carries a fixed Go — 26.04 has 1.26.8, 26.10 has 1.27.1, and the
fix is in 1.26.11 and 1.27.4 — so the build uses Go's own release, pinned as
`GO_VERSION` in `debian/orig-source.sh`.

`debian/orig-source.sh` fetches upstream's source, every dependency and the
toolchain through **Go's checksum database**, `sum.golang.org`: an append-only
public log, a far stronger check than a sum fetched from the same place as the
file. The toolchain is published there as the module `golang.org/toolchain`,
which is how `go` itself switches versions. They arrive as the orig tarball
and three components — `vendor/`, `go/` and `man/` — so `dpkg-buildpackage`
builds offline. The sums the log gave are kept in `debian/upstream/go-sums`.

`golang-go` is in `Build-Depends` only so that the fetch has a `go` to start
from; any version from 1.21 on can fetch and verify a newer one. The build
itself never uses it.

## Why the package is called yq-go

**"`yq`" already means something else here.** Ubuntu's own `yq` package is the Python wrapper
around jq by `Andrey Kislyuk` — a different program, by a different author,
with incompatible expression syntax. It is still what `apt install yq` gives
you, and the package that had the name first in the distribution should keep it.

Debian already worked around the clash from its side: its `yq` installs
`yq-python`, `xq-python` and `tomlq`, leaving `/usr/bin/yq` unclaimed. So this
package owns `/usr/bin/yq` with **no file conflict**, and both tools can be
installed at once.

The third-party build this replaces took the name `yq` outright. Hence:

```text
Conflicts: yq (>= 4)
Replaces:  yq (>= 4)
```

The Python `yq` is on 3.x and the Go one on 4.x, so `>= 4` names the Go
packages and leaves the Python one alone — apt removes the old package and
installs this one in a single step. **That boundary is a real discriminator
today and a guess about tomorrow:** if the Python `yq` ever reaches 4.0 it stops
working and these fields need revisiting.

## Upstream's checksum file needs decoding first

The manual page is not in the source — upstream renders it with `pandoc` at
release time — so it is fetched as a release asset and checked against
upstream's published SHA-256. That is the fourth distinct checksum shape
across this estate's packaging. `checksums` is **not** a sha256sum-format file — each line is a filename
followed by **31 hashes** (CRC32, MD4, MD5, SHA1, TIGER, TTH, BTIH, ED2K, AICH,
WHIRLPOOL, … BLAKE2B), and the column order is published _separately_ in
`checksums_hashes_order`.

`debian/orig-source.sh` therefore **derives** the SHA-256 column rather than
hardcoding it. It is field 19 today; a hardcoded 19 would silently start
comparing against some other algorithm's digest if upstream reordered the file,
and that failure looks exactly like a corrupted download. Upstream's own
`extract-checksum.sh` derives it the same way.

## Upstream ships the manual page — and it is broken

Unlike ruff, `jujutsu` and `uv`, `yq` ships its own man page (`pandoc`, 20,938 lines),
so there is no `help2man` step. But `lintian` found **2,280 problems** in it, and
`debian/fix-manpage.sh` repairs two classes of real defect:

1. **2,279 occurrences of `\f[C]`** — `pandoc` asking for Courier by a name modern
   `groff` lacks. Every code example in a page that is mostly code examples fell
   back to the roman font, losing the distinction between prose and the
   expressions being documented. `CR` is the portable name.
2. **A NAME section `whatis(1)` cannot parse** — it was prose, so `apropos yq`
   and `man -k yaml` found nothing. Now the conventional `name \- description`.

Both are verified after the fact, and the script also checks the page did not
lose length. One cosmetic table-justification warning remains and is overridden
with a note; fixing it would mean rewriting upstream's table.

Worth reporting upstream.

## Building

```sh
./debian/orig-source.sh 4.54.3   # fetch and verify source, vendor/, go/, man/
dpkg-buildpackage -us -uc -b     # after unpacking the orig and its components
```

## Tracking upstream

`uscan --report` notices new versions; it cannot verify, because it cannot read
upstream's checksum format.
