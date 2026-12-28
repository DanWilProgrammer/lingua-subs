"""Keeps the repository consistent, so a change in one place cannot
quietly leave another place out of date."""
import os, re

from fake_mpv import ROOT, check
from sample_video import watched_video


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read()


def setting_names():
    """Every setting with a default in settings.lua or style.lua."""
    settings = read("lingua-subs", "lib", "settings.lua")
    style = read("lingua-subs", "lib", "style.lua")
    body = settings[settings.index("local o = {"):settings.index("for key, value in pairs")]
    look = style[style.index("defaults"):]
    look = look[:look.index("\n}\n")]
    return set(re.findall(r"^\s+([a-z_]+)\s*=", body + look, re.M))


def test_documented_settings():
    print("settings, docs and versions agree")
    example = set(re.findall(r"^#([a-z_]+)=", read("lingua_subs.conf.example"), re.M))
    code = setting_names()
    check("every setting is explained in lingua_subs.conf.example", not code - example, sorted(code - example))
    check("the example has no settings the plugin does not know", not example - code, sorted(example - code))

    readme = read("README.md")
    keys = re.findall(r'^\s+(key_[a-z_]+) = "([^"]*)"', read("lingua-subs", "lib", "settings.lua"), re.M)
    shown = lambda k: k.replace("Ctrl+LEFT", "Ctrl+Left").replace("Ctrl+RIGHT", "Ctrl+Right").lower()
    missing = [n for n, k in keys if k and shown(k) not in readme.lower()]
    check("the README lists every default key", not missing, missing)

    version = re.search(r'S\.VERSION = "([^"]+)"', read("lingua-subs", "lib", "settings.lua")).group(1)
    latest = re.search(r"^## (\S+)", read("CHANGELOG.md"), re.M).group(1)
    check("CHANGELOG starts with the version in settings.lua", latest == version, (latest, version))
    check("VERSION, which update checks read, says the same", read("VERSION").strip() == version, read("VERSION").strip())


def test_shared_functions_exist():
    print("modules: every shared function is defined")
    lua = ""
    for folder, _, files in os.walk(os.path.join(ROOT, "lingua-subs")):
        lua += "".join(read(folder, f) for f in files if f.endswith(".lua"))
    called = set(re.findall(r"\bS\.([a-z_]+)\(", lua))
    defined = set(re.findall(r"function S\.([a-z_]+)\(", lua)) | set(re.findall(r"\bS\.([a-z_]+)\s*=", lua))
    check("nothing calls an S.function that no module defines", not called - defined, sorted(called - defined))


def test_menus_lead_somewhere():
    print("menus: every entry has an action behind it")
    p = watched_video()
    p.lua('require("lib.shared").o.word_lookup = true')
    p.key("menu")
    p.lua("time_pos = 0.5")
    p.key("lookup")
    p.action("lookup", "xalpha")
    actions = set(p.lua("local t = {} for k in pairs(require('lib.shared').actions) do t[#t + 1] = k end "
                        "return table.concat(t, ',')").split(","))
    used, count = set(), 0

    def walk(node):
        nonlocal count
        value = node.get("value")
        if isinstance(value, list) and value[:1] == ["script-message-to"]:
            used.add(value[3])
            count += 1
        for child in node.get("items", []):
            walk(child)

    for _, menu in p.menus:
        walk(menu)
    check(f"all {count} menu entries call an existing action", count > 40 and not used - actions, sorted(used - actions))

    # uosc finds submenus by id and crashes when two share one
    def ids(node, found):
        if node.get("items"):
            if node.get("id"):
                found.append(node["id"])
            for child in node["items"]:
                ids(child, found)
        return found
    clashes = []
    for _, menu in p.menus:
        found = ids(menu, [])
        clashes += sorted({i for i in found if found.count(i) > 1})
    check("no two submenus share an id (uosc crashes on that)", not clashes, clashes)


def test_service_list():
    print("install/services.txt")
    rows = [[f.strip() for f in line.split("|")] for line in read("install", "services.txt").splitlines()
            if "|" in line and not line.lstrip().startswith("#")]
    check("every service has five fields", all(len(r) == 5 for r in rows), [r[0] for r in rows if len(r) != 5])
    names = [r[0] for r in rows]
    check("service names are unique", len(names) == len(set(names)), names)
    check("online services use https", all(r[2].startswith("https://") or "localhost" in r[2] or r[0] == "custom" for r in rows))


def test_no_leftovers():
    print("no leftovers in the code")
    markers = re.compile(r"\b(TODO|FIXME|XXX|HACK)\b")
    found = []
    for folder in ("lingua-subs", "install", "tools"):
        for path, _, files in os.walk(os.path.join(ROOT, folder)):
            for name in files:
                if not name.endswith((".lua", ".sh", ".ps1", ".py", ".txt", ".conf", ".md")):
                    continue
                for n, line in enumerate(read(path, name).splitlines(), 1):
                    if markers.search(line):
                        found.append(f"{os.path.relpath(os.path.join(path, name), ROOT)}:{n}")
    check("no TODOs or FIXMEs left in the shipped files", not found, found)
