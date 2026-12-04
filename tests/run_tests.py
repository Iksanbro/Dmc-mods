#!/usr/bin/env python3
"""Run the DMC5 PvP Fix Lua tests in a Lua 5.4 runtime (pip install lupa).

The real mod runs inside REFramework (Lua 5.4). These tests load the same
files against tests/mock_reframework.lua, so they check the mod's logic and
that it does not throw, not the game itself.
"""
import pathlib
import sys

from lupa import lua54

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD_ROOT = ROOT / "reframework" / "autorun"
TESTS = ROOT / "tests"


def main() -> int:
    lua = lua54.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(
        f'package.path = "{TESTS.as_posix()}/?.lua;{MOD_ROOT.as_posix()}/?.lua;" .. package.path\n'
        f'MOD_ROOT = "{MOD_ROOT.as_posix()}"'
    )
    # Syntax check every mod file first.
    for path in sorted(MOD_ROOT.rglob("*.lua")):
        ok, err = lua.eval(f'(function() local f, e = loadfile("{path.as_posix()}"); return f ~= nil, e end)()')
        if not ok:
            print(f"SYNTAX ERROR {path}: {err}")
            return 1
    results = lua.eval('dofile("' + (TESTS / "test_pvp.lua").as_posix() + '")')
    passed, failed = results["passed"], results["failed"]
    for msg in results["messages"].values():
        print(msg)
    mock = lua.eval('require("mock_reframework")')
    if failed:
        print("--- mod log ---")
        for line in list(mock["logs"].values())[-40:]:
            print(line)
    print(f"{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
