# yq-go-debian

Independent Debian packaging for [mikefarah/yq](https://github.com/mikefarah/yq),
the Go YAML/JSON/XML processor.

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

This is the fourth distinct checksum shape across this estate's packaging.
`checksums` is **not** a sha256sum-format file — each line is a filename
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
./debian/orig-source.sh 4.54.3   # fetch, decode checksums, verify
sha256sum yq_linux_amd64 > debian/upstream/binary-sha256   # after unpacking
dpkg-buildpackage -us -uc -b
```

## Tracking upstream

`uscan --report` notices new versions; it cannot verify, because it cannot read
upstream's checksum format.
