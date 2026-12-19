#!/usr/bin/env python3
"""Static checks for Localizable.strings / Localizable.stringsdict files.

For every resource folder that holds `*.lproj` directories, `en.lproj` is the
baseline. The script verifies that:

1. every .strings / .stringsdict file parses (UTF-8 or UTF-16 with BOM);
2. no file contains a duplicate key;
3. every language has exactly the same key set as en, per table and file type;
4. format placeholders (%@, %d, %lld, %1$@, ...) match en in kind, count and
   argument order. Positional placeholders (%2$@ %1$@) may reorder text as long
   as each argument index keeps the same type as in en. In .stringsdict files the
   format key and every plural form are checked; the zero/one/two forms may omit
   the number entirely (e.g. "One day").

Usage:
    python3 scripts/check_strings.py                 # check every language found
    python3 scripts/check_strings.py --langs zh-Hans ja
    python3 scripts/check_strings.py --root path/to/repo

Exit status is 1 when any error is found, 0 otherwise. Needs only the Python 3
standard library, so it runs on Linux without Xcode.
"""

from __future__ import annotations

import argparse
import re
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path

SKIP_DIRS = {".git", "build", "DerivedData", ".build", "node_modules", "Pods"}
BASELINE = "en"
OPTIONAL_PLURAL_FORMS = {"zero", "one", "two"}
PLURAL_FORMS = {"zero", "one", "two", "few", "many", "other"}

# printf-style specifier as accepted by Foundation's String(format:).
PLACEHOLDER = re.compile(
    r"%(?:(?P<pos>\d+)\$)?"
    r"(?P<flags>[-+ 0#']*)"
    r"(?P<width>\d+|\*)?"
    r"(?:\.(?P<prec>\d+|\*))?"
    r"(?P<length>hh|h|ll|l|q|L|z|t|j)?"
    r"(?P<conv>[@dDiuUxXoOfFeEgGaAcCsSp%])"
)
STRINGSDICT_VARIABLE = re.compile(r"%(?:(\d+)\$)?#@([A-Za-z0-9_]+)@")


# --------------------------------------------------------------------------- parsing


class ParseError(Exception):
    pass


def read_text(path: Path) -> str:
    data = path.read_bytes()
    if data.startswith(b"\xff\xfe") or data.startswith(b"\xfe\xff"):
        return data.decode("utf-16")
    if data.startswith(b"\xef\xbb\xbf"):
        data = data[3:]
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ParseError(f"not valid UTF-8: {exc}") from exc


def parse_strings(text: str) -> list[tuple[str, str, int]]:
    """Parse an old-style .strings file into (key, value, line) tuples."""
    entries: list[tuple[str, str, int]] = []
    i, n, line = 0, len(text), 1

    def skip_space_and_comments() -> None:
        nonlocal i, line
        while i < n:
            ch = text[i]
            if ch in " \t\r\n":
                line += ch == "\n"
                i += 1
            elif text.startswith("//", i):
                end = text.find("\n", i)
                i = n if end < 0 else end
            elif text.startswith("/*", i):
                end = text.find("*/", i + 2)
                if end < 0:
                    raise ParseError(f"line {line}: unterminated /* comment")
                line += text.count("\n", i, end)
                i = end + 2
            else:
                return

    escapes = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "'": "'", "0": "\0", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}

    def read_quoted() -> str:
        nonlocal i, line
        if i >= n or text[i] != '"':
            found = text[i : i + 15].replace("\n", "\\n")
            raise ParseError(f'line {line}: expected \'"\', found {found!r}')
        start_line = line
        i += 1
        out: list[str] = []
        while True:
            if i >= n:
                raise ParseError(f"line {start_line}: unterminated string")
            ch = text[i]
            if ch == '"':
                i += 1
                return "".join(out)
            if ch == "\\":
                if i + 1 >= n:
                    raise ParseError(f"line {line}: dangling backslash")
                esc = text[i + 1]
                if esc in escapes:
                    out.append(escapes[esc])
                    i += 2
                elif esc in "uU":
                    digits = text[i + 2 : i + 6]
                    if not re.fullmatch(r"[0-9A-Fa-f]{4}", digits):
                        raise ParseError(f"line {line}: bad \\U escape")
                    out.append(chr(int(digits, 16)))
                    i += 6
                elif esc == "\n":
                    line += 1
                    out.append("\n")
                    i += 2
                else:
                    raise ParseError(f"line {line}: unknown escape \\{esc}")
                continue
            if ch == "\n":
                line += 1
            out.append(ch)
            i += 1

    while True:
        skip_space_and_comments()
        if i >= n:
            break
        key_line = line
        key = read_quoted()
        skip_space_and_comments()
        if i >= n or text[i] != "=":
            raise ParseError(f'line {line}: expected "=" after key {key!r}')
        i += 1
        skip_space_and_comments()
        value = read_quoted()
        skip_space_and_comments()
        if i >= n or text[i] != ";":
            raise ParseError(f'line {line}: expected ";" after value of {key!r}')
        i += 1
        entries.append((key, value, key_line))
    return entries


