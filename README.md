# yq-go-debian

Independent Debian packaging for [mikefarah/yq](https://github.com/mikefarah/yq),
the Go YAML/JSON/XML processor, **built from upstream's source with a packaged
Go toolchain**.

## Why it is built from source

Upstream's release binary carries the Go standard library it was built with,
and the one that shipped 4.54.3 was built with Go 1.27.3, which has
CVE-2026-97054 in `net/http`. The scan that gates publishing refuses it. Neither
Ubuntu series carries a fixed Go — 26.04 has 1.26.x, 26.10 has 1.27.1, and the
fix is in 1.26.11 and 1.27.4 — so the toolchain comes from this estate's own
registry, as the `golang-1.27` package built by `golang-toolchain`, which
`roles/sources` already references on the fleet.

That PPA was tried first and is why `golang-toolchain` exists.
[`ppa:longsleep/golang-backports`](https://launchpad.net/~longsleep/+archive/ubuntu/golang-backports)
carried 1.27.4 for both series on 2026-12-09; six advisories landed against
1.27.4 two days later and it still carried 1.27.4 for every suite it serves,
so nothing reachable from apt could build this package into something the
publish gate would accept.

`debian/orig-source.sh` fetches upstream's source and every dependency through
**Go's checksum database**, `sum.golang.org`: an append-only public log, a far
stronger check than a sum fetched from the same place as the file. They arrive
as the orig tarball and two components — `vendor/` and `man/` — so
`dpkg-buildpackage` builds offline. The sums the log gave are kept in
`debian/upstream/go-sums`.

**The toolchain is no longer verified that way, and that is a trade worth
naming.** It used to be fetched as the `golang.org/toolchain` module and
checked against the same log; it is now an `apt` package, so the log is
replaced by a signature made by the same hand that serves the file. The reason
is that every build requisite should come from a repository this estate already
references. If that PPA ever lags Go's releases or ships a toolchain the scan
refuses, the answer is to build and publish the toolchain to
`forgejo.bobbalisa.org` instead.

`golang-1.27` in `Build-Depends` **is** the toolchain, and naming it there is
the only place the version is chosen: `debian/rules` and
`debian/orig-source.sh` both read it back from that line, and
`.forgejo/build-check` configures the PPA in the build container keyed off the
same name.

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
