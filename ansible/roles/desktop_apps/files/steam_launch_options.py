"""Set Steam launch options for mail's Steam games.

Launch options live in each Steam account's
<Steam>/userdata/<account id>/config/localconfig.vdf, under
UserLocalConfigStore > Software > Valve > Steam > apps > <appid> >
LaunchOptions. Steam rewrites that file when it exits, so this only
edits it while Steam is closed. Everything else in the file is kept as
it was; the file is backed up (localconfig.vdf.bak) before a write.

Deployed by the desktop_apps role (files/steam_launch_options.py) and
run by it, and by the nightly maintenance task (which closes Steam for
it when something needs changing).

Usage:
  python steam_launch_options.py --steam <Steam dir> --options <json> [--check]

The options file is a JSON list of {"appid", "name", "options"}.

Exit codes: 0 done (or nothing to do), 1 error, 2 changes needed
(--check), 3 changes needed but Steam is running.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys

CONFIG_PATH = ["UserLocalConfigStore", "Software", "Valve", "Steam", "apps"]


class VdfError(Exception):
    pass


# --- Steam's text KeyValues format ------------------------------------
#
# Strings are kept as written (escapes included), so whatever isn't
# changed is written back exactly. An object is a list of [key, value]
# pairs, value being a string or another list, so order and duplicate
# keys survive too.


def _tokens(text):
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c.isspace():
            i += 1
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif c in "{}":
            yield c
            i += 1
        elif c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            if j >= n:
                raise VdfError("unterminated string at offset {}".format(i))
            yield ("str", text[i + 1:j])
            i = j + 1
        else:
            # Unquoted token, or a [$CONDITION] (kept as a plain token).
            j = i
            while j < n and not text[j].isspace() and text[j] not in '{}"':
                j += 1
            yield ("str", text[i:j])
            i = j


def parse(text):
    tokens = list(_tokens(text))
    pos = 0

    def obj(top):
        nonlocal pos
        items = []
        while pos < len(tokens):
            tok = tokens[pos]
            if tok == "}":
                if top:
                    raise VdfError("unexpected }")
                pos += 1
                return items
            if tok == "{":
                raise VdfError("unexpected {")
            pos += 1
            if pos >= len(tokens):
                raise VdfError("key {!r} has no value".format(tok[1]))
            nxt = tokens[pos]
            if nxt == "{":
                pos += 1
                items.append([tok[1], obj(False)])
            elif nxt == "}":
                raise VdfError("key {!r} has no value".format(tok[1]))
            else:
                pos += 1
                items.append([tok[1], nxt[1]])
                # A trailing [$CONDITION] belongs to the pair; drop it.
                if pos < len(tokens) and tokens[pos] != "}" and tokens[pos] != "{" \
                        and tokens[pos][1].startswith("[") and tokens[pos][1].endswith("]"):
                    pos += 1
        if not top:
            raise VdfError("missing }")
        return items

    return obj(True)


def dump(items, depth=0):
    out = []
    tab = "\t" * depth
    for key, value in items:
        if isinstance(value, list):
            out.append('{}"{}"\n{}{{\n'.format(tab, key, tab))
            out.append(dump(value, depth + 1))
            out.append("{}}}\n".format(tab))
        else:
            out.append('{}"{}"\t\t"{}"\n'.format(tab, key, value))
    return "".join(out)


def escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


def unescape(s):
    out, i = [], 0
    while i < len(s):
        if s[i] == "\\" and i + 1 < len(s):
            out.append({"n": "\n", "t": "\t"}.get(s[i + 1], s[i + 1]))
            i += 2
        else:
            out.append(s[i])
            i += 1
    return "".join(out)


def _child(items, key, create):
    """The object under `key` (case-insensitive), created if asked."""
    for k, v in items:
        if k.lower() == key.lower() and isinstance(v, list):
            return v
    if not create:
        return None
    new = []
    items.append([key, new])
    return new


def set_launch_options(tree, appid, options):
    """Set one app's LaunchOptions; returns whether anything changed."""
    node = tree
    for key in CONFIG_PATH + [str(appid)]:
        node = _child(node, key, create=True)
    for pair in node:
        if pair[0].lower() == "launchoptions" and not isinstance(pair[1], list):
            if unescape(pair[1]) == options:
                return False
            pair[1] = escape(options)
            return True
    node.append(["LaunchOptions", escape(options)])
    return True


# --- Steam and the files ----------------------------------------------


def steam_running():
    out = subprocess.run(
        ["tasklist", "/FI", "IMAGENAME eq steam.exe", "/NH"],
        capture_output=True, text=True,
    ).stdout
    return "steam.exe" in out.lower()


def config_files(steam_dir):
    userdata = os.path.join(steam_dir, "userdata")
    if not os.path.isdir(userdata):
        return []
    files = []
    for account in sorted(os.listdir(userdata)):
        path = os.path.join(userdata, account, "config", "localconfig.vdf")
        if account != "0" and os.path.isfile(path):
            files.append(path)
    return files


def plan(path, options):
    """The file's new text and the names of the apps that change."""
    with open(path, encoding="utf-8") as f:
        tree = parse(f.read())
    changed = [o["name"] for o in options
               if set_launch_options(tree, o["appid"], o["options"])]
    return dump(tree), changed


def write(path, text):
    shutil.copy2(path, path + ".bak")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    parse(text)  # never leave Steam a file it can't read
    os.replace(tmp, path)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--steam", required=True, help="Steam install dir")
    parser.add_argument("--options", required=True, help="JSON list of launch options")
    parser.add_argument("--check", action="store_true",
                        help="only report whether anything needs changing")
    args = parser.parse_args(argv)

    with open(args.options, encoding="utf-8") as f:
        options = json.load(f)
    files = config_files(args.steam)
    if not files:
        print("no Steam accounts with a localconfig.vdf; nothing to do")
        return 0

    pending = []
    for path in files:
        try:
            text, changed = plan(path, options)
        except (OSError, VdfError) as e:
            print("ERROR: {}: {}".format(path, e))
            return 1
        if changed:
            pending.append((path, text, changed))

    if not pending:
        print("unchanged")
        return 0
    for path, _, changed in pending:
        print("needs: {} ({})".format(", ".join(changed), path))
    if args.check:
        return 2
    if steam_running():
        print("pending: Steam is running; close it, or let the nightly maintenance task apply them")
        return 3
    for path, text, changed in pending:
        write(path, text)
        print("changed: {} ({})".format(", ".join(changed), path))
    return 0


if __name__ == "__main__":
    sys.exit(main())
