"""Facts for the omarig-host-test skill (OMARIG-131, A47 in docs/security.md): the platform, the
tools, and which repository a fix goes to. It makes no network call and reads no token: what a git
host answered comes in on stdin.

  host_facts.py platform [--uname <s>] [--proc-version <text>] [--wsl <name>]
      linux, macos, wsl, windows or unknown; the options replace what the computer says (tests)
  host_facts.py tools [--uname <s>] [--os-release <file>] [--product-version <text>]
      the OS family, the distro and its version, the architecture and the tools' versions; exit 1 if
      a needed tool is missing; the options replace what the computer says (tests)
  host_facts.py repo --install-sh <file> [--forge github|gitlab] [--parent <path>]
      stdin: the origin's address, not an argument: it can hold a token, and other accounts on the
      computer can list arguments. JSON: the case (a the public repo, b a fork, c anything else), the
      git host, the path, the target, and the parts of a push address in the origin's own form.
      --forge names the kind of a host other than github.com and gitlab.com, --parent the repository
      a fork comes from.
  host_facts.py project --forge github|gitlab
      stdin: the git host's answer about one project. JSON: write (yes, no, unknown), the default
      branch and the parent; anything missing or unreadable is unknown or null.
Exit 2 for wrong arguments or an origin the skill can't use.
"""
import argparse
import json
import os
import platform as host
import re
import shutil
import subprocess
import sys

NEEDED = ("bash", "git", "python3", "ssh")
OPTIONAL = ("limactl", "herdr-app", "gh", "glab", "shellcheck", "shfmt", "gitleaks")
VERSION_ARGS = {"ssh": "-V", "gitleaks": "version"}
KINDS = {"github.com": "github", "gitlab.com": "gitlab"}
# SSH over the HTTPS port: https://docs.github.com/en/authentication/troubleshooting-ssh/using-ssh-over-the-https-port
# and https://docs.gitlab.com/user/gitlab_com/#alternative-ssh-port
ALIASES = {"ssh.github.com": "github.com", "altssh.gitlab.com": "gitlab.com"}
HOST_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9.-]*")
SEGMENT_RE = re.compile(r"[A-Za-z0-9_.~][A-Za-z0-9_.~-]*")
URL_RE = re.compile(r"(?P<scheme>https?|ssh|git)://(?:(?P<user>[^/@]*)@)?(?P<host>[^/:@]+)"
                    r"(?::(?P<port>[0-9]{1,5}))?/(?P<path>.+)")
SCP_RE = re.compile(r"(?:(?P<user>[^/@:]+)@)?(?P<host>[^/:@]+):(?P<path>.+)")
PUBLIC_RE = re.compile(r"\$\{OMARIG_REPO:-([^}]+)\}")
DEVELOPER = 30  # https://docs.gitlab.com/api/access_requests/#valid-access-levels


def platform_name(uname, proc_version, wsl):
    """The platform word for what uname -s, /proc/version and WSL_DISTRO_NAME say."""
    if uname == "Linux":
        return "wsl" if wsl or "microsoft" in proc_version.lower() else "linux"
    if uname == "Darwin":
        return "macos"
    if not uname or uname.upper().startswith(("MINGW", "MSYS", "CYGWIN", "WINDOWS")):
        return "windows"
    return "unknown"


def read_text(path):
    """A file's text, or nothing if it can't be read."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def os_family():
    """The OS family and version, without the computer's name."""
    if platform_name(os.uname().sysname, "", "") == "macos":
        return "macOS " + host.mac_ver()[0]
    found = dict(re.findall(r'^(ID|ID_LIKE|VERSION_ID)="?([^"\n]*)"?$',
                            read_text("/etc/os-release"), re.M))
    names = " ".join(found[k] for k in ("ID", "VERSION_ID") if found.get(k))
    like = found.get("ID_LIKE")
    return "Linux " + (names or "(unknown)") + (f" (like {like})" if like else "")


