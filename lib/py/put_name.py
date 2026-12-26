"""The file-name rules of omarig put (OMARIG-102, A44 in docs/security.md), on the host. The same
rules as put_name_error in vm/omarig-vm, in the same order and words; tests/py.sh holds both to one
list of names. Rules: valid UTF-8, 1 to 255 bytes, no /, no control character (C0 with NUL, DEL,
C1), not . or .. and no leading dot.

  put_name.py name <file name>   the name as hex on stdout, exit 0; or the broken rule, exit 1
  put_name.py hex <hex> <sent>   a name from the VM's answer, <sent> the hex put sent: the name on
                                 stdout, exit 0; exit 1 (nothing printed) for anything that isn't
                                 lowercase hex of a valid name the VM may store <sent> as (the name,
                                 or name-2.ext … name-99.ext as put_names in vm/omarig-vm makes
                                 them). The answer is VM data and untrusted.
Exit 2 for wrong arguments.
"""
import os
import re
import sys

HEX_RE = re.compile(r"(?:[0-9a-f]{2}){1,255}")
SUFFIX_MAX = 99  # PUT_SUFFIX_MAX in vm/omarig-vm


def name_error(name):
    """Why a file name (bytes) can't be stored, or None."""
    if not 1 <= len(name) <= 255:
        return "a file name has 1 to 255 bytes"
    try:
        text = name.decode("utf-8")
    except UnicodeDecodeError:
        return "the file name is not valid UTF-8"
    if "/" in text:
        return "the file name contains /"
    if any(ord(c) < 0x20 or 0x7F <= ord(c) <= 0x9F for c in text):
        return "the file name contains a control character"
    if text.startswith("."):
        return "the file name starts with a dot"
    return None


def stored_names(name):
    """The names the VM may store a sent name (str) as, in its order: put_names in vm/omarig-vm (the
    name, then name-2.ext … name-99.ext split at the last dot, each shortened at a character boundary
    to at most 255 bytes); tests/put-names.py holds both to one list."""
    yield name
    stem, dot, ext = name.rpartition(".") if "." in name else (name, "", "")
    for n in range(2, SUFFIX_MAX + 1):
        tail, cut = f"-{n}{dot}{ext}", stem
        while cut and len((cut + tail).encode()) > 255:
            cut = cut[:-1]
        if cut:
            yield cut + tail


def stored_name(answer, sent):
    """The name in the VM's answer (hex), or None unless it is valid and one the VM may store the sent
    name (hex) as (N1 of the security review: a forged answer can't name another file)."""
    if not HEX_RE.fullmatch(answer) or not HEX_RE.fullmatch(sent):
        return None
    got, put = bytes.fromhex(answer), bytes.fromhex(sent)
    if name_error(got) or name_error(put):
        return None
    got = got.decode("utf-8")
    return got if got in stored_names(put.decode("utf-8")) else None


def main(argv):
    if not (argv[:1] == ["name"] and len(argv) == 2 or argv[:1] == ["hex"] and len(argv) == 3):
        print("usage: put_name.py name <file name> | hex <hex> <sent hex>", file=sys.stderr)
        return 2
    if argv[0] == "name":
        name = os.fsencode(argv[1])
        err = name_error(name)
        print(err if err else name.hex())
        return 1 if err else 0
    got = stored_name(argv[1], argv[2])
    if got is None:
        return 1
    print(got)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
