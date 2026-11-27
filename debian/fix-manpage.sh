#!/bin/bash
# Repair upstream's manual page before it is installed.
#
# BOTH REPAIRS FIX REAL DEFECTS rather than silencing a linter. The page is
# pandoc output, it is 20,938 lines, and lintian reports 2,280 problems in it.
#
#  1. 2,279 occurrences of "\f[C]". That is pandoc asking for Courier by a name
#     modern groff does not have, so groff warns and falls back to the roman
#     font - for EVERY code example in a reference page that is mostly code
#     examples, losing the distinction between the prose and the expressions
#     being documented. "CR" is the portable name for the same font.
#
#  2. The NAME section is prose, not the "name \- description" form that
#     whatis(1) parses:
#
#         .SH NAME
#         .PP
#         \f[I]yq\f[R] is a portable command-line data file processor
#
#     The consequence is that "apropos yq" and "man -k yaml" do not find this
#     page at all.
#
# A SCRIPT RATHER THAN A LINE IN debian/rules, because the first attempt put
# the awk inline and make ate the "$" in /^\.SH NAME$/ as a variable
# reference, leaving an unterminated regex. make, shell and awk quoting do not
# stack comfortably three deep, and this is easier to read and to test.
#
# Usage: fix-manpage.sh <input.1> <output.1>
set -euo pipefail

input="${1:?usage: $0 <input.1> <output.1>}"
output="${2:?}"
summary='yq \- portable command-line YAML, JSON and XML processor'

# Replace the whole NAME section - heading and prose body - with the
# conventional single line, and fix the font name everywhere.
#
# THE SUMMARY IS WRITTEN INTO THE awk PROGRAM rather than passed with -v, and
# the doubled backslash is the reason. roff needs "\-" there, an escaped
# hyphen, and whatis(1) looks for exactly "name \- description"; but awk
# processes escape sequences in a -v value, so passing "yq \- ..." that way
# arrives as "yq - ..." with a plain hyphen and awk says so:
#
#   awk: warning: escape sequence `\-' treated as plain `-'
#
# The page then looks right and whatis still cannot read it. Inside the
# program "\\-" survives as the single backslash the output needs.
awk '
    BEGIN { in_name = 0 }
    /^\.SH NAME$/ {
        print ".SH NAME"
        print "yq \\- portable command-line YAML, JSON and XML processor"
        in_name = 1
        next
    }
    # The next section heading ends the one being replaced.
    /^\.SH / && in_name { in_name = 0 }
    !in_name { print }
' "$input" | sed 's/\\f\[C\]/\\f[CR]/g' > "$output"

# Prove both repairs took, rather than trusting them.
if grep -q '\\f\[C\]' "$output"; then
    echo "FAILED: \\f[C] survived in $output" >&2
    exit 1
fi
if ! grep -qxF "$summary" "$output"; then
    echo "FAILED: the NAME section was not rewritten in $output" >&2
    exit 1
fi
# And that nothing else was lost: the page should still be most of its
# original length. A transformation that silently emptied it would otherwise
# look like a success.
before="$(wc -l < "$input")"
after="$(wc -l < "$output")"
if [ "$after" -lt $((before - 10)) ]; then
    echo "FAILED: $output is $after lines, was $before - too much removed" >&2
    exit 1
fi
echo "manual page repaired: $before lines in, $after out" >&2