def _plist_value(elem: ET.Element, where: str, problems: list[str]):
    tag = elem.tag
    if tag == "dict":
        children = list(elem)
        if len(children) % 2:
            raise ParseError(f"{where}: <dict> has an odd number of children")
        result: dict[str, object] = {}
        for k_elem, v_elem in zip(children[::2], children[1::2]):
            if k_elem.tag != "key":
                raise ParseError(f"{where}: expected <key>, found <{k_elem.tag}>")
            key = k_elem.text or ""
            if key in result:
                problems.append(f"{where}: duplicate key {key!r}")
            result[key] = _plist_value(v_elem, f"{where}/{key}", problems)
        return result
    if tag == "string":
        return elem.text or ""
    if tag == "array":
        return [_plist_value(c, where, problems) for c in elem]
    if tag in ("integer", "real", "true", "false", "date", "data"):
        return elem.text
    raise ParseError(f"{where}: unsupported plist element <{tag}>")


def parse_stringsdict(text: str) -> tuple[dict[str, dict], list[str]]:
    """Return (entries, duplicate-key problems). plistlib would hide duplicates."""
    try:
        root = ET.fromstring(text.encode("utf-8"))
    except ET.ParseError as exc:
        raise ParseError(f"invalid XML: {exc}") from exc
    if root.tag != "plist" or len(root) != 1 or root[0].tag != "dict":
        raise ParseError("expected <plist><dict>...</dict></plist>")
    problems: list[str] = []
    top = _plist_value(root[0], "", problems)
    for key, value in top.items():
        if not isinstance(value, dict):
            raise ParseError(f"{key!r}: entry must be a <dict>")
        fmt = value.get("NSStringLocalizedFormatKey")
        if not isinstance(fmt, str):
            raise ParseError(f"{key!r}: missing NSStringLocalizedFormatKey")
        for _, var in STRINGSDICT_VARIABLE.findall(fmt):
            rule = value.get(var)
            if not isinstance(rule, dict):
                raise ParseError(f"{key!r}: variable {var!r} has no rule dict")
            if rule.get("NSStringFormatSpecTypeKey") != "NSStringPluralRuleType":
                raise ParseError(f"{key!r}/{var}: NSStringFormatSpecTypeKey must be NSStringPluralRuleType")
            if "NSStringFormatValueTypeKey" not in rule:
                raise ParseError(f"{key!r}/{var}: missing NSStringFormatValueTypeKey")
            if "other" not in rule:
                raise ParseError(f"{key!r}/{var}: missing required plural form 'other'")
            unknown = set(rule) - PLURAL_FORMS - {"NSStringFormatSpecTypeKey", "NSStringFormatValueTypeKey"}
            if unknown:
                raise ParseError(f"{key!r}/{var}: unknown plural forms {sorted(unknown)}")
    return top, problems


# ------------------------------------------------------------------- placeholders


