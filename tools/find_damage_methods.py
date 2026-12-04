#!/usr/bin/env python3
"""List DMC5 methods that take a given type (default app.HitController.DamageInfo).

Input: il2cpp_dump.json written by REFramework
(DeveloperTools -> ObjectExplorer -> "Dump il2cpp json Only"). It lands in the
game folder, or in %APPDATA%/REFramework/DevilMayCry5 when the game folder is
not writable.

Usage:
    python tools/find_damage_methods.py <il2cpp_dump.json> [--param TYPE] [--json out.json]
                                        [--name-filter SUBSTR] [--all-types]

By default only types related to characters, players, enemies, hits and
networking are printed; --all-types prints every type.
"""
import argparse
import json
import re
import sys

DEFAULT_PARAM = "app.HitController.DamageInfo"
INTERESTING = re.compile(r"(player|character|enemy|hit|damage|network|shell|catch|guard|em\d{4}|pl\d{4})", re.I)


def method_name(key, entry):
    """Dump keys are name + method index; strip the index back off."""
    mid = entry.get("id")
    if mid is not None:
        suffix = str(mid)
        if key.endswith(suffix) and len(key) > len(suffix):
            return key[: -len(suffix)]
    return key


def parent_chain(dump, name, limit=12):
    chain = []
    cur = dump.get(name, {}).get("parent")
    while cur and len(chain) < limit:
        chain.append(cur)
        cur = dump.get(cur, {}).get("parent")
    return chain


def collect(dump, param_type, name_filter=None, all_types=False):
    found = []
    for tname, tentry in dump.items():
        if not isinstance(tentry, dict):
            continue
        methods = tentry.get("methods") or {}
        if not isinstance(methods, dict):
            continue
        for key, m in methods.items():
            if not isinstance(m, dict):
                continue
            params = m.get("params") or []
            if not any(isinstance(p, dict) and p.get("type") == param_type for p in params):
                continue
            name = method_name(key, m)
            if name_filter and name_filter.lower() not in name.lower():
                continue
            if not all_types and not INTERESTING.search(tname):
                continue
            sig = "%s(%s)" % (name, ", ".join(p.get("type", "?") for p in params if isinstance(p, dict)))
            ret = (m.get("returns") or {}).get("type", "?")
            found.append({
                "type": tname,
                "method": name,
                "signature": sig,
                "returns": ret,
                "flags": m.get("flags", ""),
                "function": m.get("function", ""),
                "parents": parent_chain(dump, tname),
            })
    found.sort(key=lambda r: (r["type"], r["method"]))
    return found


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dump")
    ap.add_argument("--param", default=DEFAULT_PARAM)
    ap.add_argument("--json", dest="json_out")
    ap.add_argument("--name-filter")
    ap.add_argument("--all-types", action="store_true")
    args = ap.parse_args(argv)

    with open(args.dump, "r", encoding="utf-8", errors="replace") as fh:
        dump = json.load(fh)

    rows = collect(dump, args.param, args.name_filter, args.all_types)
    last = None
    for r in rows:
        if r["type"] != last:
            last = r["type"]
            chain = " <- ".join(r["parents"][:4])
            print("\n%s%s" % (r["type"], ("   [" + chain + "]") if chain else ""))
        print("    %-70s -> %s %s" % (r["signature"], r["returns"], r["flags"]))
    print("\n%d methods take %s" % (len(rows), args.param), file=sys.stderr)

    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as fh:
            json.dump(rows, fh, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
