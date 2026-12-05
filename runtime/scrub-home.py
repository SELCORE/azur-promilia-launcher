#!/usr/bin/env python3
"""scrub-home.py <file>...: replace the build machine's home folder path in locally built files, in place.

A build on your own Mac leaves "<home>/..." in what it makes: the __FILE__ strings of the LLVM that is linked
into winemetal.so, the air.source_file_name metadata of DXMT's three helper shader modules (DXMT drops that
metadata when it links them), the source paths in Wine's modules and generated headers. Release files should
not show where they were built. (The GitHub Actions build has /Users/runner there.)

Every "<home>" that starts a path is replaced by a folder name of the same length ("/Users/azurbuilder" for
an 11 letter folder name), so no offset in the file moves and no other byte changes. A code-signed file has
to be signed again afterwards (codesign --force --sign -); the x86_64 Wine modules of the runtime are not
signed.

Prints one line per file. Exit 1 if the folder's name is still somewhere in a file afterwards (another
spelling, or outside a home path): look at that file by hand. AZUR_SCRUB_HOME=<path> names another home
folder than the current one (the tests use it).
"""
import os
import re
import sys


def scrub(path, home):
    parent, name = os.path.split(home)
    fill = ("azurbuilder" * (len(name) // 11 + 1))[: len(name)]
    old = re.compile(re.escape(home.encode()) + rb"(?![A-Za-z0-9._-])")
    with open(path, "rb") as f:
        data = f.read()
    out, n = old.subn(os.path.join(parent, fill).encode(), data)
    assert len(out) == len(data)
    left = 0
    if len(name) >= 4:  # a shorter name is found in any file by chance
        left = len(re.findall(re.escape(name.encode()), out, re.I)) + out.count(name.encode("utf-16le"))
    if n:
        with open(path, "wb") as f:
            f.write(out)
    print("%s: %d home paths replaced, %d other mentions of the folder name left" % (path, n, left))
    return left == 0


def main():
    home = (os.environ.get("AZUR_SCRUB_HOME") or os.path.expanduser("~")).rstrip("/")
    if len(sys.argv) < 2 or not os.path.basename(home) or not os.path.dirname(home).strip("/"):
        sys.exit("usage: scrub-home.py <file>...   (home folder: %s)" % home)
    ok = [scrub(p, home) for p in sys.argv[1:]]
    sys.exit(0 if all(ok) else 1)


if __name__ == "__main__":
    main()