def placeholders(value: str) -> tuple[dict[int, str], list[str]]:
    """Map argument index (1-based) -> normalized specifier type.

    Returns (mapping, problems). %% is ignored; %#@var@ is handled by the caller.
    """
    problems: list[str] = []
    mapping: dict[int, str] = {}
    sequential = 0
    positional_used = nonpositional_used = False
    for m in PLACEHOLDER.finditer(STRINGSDICT_VARIABLE.sub("", value)):
        if m.group("conv") == "%":
            continue
        kind = (m.group("length") or "") + m.group("conv")
        kind = {"i": "d", "li": "ld", "lli": "lld", "qi": "qd"}.get(kind, kind)
        if m.group("pos"):
            positional_used = True
            index = int(m.group("pos"))
        else:
            nonpositional_used = True
            sequential += 1
            index = sequential
        if index in mapping and mapping[index] != kind:
            problems.append(f"argument {index} used as both %{mapping[index]} and %{kind}")
        mapping[index] = kind
    if positional_used and nonpositional_used:
        problems.append("mixes positional (%1$@) and sequential (%@) placeholders")
    return mapping, problems


def describe(mapping: dict[int, str]) -> str:
    return ", ".join(f"{i}:%{k}" for i, k in sorted(mapping.items())) or "none"


# ------------------------------------------------------------------------ model


@dataclass
class Table:
    path: Path
    kind: str  # "strings" | "stringsdict"
    entries: dict[str, object] = field(default_factory=dict)


@dataclass
class Report:
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    def error(self, msg: str) -> None:
        self.errors.append(msg)

    def warn(self, msg: str) -> None:
        self.warnings.append(msg)


def load_table(path: Path, report: Report, root: Path) -> Table | None:
    rel = path.relative_to(root)
    try:
        text = read_text(path)
        if path.suffix == ".strings":
            parsed = parse_strings(text)
            entries: dict[str, object] = {}
            for key, value, line in parsed:
                if key in entries:
                    report.error(f"{rel}:{line}: duplicate key {key!r}")
                entries[key] = value
            return Table(path, "strings", entries)
        top, dupes = parse_stringsdict(text)
        for problem in dupes:
            report.error(f"{rel}: {problem}")
        return Table(path, "stringsdict", dict(top))
    except ParseError as exc:
        report.error(f"{rel}: cannot parse: {exc}")
        return None


def compare_strings(rel: Path, base: Table, other: Table, report: Report) -> None:
    for key in sorted(set(base.entries) & set(other.entries)):
        want, problems = placeholders(str(base.entries[key]))
        for p in problems:
            report.error(f"{base.path.name} (en) {key!r}: {p}")
        got, problems = placeholders(str(other.entries[key]))
        for p in problems:
            report.error(f"{rel} {key!r}: {p}")
        if got != want:
            report.error(f"{rel} {key!r}: placeholders [{describe(got)}] differ from en [{describe(want)}]")


def compare_stringsdict(rel: Path, base: Table, other: Table, report: Report) -> None:
    for key in sorted(set(base.entries) & set(other.entries)):
        b, o = base.entries[key], other.entries[key]
        b_fmt, o_fmt = b["NSStringLocalizedFormatKey"], o["NSStringLocalizedFormatKey"]
        b_vars = sorted(STRINGSDICT_VARIABLE.findall(b_fmt), key=lambda t: t[1])
        o_vars = sorted(STRINGSDICT_VARIABLE.findall(o_fmt), key=lambda t: t[1])
        if [v for _, v in b_vars] != [v for _, v in o_vars]:
            report.error(f"{rel} {key!r}: format key variables {o_vars} differ from en {b_vars}")
            continue
        want, _ = placeholders(b_fmt)
        got, problems = placeholders(o_fmt)
        for p in problems:
            report.error(f"{rel} {key!r}: {p}")
        if got != want:
            report.error(f"{rel} {key!r}: NSStringLocalizedFormatKey placeholders [{describe(got)}] differ from en [{describe(want)}]")
        for _, var in b_vars:
            b_rule, o_rule = b[var], o[var]
            if b_rule["NSStringFormatValueTypeKey"] != o_rule["NSStringFormatValueTypeKey"]:
                report.error(
                    f"{rel} {key!r}/{var}: NSStringFormatValueTypeKey {o_rule['NSStringFormatValueTypeKey']!r} "
                    f"differs from en {b_rule['NSStringFormatValueTypeKey']!r}"
                )
            ref, _ = placeholders(b_rule["other"])
            for form in sorted(set(o_rule) & PLURAL_FORMS):
                got_form, problems = placeholders(o_rule[form])
                for p in problems:
                    report.error(f"{rel} {key!r}/{var}/{form}: {p}")
                if got_form == ref:
                    continue
                if not got_form and form in OPTIONAL_PLURAL_FORMS:
                    continue  # e.g. "One day" without the number
                report.error(
                    f"{rel} {key!r}/{var}/{form}: placeholders [{describe(got_form)}] differ from en 'other' [{describe(ref)}]"
                )


