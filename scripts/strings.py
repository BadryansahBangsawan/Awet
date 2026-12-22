#!/usr/bin/env python3
"""Check Resources/strings/*.json against every t("...") key in Sources.

Usage: scripts/strings.py [--list] [--root DIR]
  --list  print the keys found in the code, one JSON string per line
Exit code 1 when a key is missing, unused, mismatched in placeholders, or cannot be read from the code.
"""
import argparse
import json
import re
import sys
from pathlib import Path

SPEC = re.compile(r"%(?:%|(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z)?[@diufFeEgGxXsc])")
ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}
OPEN, CLOSE = "([{", ")]}"


def read_string(src, i):
    """Read the literal starting at src[i] (a quote or #). Returns (value, end, interpolated)."""
    hashes = 0
    while src[i] == "#":
        hashes, i = hashes + 1, i + 1
    quote = '"""' if src.startswith('"""', i) else '"'
    i += len(quote)
    end, escape = quote + "#" * hashes, "\\" + "#" * hashes
    out, interpolated = [], False
    while i < len(src) and not src.startswith(end, i):
        if not src.startswith(escape, i):
            out.append(src[i])
            i += 1
            continue
        i += len(escape)
        c = src[i]
        if c == "(":
            interpolated, depth = True, 1
            i += 1
            while depth:
                if src[i] == '"':
                    i = read_string(src, i)[1]
                    continue
                depth += {"(": 1, ")": -1}.get(src[i], 0)
                i += 1
            out.append("\\()")
        elif c == "u":
            close = src.index("}", i)
            out.append(chr(int(src[i + 2:close], 16)))
            i = close + 1
        elif c == "\n" or (c in " \t" and quote == '"""'):
            # line continuation in a multi-line literal; marked so the indent pass can join lines
            out.append("\x01")
            i = src.index("\n", i)
        else:
            out.append(ESCAPES.get(c, c))
            i += 1
    value = "".join(out)
    if quote == '"""':
        lines = value.split("\n")[1:]
        indent = len(lines[-1])
        value = "\n".join(line[indent:] for line in lines[:-1]).replace("\x01\n", "")
    return value, i + len(end), interpolated


def tokens(src):
    """(kind, value, line) for strings, identifiers and punctuation; comments are dropped."""
    i, line = 0, 1
    while i < len(src):
        c, start = src[i], i
        if c.isspace():
            i += 1
        elif src.startswith("//", i):
            i = src.find("\n", i)
            i = len(src) if i < 0 else i
        elif src.startswith("/*", i):
            depth, i = 1, i + 2
            while depth and i < len(src):
                step = 2 if src.startswith(("/*", "*/"), i) else 1
                depth += 1 if src.startswith("/*", i) else -1 if src.startswith("*/", i) else 0
                i += step
        elif c == '"' or re.compile(r'#+"').match(src, i):
            value, i, interpolated = read_string(src, i)
            yield ("interpolated" if interpolated else "string", value, line)
        elif c.isalpha() or c == "_":
            while i < len(src) and (src[i].isalnum() or src[i] == "_"):
                i += 1
            yield ("name", src[start:i], line)
        else:
            i += 1
            yield ("punct", c, line)
        line += src.count("\n", start, i)


def first_argument(toks, i):
    """Tokens of the first argument of the call whose "(" is toks[i]."""
    depth, arg = 0, []
    for tok in toks[i + 1:]:
        kind, value, _ = tok
        if kind == "punct":
            if depth == 0 and value in ",)":
                break
            depth += 1 if value in OPEN else -1 if value in CLOSE else 0
        arg.append(tok)
    return arg


def keys_in(arg):
    """Keys named by an argument: literals joined with +, possibly as the branches of a ternary."""
    groups, depth, joined, skip = [], 0, False, False
    for n, (kind, value, _) in enumerate(arg):
        if kind == "punct":
            depth += 1 if value in OPEN else -1 if value in CLOSE else 0
            joined = value == "+" and bool(groups)
            # a literal compared with == or != belongs to the condition
            skip = value == "="
            continue
        if kind == "string" and depth == 0 and not skip:
            compared = n + 2 < len(arg) and arg[n + 1][1] in ("=", "!") and arg[n + 2][1] == "="
            if joined:
                groups[-1] += value
            elif not compared:
                groups.append(value)
        joined = skip = False
    return groups


def collect(root):
    keys, problems = {}, []
    for path in sorted((root / "Sources").rglob("*.swift")):
        relative = path.relative_to(root)
        if any("legacy" in part.lower() for part in relative.parts):
            continue
        toks = list(tokens(path.read_text(encoding="utf-8")))
        for i in range(len(toks) - 1):
            if toks[i][:2] != ("name", "t") or toks[i + 1][:2] != ("punct", "("):
                continue
            if i and (toks[i - 1][1] in (".", "func")):
                continue
            where = f"{relative}:{toks[i][2]}"
            arg = first_argument(toks, i + 1)
            found = keys_in(arg)
            if not found or any(kind == "interpolated" for kind, _, _ in arg):
                problems.append(f"{where}: t() needs a literal key, with %@ for values")
            for key in found:
                keys.setdefault(key, []).append(where)
    return keys, problems


def placeholders(text):
    """Format specifiers by argument position, then the number of literal percent signs."""
    args, percents, position = {}, 0, 0
    for match in SPEC.finditer(text):
        if match.group(0) == "%%":
            percents += 1
            continue
        position += 1
        args[int(match.group(1) or position)] = re.sub(r"\d+\$", "", match.group(0))
    return [args[k] for k in sorted(args)], percents


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    options = parser.parse_args()
    keys, problems = collect(options.root)
    if options.list:
        for key, places in keys.items():
            print(json.dumps(key, ensure_ascii=False), places[0])
        return 0
    tables = sorted((options.root / "Resources" / "strings").glob("*.json"))
    if not tables:
        problems.append("Resources/strings has no language file")
    for file in tables:
        pairs = json.loads(file.read_text(encoding="utf-8"), object_pairs_hook=list)
        table = dict(pairs)
        name = file.relative_to(options.root)
        if len(table) != len(pairs):
            seen = set()
            problems += [f"{name}: duplicate key {k!r}" for k, _ in pairs if k in seen or seen.add(k)]
        problems += [f"{name}: missing {k!r} ({keys[k][0]})" for k in keys if k not in table]
        problems += [f"{name}: unused {k!r}" for k in table if k not in keys]
        problems += [f"{name}: empty {k!r}" for k, v in table.items() if not v.strip()]
        problems += [f"{name}: placeholders differ {k!r} -> {v!r}"
                     for k, v in table.items() if placeholders(k) != placeholders(v)]
    for problem in problems:
        print(problem)
    print(f"{len(keys)} keys, {len(tables)} language file(s), {len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
