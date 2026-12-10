#!/usr/bin/env python3
"""Audit and maintain Sources/KancerberoShared/Localizable.xcstrings.

Checks:
  * keys without a Spanish localization;
  * Spanish entries still marked new/needs_review;
  * stale extraction entries;
  * placeholder mismatches between English and Spanish;
  * String(localized:) keys used in Swift sources that are absent from the catalog.

With --write, inserts those missing source keys as manual entries (English only);
run this after marking Core display strings with String(localized:).
"""

import argparse
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CATALOG = os.path.join(ROOT, "Sources", "KancerberoShared", "Localizable.xcstrings")
SOURCE_ROOTS = [
    os.path.join(ROOT, "Sources", "Kancerbero"),
    os.path.join(ROOT, "Sources", "KancerberoShared"),
    os.path.join(ROOT, "Sources", "KancerberoMenuBar"),
    os.path.join(ROOT, "Sources", "KancerberoCore"),
    os.path.join(ROOT, "Sources", "KancerberoFilterContract"),
]

LITERAL = re.compile(r'String\(\s*localized:\s*"((?:[^"\\]|\\.)*)"')
PLACEHOLDER = re.compile(
    r"%(?:\d+\$)?(?:lld|llu|ld|lu|@|d|D|f|F|s|S|%)"
)


def load_catalog(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def save_catalog(path, catalog):
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(catalog, handle, ensure_ascii=False, indent=2)
        handle.write("\n")


def source_keys():
    """Static String(localized:) keys found in Swift sources."""
    keys = set()
    for root in SOURCE_ROOTS:
        for directory, _, files in os.walk(root):
            for name in files:
                if not name.endswith(".swift"):
                    continue
                path = os.path.join(directory, name)
                with open(path, encoding="utf-8") as handle:
                    text = handle.read()
                for match in LITERAL.finditer(text):
                    literal = match.group(1)
                    # Interpolated literals become catalog keys with placeholders;
                    # those are extracted by Xcode from the app target and are not
                    # safe to derive here.
                    if "\\(" in literal:
                        continue
                    keys.add(literal.replace('\\"', '"').replace("\\\\", "\\"))
    return keys


def english_value(entry, key):
    localizations = entry.get("localizations") or {}
    en = localizations.get("en") or {}
    unit = en.get("stringUnit")
    if unit and unit.get("value"):
        return unit["value"]
    variations = en.get("variations", {}).get("plural", {})
    values = [item.get("stringUnit", {}).get("value", "") for item in variations.values()]
    return values[0] if values else key


def spanish_values(entry):
    localizations = entry.get("localizations") or {}
    es = localizations.get("es") or {}
    unit = es.get("stringUnit")
    if unit:
        return [unit.get("value", "")] if unit.get("value") is not None else []
    variations = es.get("variations", {}).get("plural", {})
    return [item.get("stringUnit", {}).get("value", "") for item in variations.values()]


def spanish_state(entry):
    localizations = entry.get("localizations") or {}
    es = localizations.get("es") or {}
    unit = es.get("stringUnit")
    if unit:
        return unit.get("state")
    variations = es.get("variations", {}).get("plural", {})
    states = {item.get("stringUnit", {}).get("state") for item in variations.values()}
    if states:
        return "translated" if states == {"translated"} else ",".join(sorted(states))
    return None


def placeholders(text):
    # Positional and non-positional forms are equivalent when the argument
    # order is preserved, so compare only the specifier types in order.
    return sorted(re.sub(r"%\d+\$", "%", match)
                  for match in PLACEHOLDER.findall(text or ""))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", default=CATALOG)
    parser.add_argument("--write", action="store_true",
                        help="insert missing source keys as manual entries")
    parser.add_argument("--fail-on-missing", action="store_true")
    parser.add_argument("--limit", type=int, default=40)
    parser.add_argument("--all", action="store_true")
    args = parser.parse_args()

    catalog = load_catalog(args.catalog)
    strings = catalog.setdefault("strings", {})

    missing = []
    untranslated = []
    stale = []
    mismatched = []
    suspicious = []

    for key, entry in strings.items():
        if entry.get("extractionState") == "stale":
            stale.append(key)
        title = key.strip()
        if not title or not any(character.isalnum() for character in title):
            suspicious.append(key)
        values = spanish_values(entry)
        state = spanish_state(entry)
        if not values:
            missing.append(key)
        elif state in ("new", "needs_review"):
            untranslated.append(key)
        else:
            english = english_value(entry, key)
            for value in values:
                if placeholders(english) != placeholders(value):
                    mismatched.append((key, english, value))
                    break

    used = source_keys()
    absent = sorted(used - set(strings.keys()))

    if args.write and absent:
        for key in absent:
            entry = strings.setdefault(key, {})
            entry.setdefault("extractionState", "manual")
        save_catalog(args.catalog, catalog)

    show = (lambda items: items) if args.all else (lambda items: items[:args.limit])

    print("catálogo: %s" % args.catalog)
    print("claves: %d · sin traducción es: %d · es sin revisar: %d · obsoletas: %d"
          % (len(strings), len(missing), len(untranslated), len(stale)))
    print("placeholders distintos: %d · claves de código ausentes: %d · sospechosas: %d"
          % (len(mismatched), len(absent), len(suspicious)))

    def section(title, items):
        if not items:
            return
        print("\n%s (%d):" % (title, len(items)))
        for item in show(list(items)):
            print("  %s" % (item,))
        if not args.all and len(items) > args.limit:
            print("  … %d más (usa --all)" % (len(items) - args.limit))

    section("Sin traducción al español", missing)
    section("Español sin revisar", untranslated)
    section("Entradas obsoletas", stale)
    section("Claves de String(localized:) ausentes del catálogo", absent)
    section("Claves sospechosas (vacías o solo símbolos)", suspicious)
    if mismatched:
        print("\nPlaceholders distintos (%d):" % len(mismatched))
        for key, english, value in show(mismatched):
            print("  %r\n    en: %r\n    es: %r" % (key, english, value))

    if args.write:
        print("\nAñadidas %d claves manuales." % len(absent))
    if args.fail_on_missing and (missing or mismatched):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