def find_resource_groups(root: Path) -> dict[Path, dict[str, dict[str, Path]]]:
    """parent dir -> language -> file name -> path."""
    groups: dict[Path, dict[str, dict[str, Path]]] = {}
    for path in sorted(root.rglob("*")):
        if any(part in SKIP_DIRS for part in path.relative_to(root).parts):
            continue
        if path.is_file() and path.suffix in (".strings", ".stringsdict") and path.parent.suffix == ".lproj":
            lang = path.parent.stem
            groups.setdefault(path.parent.parent, {}).setdefault(lang, {})[path.name] = path
    return groups


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--langs", nargs="*", help="only check these languages against en (default: all found)")
    parser.add_argument("--quiet", action="store_true", help="print only problems and the final verdict")
    args = parser.parse_args()
    root: Path = args.root.resolve()
    report = Report()

    groups = find_resource_groups(root)
    if not groups:
        print(f"no *.lproj/*.strings files found under {root}")
        return 1

    for parent, langs in groups.items():
        parent_rel = parent.relative_to(root)
        if BASELINE not in langs:
            report.error(f"{parent_rel}: no {BASELINE}.lproj baseline")
            continue
        selected = [l for l in sorted(langs) if args.langs is None or l == BASELINE or l in args.langs]
        if args.langs:
            for missing in sorted(set(args.langs) - set(langs)):
                report.error(f"{parent_rel}: {missing}.lproj does not exist")
        tables: dict[str, dict[str, Table]] = {}
        for lang in selected:
            for name, path in langs[lang].items():
                table = load_table(path, report, root)
                if table:
                    tables.setdefault(lang, {})[name] = table
        base_tables = tables.get(BASELINE, {})
        for name in sorted(set().union(*(set(langs[l]) for l in selected))):
            for lang in selected:
                if name not in langs[lang]:
                    report.error(f"{parent_rel}/{lang}.lproj/{name}: missing (exists for {sorted(l for l in selected if name in langs[l])})")
        for lang in selected:
            if lang == BASELINE:
                continue
            for name, table in tables.get(lang, {}).items():
                base = base_tables.get(name)
                if base is None:
                    continue
                rel = table.path.relative_to(root)
                missing = sorted(set(base.entries) - set(table.entries))
                extra = sorted(set(table.entries) - set(base.entries))
                for key in missing:
                    report.error(f"{rel}: missing key {key!r}")
                for key in extra:
                    report.error(f"{rel}: key {key!r} not in en")
                if table.kind == "strings":
                    compare_strings(rel, base, table, report)
                else:
                    compare_stringsdict(rel, base, table, report)
        # The en baseline itself must be internally consistent.
        for name, base in base_tables.items():
            rel = base.path.relative_to(root)
            if base.kind == "strings":
                for key, value in base.entries.items():
                    for p in placeholders(str(value))[1]:
                        report.error(f"{rel} {key!r}: {p}")
            else:
                compare_stringsdict(rel, base, base, report)
        if not args.quiet:
            summary = ", ".join(
                f"{lang}: " + "/".join(f"{n.split('.')[-1]}={len(t.entries)}" for n, t in sorted(tables.get(lang, {}).items()))
                for lang in selected
            )
            print(f"[{parent_rel}] {summary}")

    for w in report.warnings:
        print(f"warning: {w}")
    for e in report.errors:
        print(f"error: {e}")
    print(f"{'FAILED' if report.errors else 'OK'}: {len(report.errors)} error(s), {len(report.warnings)} warning(s)")
    return 1 if report.errors else 0


if __name__ == "__main__":
    sys.exit(main())