def distro(uname, os_release, product_version):
    """The distro's ID and version (macOS: its version), only characters such names have: the
    report's verdict names it."""
    if platform_name(uname, "", "") == "macos":
        words = [product_version]
    else:
        found = dict(re.findall(r"""^(ID|VERSION_ID)=["']?([^"'\n]*)["']?$""", os_release, re.M))
        words = [found.get("ID", ""), found.get("VERSION_ID", "")]
    words = [re.sub(r"[^A-Za-z0-9._-]", "", w)[:40] for w in words]
    return " ".join(w for w in words if w) or "unknown"


def product_version():
    """The macOS version sw_vers names, or nothing."""
    try:
        got = subprocess.run(["sw_vers", "-productVersion"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return ""
    return got.stdout.decode("utf-8", "replace").strip()


def tool_version(name):
    """The first line a tool prints about its version, or None if it is missing."""
    if not shutil.which(name):
        return None
    try:
        got = subprocess.run([name, VERSION_ARGS.get(name, "--version")], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10)
        lines = got.stdout.decode("utf-8", "replace").strip().splitlines()
    except (OSError, subprocess.SubprocessError):
        lines = []
    return lines[0][:100] if lines else "there (version unknown)"


def print_tools(args):
    """Prints the facts; 1 if a tool the run needs is missing."""
    uname = args.uname or os.uname().sysname
    version = args.product_version
    if version is None and platform_name(uname, "", "") == "macos":
        version = product_version()
    print(f"os: {os_family()}\ndistro: {distro(uname, read_text(args.os_release), version or '')}"
          f"\narch: {os.uname().machine}")
    versions = {name: tool_version(name) for name in NEEDED + OPTIONAL}
    for name, version in versions.items():
        print(f"{name}: {version or 'missing'}")
    missing = [name for name in NEEDED if not versions[name]]
    if missing:
        print("missing, install first: " + ", ".join(missing))
    return 1 if missing else 0


def valid_path(path, forge):
    """Whether a repository path is plain names (two on GitHub, two or more on GitLab)."""
    parts = path.split("/")
    if not all(SEGMENT_RE.fullmatch(p) and p not in (".", "..") for p in parts):
        return False
    return {"github": len(parts) == 2, "gitlab": len(parts) >= 2}.get(forge, True)


def parse_origin(url):
    """An origin URL as host, path, web address and push-address parts, or None if it is a local
    path or has characters a repository address doesn't need."""
    found = URL_RE.fullmatch(url) or (None if "://" in url else SCP_RE.fullmatch(url))
    if not found:
        return None
    parts = found.groupdict()
    scheme, port, path = parts.get("scheme"), parts.get("port"), parts["path"]
    slash = "/" if not scheme and path.startswith("/") else ""
    path = path.strip("/")
    suffix = ".git" if path.endswith(".git") else ""
    path = path[:len(path) - len(suffix)]
    name, user = parts["host"].lower(), parts["user"]
    if not HOST_RE.fullmatch(name) or not valid_path(path, None):
        return None
    if user and not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", user) and scheme != "https" \
            and scheme != "http":
        return None
    at = f":{port}" if port else ""
    if scheme in ("http", "https"):
        # The user part of a web address can be a token, so it is dropped as a whole.
        prefix, web = f"{scheme}://{name}{at}/", f"{scheme}://{name}{at}"
    else:
        login = f"{user}@" if user else ""
        prefix = f"{scheme}://{login}{name}{at}/" if scheme else f"{login}{name}:{slash}"
        web = f"https://{ALIASES.get(name, name)}"
    return {"host": ALIASES.get(name, name), "path": path, "prefix": prefix, "suffix": suffix,
            "web": web}


def same_repo(one, other):
    """Whether two parsed addresses name one repository."""
    return (one["host"], one["path"].lower()) == (other["host"], other["path"].lower())


def repo_facts(address, args):
    """The facts about the origin, or an error text."""
    origin = parse_origin(address)
    if not origin:
        return "origin is not an address of a repository on a git host; no pull request is possible"
    default = PUBLIC_RE.search(read_text(args.install_sh))
    public = parse_origin(default.group(1)) if default else None
    if not public:
        return "install.sh names no public repository (OMARIG_REPO)"
    forge = KINDS.get(origin["host"]) or args.forge or "other"
    if not valid_path(origin["path"], forge):
        return "the origin's path is not a repository of its git host"
    if args.parent and not valid_path(args.parent, forge):
        return "the parent is not a repository path"
    case, target = "c", origin["path"]
    if same_repo(origin, public):
        case = "a"
    elif args.parent and args.parent.lower() != origin["path"].lower():
        case, target = "b", args.parent
    web = origin["web"]
    return {"case": case, "forge": forge, "host": origin["host"],
            "api_host": web.split("://", 1)[1], "path": origin["path"], "target": target,
            "url": origin["prefix"] + origin["path"] + origin["suffix"],
            "url_prefix": origin["prefix"], "url_suffix": origin["suffix"], "web": web}


def level(access):
    """An access level from GitLab's answer, or None."""
    value = access.get("access_level") if isinstance(access, dict) else None
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def project_facts(forge, text):
    """What a project's answer says about writing, the default branch and the parent."""
    try:
        got = json.loads(text)
    except ValueError:
        got = None
    got = got if isinstance(got, dict) else {}
    rights = got.get("permissions")
    rights = rights if isinstance(rights, dict) else {}
    write = "unknown"
    if forge == "github":
        # https://docs.github.com/en/rest/repos/repos#get-a-repository
        push = rights.get("push")
        write = {True: "yes", False: "no"}[push] if isinstance(push, bool) else "unknown"
        parent, name = got.get("parent"), "full_name"
    else:
        # https://docs.gitlab.com/api/projects/#retrieve-a-project: either entry can be null.
        levels = [n for n in (level(rights.get("project_access")),
                              level(rights.get("group_access"))) if n is not None]
        if levels:
            write = "yes" if max(levels) >= DEVELOPER else "no"
        parent, name = got.get("forked_from_project"), "path_with_namespace"
    parent = parent.get(name) if isinstance(parent, dict) else None
    branch = got.get("default_branch")
    return {"write": write, "default_branch": branch if isinstance(branch, str) else None,
            "parent": parent if isinstance(parent, str) and valid_path(parent, forge) else None}


def main(argv):
    parser = argparse.ArgumentParser(prog="host_facts.py")
    sub = parser.add_subparsers(dest="what", required=True)
    plat = sub.add_parser("platform")
    plat.add_argument("--uname")
    plat.add_argument("--proc-version")
    plat.add_argument("--wsl")
    tools = sub.add_parser("tools")
    tools.add_argument("--uname")
    tools.add_argument("--os-release", default="/etc/os-release")
    tools.add_argument("--product-version")
    repo = sub.add_parser("repo")
    repo.add_argument("--install-sh", required=True)
    repo.add_argument("--forge", choices=("github", "gitlab"))
    repo.add_argument("--parent")
    project = sub.add_parser("project")
    project.add_argument("--forge", choices=("github", "gitlab"), required=True)
    args = parser.parse_args(argv)
    if args.what == "platform":
        # Python on Windows has no os.uname.
        uname = args.uname if args.uname is not None else \
            (os.uname().sysname if hasattr(os, "uname") else "")
        proc = args.proc_version if args.proc_version is not None else read_text("/proc/version")
        wsl = args.wsl if args.wsl is not None else os.environ.get("WSL_DISTRO_NAME", "")
        print(platform_name(uname, proc, wsl))
        return 0
    if args.what == "tools":
        return print_tools(args)
    if args.what == "project":
        text = sys.stdin.buffer.read().decode("utf-8", "replace")
        print(json.dumps(project_facts(args.forge, text)))
        return 0
    address = sys.stdin.buffer.read().decode("utf-8", "replace").rstrip("\r\n")
    facts = repo_facts(address, args)
    if isinstance(facts, str):
        print(f"host_facts.py: {facts}", file=sys.stderr)
        return 2
    print(json.dumps(facts))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
