#!/usr/bin/env python3
"""Runs every test, or only the files you name.

    pip install lupa
    python3 tests/run.py                 # everything
    python3 tests/run.py speakers look   # tests/test_speakers.py and tests/test_look.py

Each test_*.py file holds plain functions called test_something(). They
are run in the order they appear, and each check() prints one line.
"""
import importlib, inspect, os, sys, traceback

# A Windows console can't print every script the tests use; show what it
# can't as escapes instead of crashing on it.
for stream in (sys.stdout, sys.stderr):
    if hasattr(stream, "reconfigure"):
        stream.reconfigure(errors="backslashreplace")

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import fake_mpv  # noqa: E402  (after the path is set)


def main(names):
    files = sorted(f[5:-3] for f in os.listdir(HERE) if f.startswith("test_") and f.endswith(".py"))
    if names:
        unknown = [n for n in names if n not in files]
        if unknown:
            sys.exit("No such test file: " + ", ".join(unknown) + "  (there are: " + ", ".join(files) + ")")
        files = [f for f in files if f in names]

    crashed = []
    for name in files:
        module = importlib.import_module("test_" + name)
        tests = [f for n, f in vars(module).items() if n.startswith("test_") and inspect.isfunction(f)
                 and f.__module__ == module.__name__]
        for test in sorted(tests, key=lambda f: f.__code__.co_firstlineno):
            try:
                test()
            except Exception:
                traceback.print_exc()
                crashed.append(f"{name}.{test.__name__}")
                last = traceback.extract_tb(sys.exc_info()[2])[-1]
                fake_mpv.annotate("error", f"{name}.{test.__name__} crashed: {traceback.format_exc().strip().splitlines()[-1]}",
                                  last.filename if last.filename.startswith(fake_mpv.ROOT) else None, last.lineno)

    failed = fake_mpv.failures + crashed
    print()
    result = f"ALL PASSED ({fake_mpv.checks} checks)" if not failed else f"{len(failed)} FAILED: " + "; ".join(failed)
    print(result)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write(f"### Tests on {sys.platform}\n\n" + (result + "\n" if not failed else
                    f"{len(failed)} failed:\n\n" + "".join(f"- {x}\n" for x in failed)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
