#!/usr/bin/env python3
"""Looks for things that must never be published: API keys, personal
files and folder paths with a user name in them. It also lists the email
addresses on commits, which become public with the repository; those are
a warning, not a failure, because history from the project this was forked
from carries its author's address, which is public already. Run it before
making the repository public, or let git run it before every commit:

    python3 tools/check_secrets.py                  # every file and the whole history
    python3 tools/check_secrets.py --staged         # only what is about to be committed
    python3 tools/check_secrets.py --install-hook   # run --staged before every commit
"""
import os, re, subprocess, sys

KEYS = [
    ("Google API key", r"AIza[0-9A-Za-z_\-]{30,}"),
    ("OpenAI-style key", r"sk-(?:proj-|or-v1-|ant-)?[A-Za-z0-9_\-]{20,}"),
    ("Groq key", r"gsk_[A-Za-z0-9]{20,}"),
    ("Cerebras key", r"csk-[A-Za-z0-9]{20,}"),
    ("xAI key", r"xai-[A-Za-z0-9]{20,}"),
    ("GitHub token", r"gh[pousr]_[A-Za-z0-9]{30,}"),
    ("Hugging Face token", r"hf_[A-Za-z0-9]{30,}"),
    ("encrypted Windows key", r"dpapi:[A-Za-z0-9+/=]{40,}"),
    ("bearer token", r"Bearer\s+[A-Za-z0-9._\-]{24,}"),
]

# files the plugin writes for you, which hold keys, history or names
PERSONAL_FILES = re.compile(r"(lingua_subs_providers\.conf|lingua_subs_state\.json|lingua_subs_people\.json"
                            r"|lingua_subs_anki_queue\.json|lingua_subs_quota\.txt|lingua_subs_usage\.txt|sub_fastwhisper\.conf"
                            r"|translate-providers\.conf|mpv-log\.txt|\.srt|\.ass|\.tr|\.tsv|\.env)$")

# a real user name inside a home folder path; the placeholders are fine
HOME_PATHS = re.compile(r"(?i)(?:[A-Z]:\\Users\\|/home/|/Users/)(?!(?:user|you|name|me|public|runner|"
                        r"\$|%|<|\{)[\\/\s\"'])[A-Za-z0-9._-]+")


def flag(level, text):
    """On GitHub the line also goes on the run's summary page."""
    if os.environ.get("GITHUB_ACTIONS"):
        print(f"::{level}::{text}", flush=True)


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8",
                          errors="replace").stdout


def main(args):
    root = git("rev-parse", "--show-toplevel").strip()
    if not root:
        sys.exit("Run this inside the repository folder.")
    os.chdir(root)

    if "--install-hook" in args:
        hook = os.path.join(root, ".git", "hooks", "pre-commit")
        with open(hook, "w", newline="\n") as f:
            f.write("#!/bin/sh\nexec \"$(command -v python3 || command -v python)\" tools/check_secrets.py --staged\n")
        os.chmod(hook, 0o755)
        print("Installed: every commit is checked first.")
        return 0

    staged = "--staged" in args
    problems = []
    if staged:
        files = git("diff", "--cached", "--name-only", "--diff-filter=ACM").split()
        text = git("diff", "--cached", "-U0")
    else:
        files = sorted(set(git("log", "--all", "--name-only", "--format=").split()))
        text = git("log", "-p", "--all", "--no-color")
        for name in git("ls-files").splitlines():
            try:
                with open(name, encoding="utf-8", errors="replace") as f:
                    text += "\n" + f.read()
            except OSError:
                pass

    print("Checking for keys and tokens...")
    for what, pattern in KEYS:
        for found in sorted(set(re.findall(pattern, text))):
            problems.append(f"{what}: {found[:8]}...{found[-3:]}")

    print("Checking for personal files...")
    for name in files:
        if PERSONAL_FILES.search(name) and not name.startswith("tests/"):
            problems.append(f"personal file: {name}")

    print("Checking for folder paths with a user name...")
    for found in sorted(set(HOME_PATHS.findall(text))):
        problems.append(f"path with a user name: {found}")

    if not staged:
        print("Commit authors (public once the repository is):")
        for author in sorted(set(git("log", "--all", "--format=%an <%ae>").splitlines())):
            if author.endswith("users.noreply.github.com>"):
                print(f"  {author}  (private address)")
            else:
                print(f"  {author}  - this address will be public; fine if it already is, otherwise see .github/CONTRIBUTING.md")
                flag("warning", f"commit email that becomes public: {author}")

    for p in problems:
        print("  " + p)
        flag("error", p)
    if problems:
        print(f"{len(problems)} problem(s) found - fix them before publishing.")
        return 1
    print("Nothing sensitive found.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
