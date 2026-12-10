#!/usr/bin/env python3
"""Generate DcmSwift's IOD and module resource from DICOM PS3.3 and PS3.4 DocBook XML.

  generate-dicom-iods.py part03.xml part04.xml dicom-iods-2026d.json [--check]

The resource holds:
- every attribute table of PS3.3 (modules and macros), keyed by table id:
  attributes with their tag, nesting depth, Type, Enumerated Values, Defined
  Terms, the lists of terms given for one Value or under a condition on
  attributes, and the condition sentence of Types 1C and 2C, and the tables
  they include;
- every IOD module table: the modules of the IOD with their Information
  Entity (the IE column), their usage (M, C, U) and the condition of
  conditional modules, and the Functional Group Macros of enhanced
  multi-frame IODs;
- the IOD of each SOP Class, from the "IOD Specification" columns of PS3.4.
Tables are read as laid out, with cells spanning rows and columns.
"""

from __future__ import annotations

import argparse
import json
import re
import xml.etree.ElementTree as ET
from pathlib import Path

DB = "{http://docbook.org/ns/docbook}"
XML_ID = "{http://www.w3.org/XML/1998/namespace}id"
INVISIBLE = dict.fromkeys(map(ord, "​‌‍⁠﻿"), None)
TAG = re.compile(r"^\(([0-9A-Fa-fx]{4}),([0-9A-Fa-fx]{4})\)$")


def text(element: ET.Element | None) -> str:
    if element is None:
        return ""
    return re.sub(r"\s+", " ", "".join(element.itertext()).translate(INVISIBLE)).strip()


def cells_of(row: ET.Element) -> list[ET.Element]:
    return [cell for cell in row if cell.tag in (f"{DB}td", f"{DB}th")]


def header_of(table: ET.Element) -> list[str]:
    head = table.find(f".//{DB}thead")
    first = head.find(f"{DB}tr") if head is not None else None
    return [text(cell) for cell in cells_of(first)] if first is not None else []


def laid_out(table: ET.Element) -> list[tuple[ET.Element, list[ET.Element | None]]]:
    """Body rows with one cell per column; a cell spanning rows or columns
    fills each of them, as in an HTML table."""
    body = table.find(f".//{DB}tbody")
    result: list[tuple[ET.Element, list[ET.Element | None]]] = []
    pending: dict[int, tuple[ET.Element, int]] = {}
    for row in ([] if body is None else body.iter(f"{DB}tr")):
        cells: list[ET.Element | None] = []
        index = 0

        def fill() -> None:
            nonlocal index
            while index in pending:
                cell, remaining = pending[index]
                cells.append(cell)
                if remaining <= 1:
                    del pending[index]
                else:
                    pending[index] = (cell, remaining - 1)
                index += 1

        for cell in cells_of(row):
            fill()
            span, down = int(cell.get("colspan", "1") or 1), int(cell.get("rowspan", "1") or 1)
            for _ in range(span):
                cells.append(cell)
                if down > 1:
                    pending[index] = (cell, down - 1)
                index += 1
        fill()
        result.append((row, cells))
    return result


def column(header: list[str], name: str) -> int | None:
    return next((index for index, title in enumerate(header) if title.startswith(name)), None)


def links(element: ET.Element | None) -> list[str]:
    if element is None:
        return []
    return [node.get("linkend") or node.get("targetptr") or ""
            for node in element.iter() if node.tag in (f"{DB}xref", f"{DB}olink")]


def enumerated_values(cell: ET.Element) -> list[str] | None:
    """The terms of the "Enumerated Values:" lists in a description. Lists
    titled "Enumerated Values if ..." hold under a condition: their terms are
    joined, so that a Value allowed under one of them is accepted."""
    terms: list[str] | None = None
    for variablelist in cell.iter(f"{DB}variablelist"):
        if text(variablelist.find(f"{DB}title")).startswith("Enumerated Values"):
            terms = terms or []
            for entry in variablelist.iter(f"{DB}varlistentry"):
                term = text(entry.find(f"{DB}term"))
                if term not in terms:
                    terms.append(term)
    return terms


def defined_terms(cell: ET.Element) -> list[str] | None:
    """The terms of a "Defined Terms:" list in a description, when it applies
    to every Value: not "Defined Terms for Value 3:" nor "Defined Terms for
    CT:"."""
    for variablelist in cell.iter(f"{DB}variablelist"):
        if text(variablelist.find(f"{DB}title")) == "Defined Terms:":
            terms = [text(entry.find(f"{DB}term")) for entry in variablelist.iter(f"{DB}varlistentry")]
            return [term for term in terms if term] or None
    return None


BY_VALUE = re.compile(r"^(?:(Enumerated Values|Defined Terms) for Value (\d+)|Value (\d+) (Enumerated Values|Defined Terms)):?$")
BY_CONDITION = re.compile(r"^(Enumerated Values|Defined Terms) (if .+?):?$")


def value_terms(cell: ET.Element) -> list[dict[str, object]]:
    """The lists of terms of a description that hold for one Value, as
    "Defined Terms for Value 3:", or under a condition that tests attributes,
    as "Enumerated Values if Segmentation Type (0062,0001) is BINARY:". Each
    is {"enumerated" or "defined": terms} with the "index" of the Value, from
    0, or the condition as "when". A condition in prose gives no list."""
    result: list[dict[str, object]] = []
    for variablelist in cell.iter(f"{DB}variablelist"):
        title = flatten(variablelist.find(f"{DB}title"))
        terms = [text(entry.find(f"{DB}term")) for entry in variablelist.iter(f"{DB}varlistentry")]
        terms = [term for term in terms if term]
        if not terms:
            continue
        by_value, by_condition = BY_VALUE.match(title), BY_CONDITION.match(title)
        if by_value:
            kind = by_value.group(1) or by_value.group(4)
            index = int(by_value.group(2) or by_value.group(3)) - 1
            result.append({"enumerated" if kind.startswith("Enumerated") else "defined": terms, "index": index})
        elif by_condition:
            parsed = parse_condition(by_condition.group(2))
            if parsed:
                kind = by_condition.group(1)
                result.append({"enumerated" if kind.startswith("Enumerated") else "defined": terms, "when": parsed})
    return result


def context_group_strength(cells: list[ET.Element]) -> str | None:
    """Whether the only Context Group of an inclusion is Baseline ("B") or
    Defined ("D"), as PS3.3 writes it: a "B" or a "D" just before the
    reference to the CID (PS3.3 8.8, PS3.16 7.2.1)."""
    found: list[str] = []

    def walk(node: ET.Element) -> str:
        before = node.text or ""
        for child in node:
            if child.tag == f"{DB}olink" and (child.get("targetptr") or "").startswith("sect_CID_"):
                letter = re.search(r"(?:^|[^A-Za-z])([BD])\s*$", before)
                found.append(letter.group(1) if letter else "")
                before = child.tail or ""
            else:
                before = walk(child) + (child.tail or "")
        return before

    for cell in cells:
        walk(cell)
    return found[0] if len(found) == 1 and found[0] else None


def condition(description: str) -> str | None:
    """The sentence of a conditional Type: from "Required if" or "Shall be
    present if" to the end of that sentence."""
    match = re.search(r"((?:Required|Shall be present|Required only) (?:if|when)[^.]*(?:\.\d[^.]*)*\.)", description)
    return match.group(1) if match else None


CONDITION_TAG = re.compile(r"\(([0-9A-Fa-f]{4}),([0-9A-Fa-f]{4})\)")
# A reference to a section, as flatten() writes it: ⟦C·7·4·1⟧.
REFERENCE = re.compile(r"⟦([^⟧]*)⟧")

NAME_WORDS = {"of", "in", "to", "the", "for", "a", "an", "on", "by", "with", "per", "from", "at", "as", "this"}

# Set by generate(): the attribute table of each section, so that a
# condition on a module, "if the Frame of Reference Module is present",
# tests that table; and the tag of each attribute name of PS3.6, so that
# "Number of Frames is greater than 1" tests (0028,0008).
SECTIONS: dict[str, str] = {}
NAMES: dict[str, str] = {}


def flatten(element: ET.Element | None, titles: dict[str, str] | None = None) -> str:
    """The text of an element with its references to sections: their
    title when `titles` is given, to show, else a token ⟦C·7·4·1⟧, to
    parse. Other references read as nothing, as in text()."""
    if element is None:
        return ""

    def walk(node: ET.Element) -> str:
        parts = [node.text or ""]
        for child in node:
            if child.tag in (f"{DB}xref", f"{DB}olink"):
                target = child.get("linkend") or ""
                if child.tag == f"{DB}xref" and target.startswith("sect_"):
                    section = target[len("sect_"):]
                    parts.append(titles.get(section, "") if titles is not None else "⟦" + section.replace(".", "·") + "⟧")
            else:
                parts.append(walk(child))
            parts.append(child.tail or "")
        return "".join(parts)

    return re.sub(r"\s+", " ", walk(element).translate(INVISIBLE)).strip()


def shown(sentence: str, titles: dict[str, str]) -> str:
    """A sentence with its section tokens replaced by their titles."""
    return REFERENCE.sub(lambda match: titles.get(match.group(1).replace("·", "."), ""), sentence)


def is_name(text: str) -> bool:
    """Whether text is an attribute name, such as "Number of Frames", "Image
    Position (Patient)" or "Exposure in mAs", and not prose, such as "the
    Patient is a non-human organism and if"."""
    words = text.split()
    return bool(words) and all(re.fullmatch(r"\(?(?:[A-Z0-9]|[a-z]+[A-Z])[\w'’/&\-]*\)?", word) or word in NAME_WORDS
                               for word in words)


def parse_values(text: str) -> list[str] | None:
    """"YES", "MODULATED or MODULATED_SPEC", "A, B, or C", or quoted UIDs
    followed by their name in parentheses."""
    parts = re.split(r",\s*or\s+|,\s+|\s+or\s+", text.strip())
    values = []
    for part in parts:
        part = part.strip()
        quoted = re.fullmatch(r'"([^"]+)"(?:\s*\([^)]*\))?', part)
        if quoted:
            values.append(quoted.group(1))
        elif re.fullmatch(r"[A-Z0-9][A-Z0-9_ .\-]*?(?:\s*\([A-Z][a-z][^)]*\))?", part):
            # A term may be followed by its meaning: "A (Anterior)".
            values.append(re.sub(r"\s*\(.*\)$", "", part))
        else:
            return None
    return values or None


CODE = r'\(\s*([^,()"]+?)\s*,\s*([^,()"]+?)\s*,\s*"[^"]*"\s*\)'


def parse_codes(text: str) -> list[str] | None:
    """Coded entries, such as (113100, DCM, "Basic Application
    Confidentiality Profile") or (…), as "SCHEME^VALUE"."""
    parts = re.split(r",\s*or\s+|,\s+(?=\()|\s+or\s+", text.strip())
    codes = []
    for part in parts:
        match = re.fullmatch(CODE, part.strip())
        if not match:
            return None
        codes.append(f"{match.group(2)}^{match.group(1)}")
    return codes or None


def parse_predicate(text: str) -> dict[str, object] | None:
    """A test on one attribute, such as "is present" or "Value 1 is ORIGINAL"."""
    text = text.strip().lstrip(",").strip().rstrip(".,").strip()
    text = re.sub(r"^(?:is|are) present in this (?:Sequence )?Item$", "is present", text)
    text = re.sub(r"^[Vv]alue is ", "is ", text)
    text = re.sub(r"^is present with (?:a )?Value (?:of )?", "is ", text)
    text = re.sub(r"^is present and (?:the [Vv]alue is|has (?:the |a )?Value(?: of)?) ", "is ", text)
    text = re.sub(r"^equals other than ", "is not ", text)
    text = re.sub(r"^(?:does not have|has no) (?:the |a )?Value(?: of)? ", "is not ", text)
    text = re.sub(r"^has [Vv]alue ", "is ", text)
    text = re.sub(r"greater than zero$", "greater than 0", text)
    if re.fullmatch(r"(?:is|are) empty|is present and empty", text):
        return {"test": "empty"}
    if re.fullmatch(r"(?:is|are) not present or (?:has zero Items|is empty)", text):
        return {"test": "absentOrEmpty"}
    match = re.fullmatch(r"(?:is absent|is not present),? or (?:is present and )?has (?:the )?Value (.+)", text)
    if match:
        values = parse_values(match.group(1))
        return {"test": "absentOrEquals", "values": values} if values else None
    if re.fullmatch(r"(?:is|are) present|is included|is used|exists?", text):
        return {"test": "present"}
    if re.fullmatch(r"(?:is|are) (?:not present|absent)|(?:is|are) not included|does not exist", text):
        return {"test": "absent"}
    if re.fullmatch(r"(?:is present and )?(?:has|have) a Value|is present with a Value|is non-zero length|"
                    r"is present and is not empty|is not empty|is present and has a Value", text):
        return {"test": "hasValue"}
    if re.fullmatch(r"(?:is present and )?(?:has a )?non-zero(?: value)?|is present and has a non-zero [Vv]alue|"
                    r"is non-zero|is not zero|is greater than 0|is present and is not zero", text):
        return {"test": "nonzero"}
    match = re.fullmatch(r"(?:is present and )?(?:has a Value|is) greater than (\d+)", text)
    if match:
        return {"test": "greater", "values": [match.group(1)]}
    # A code in a Code Sequence: "contains (…)", "is (…) or (…)".
    match = re.fullmatch(r"(?:is present and )?(?:contains|includes|is|equals) (?:an Item with (?:the )?(?:value|Value) |"
                         r"Coded Entry Value |either )?(\(.*\))", text)
    if match:
        codes = parse_codes(match.group(1))
        return {"test": "code", "values": codes} if codes else None
    match = re.fullmatch(r"includes (?:the )?(?:Value |value )?(.+)", text)
    if match:
        values = parse_values(match.group(1))
        return {"test": "includes", "values": values} if values else None
    index = 0
    match = re.match(r"Value (\d+)(?: of this [A-Za-z ]+?)? ", text)
    if match:
        index = int(match.group(1)) - 1
        text = text[match.end():]
    negated = False
    for pattern, negation in ((r"(?:is not|does not equal|is other than|is not equal to|!=) ", True),
                              (r"(?:is present and (?:the Value is|has the Value|has a Value of|equals) |"
                               r"has a Value of |has the Value |has the value |equals |is equal to |= |is |are )", False)):
        match = re.match(pattern, text)
        if match:
            negated = negation
            text = text[match.end():]
            break
    else:
        return None

    if negated:
        # "is not "A" (…) and not "B" (…)": none of them.
        text = re.sub(r"\s+and not\s+", " or ", text)
    values = parse_values(text)
    if values is None:
        return None
    test: dict[str, object] = {"test": "notEquals" if negated else "equals", "values": values}
    if index:
        test["index"] = index
    return test


PREDICATE_START = r"(?:is|are|has|have|equals|does|contains|includes|exists|=|!=|[Vv]alue\b)"
SUBJECT_TAG = re.compile(r"((?:[^()]|\([A-Za-z][^()]*\))*?)\s*\(([0-9A-Fa-f]{4}),([0-9A-Fa-f]{4})\)")


def subject(text: str) -> tuple[dict[str, object], int, int] | None:
    """The attribute or module a clause tests, its Value index, and where
    the predicate starts: "Value 2 of Image Type (0008,0008)", "the ⟦C·7·4·1⟧
    Module", or a name of PS3.6 without its tag, as "Number of Frames"."""
    start = 0
    index = 0
    match = re.match(r"(?:(?:if|either|both|the|Attribute)\s+)*", text)
    start = match.end()
    match = re.match(r"Value (\d+) of (?:the )?", text[start:])
    if match:
        index = int(match.group(1)) - 1
        start += match.end()
    rest = text[start:]
    match = re.match(r"⟦([^⟧]+)⟧(?:\s+(?:Module|Macro|Functional Group(?: Macro)?))?(?:\s*\(\s*\))?", rest)
    if match:
        table = SECTIONS.get(match.group(1).replace("·", "."))
        return ({"module": table}, index, start + match.end()) if table and not index else None
    match = SUBJECT_TAG.match(rest)
    if match and is_name(match.group(1)):
        return {"tag": (match.group(2) + match.group(3)).upper()}, index, start + match.end()
    words = rest.split(" ")
    for count in range(min(len(words), 12), 0, -1):
        name = " ".join(words[:count])
        tag = NAMES.get(name)
        if tag and re.match(r"\s+" + PREDICATE_START, rest[len(name):]):
            return {"tag": tag}, index, start + len(name)
    return None


BOUNDARY = re.compile(r"(,\s*(?:and|or)\s+|\s+(?:and|or)\s+|,\s+)")


def clauses(text: str) -> list[tuple[str, str]] | None:
    """The clauses of a condition with the connective before each: "and",
    "or", their comma forms ",and", ",or", or "," for a list. A connective
    separates clauses only where an attribute or a module follows."""
    result: list[tuple[str, str]] = []
    connective, start = "", 0
    for match in BOUNDARY.finditer(text):
        # Not within a name, such as "Physical and Geometric Content Detail Flag".
        if subject(text[match.end():]) is None or subject(text[start:match.start()]) is None:
            continue
        word = match.group(1)
        result.append((connective, text[start:match.start()]))
        kind = "and" if "and" in word else "or" if "or" in word else ""
        connective = ("," if "," in word else "") + kind
        start = match.end()
    result.append((connective, text[start:]))
    return result


def combine(items: list[dict[str, object]], connectives: list[str]) -> dict[str, object] | None:
    """Items joined by connectives: one kind of connective, with list
    commas taking the kind of the others; or both, when one kind always
    comes after a comma and the other never does, as in "A and B, or C"."""
    if not connectives:
        return items[0]
    kinds = {c.lstrip(",") for c in connectives} - {""}
    if len(kinds) == 1:
        return group(kinds.pop(), items)
    if len(kinds) != 2 or "," in connectives:
        return None
    for outer in ("or", "and"):
        inner = "and" if outer == "or" else "or"
        if all(c == "," + outer for c in connectives if c.endswith(outer)) and \
                all(c == inner for c in connectives if c.endswith(inner)):
            parts, current = [], [items[0]]
            for item, c in zip(items[1:], connectives):
                if c.endswith(outer):
                    parts.append(group(inner, current))
                    current = []
                current.append(item)
            parts.append(group(inner, current))
            return group(outer, parts)
    return None


def group(kind: str, items: list[dict[str, object]]) -> dict[str, object]:
    key = "all" if kind == "and" else "any"
    if len(items) == 1:
        return items[0]
    flat: list[dict[str, object]] = []
    for item in items:
        flat += item[key] if set(item) == {key} else [item]
    return {key: flat}


def parse_condition(sentence: str) -> dict[str, object] | None:
    """A condition as tests on attributes and modules joined by "and" and
    "or", or None when it is not of that form. The result is {"all": [...]}
    or {"any": [...]}, whose items are tests or such groups."""
    text = re.sub(r"^(?:C\s*[-–]\s*)?(?:(?:Required|[Ss]hall be present|Required only|Present) (?:if|when|only if)|"
                  r"if and only if|if)\s*:?\s+", "", sentence.strip())
    if text == sentence.strip():
        return None
    # Only the condition itself, without what follows it.
    text = re.split(r";|\.\s|, otherwise|\s+[Oo]therwise|,?\s+[Mm]ay be present|\s+U\s*-|,?\s+[Ss]hall not be present",
                    text)[0].strip().rstrip(".,").strip()
    text = re.sub(r"\bthe [Vv]alue of ", "", text)
    text = re.sub(r'\bis"', 'is "', text)
    parts = clauses(text)
    if not parts:
        return None
    # Clauses without a test share the test of the next one: "A or B is present".
    items: list[dict[str, object]] = []
    connectives: list[str] = []
    pending: list[dict[str, object]] = []
    shared: list[str] = []
    for position, (connective, clause) in enumerate(parts):
        found = subject(clause)
        if found is None:
            return None
        target, index, end = found
        predicate = clause[end:].strip()
        if position and not pending:
            connectives.append(connective)
        elif pending:
            shared.append(connective)
        if not predicate:
            pending.append(target)
            continue
        test = parse_predicate(predicate)
        if test is None:
            return None
        if index:
            if "index" in test:
                return None
            test["index"] = index
        subjects = pending + [target]
        if any("module" in s for s in subjects) and test["test"] not in ("present", "absent"):
            return None
        terms = [{**s, **test} for s in subjects]
        if len(terms) == 1:
            items.append(terms[0])
        else:
            kinds = {c.lstrip(",") for c in shared} - {""}
            # "A or B are not present" is ambiguous: neither, or not both.
            if len(kinds) != 1 or (kinds == {"or"} and test["test"] == "absent"):
                return None
            items.append(group(kinds.pop(), terms))
        pending, shared = [], []
    if pending:
        return None
    result = combine(items, connectives)
    if result is None:
        return None
    return result if set(result) & {"all", "any"} else {"all": [result]}


def include_condition(cell: ET.Element) -> str | None:
    """The text after the included table's reference, when it states a
    condition."""
    parts: list[str] = []
    seen = False
    for node in cell.iter():
        if node.tag == f"{DB}xref" and (node.get("linkend") or "").startswith("table_") and not seen:
            seen = True
            parts.append(node.tail or "")
            continue
        if seen and node.tag != f"{DB}xref":
            parts.append((node.text or "") + (node.tail or ""))
        elif seen:
            parts.append(node.get("linkend", "") + (node.tail or ""))
    rest = re.sub(r"\s+", " ", "".join(parts).translate(INVISIBLE)).strip(" .")
    return rest if re.match(r"(?i)^(if|when|only if|unless)\b", rest) else None


def attribute_tables(root: ET.Element, titles: dict[str, str]) -> dict[str, dict[str, object]]:
    tables: dict[str, dict[str, object]] = {}
    for table in root.iter(f"{DB}table"):
        header = header_of(table)
        name, tag, kind = column(header, "Attribute Name"), column(header, "Tag"), column(header, "Type")
        if None in (name, tag, kind):
            continue
        description = column(header, "Attribute Description")
        entries: list[dict[str, object]] = []
        for row, cells in laid_out(table):
            own = cells_of(row)
            first = text(own[0]) if own else ""
            depth = len(first) - len(first.lstrip(">"))
            # The nesting marks may fill a cell of their own before "Include".
            if first and not first.strip(">").strip() and len(own) > 1 and text(own[1]).startswith("Include"):
                own = own[1:]
                first = ">" * depth + text(own[0])
            if first.lstrip(">").lstrip().startswith("Include"):
                targets = [link for link in links(own[0]) if link.startswith("table_")]
                if targets:
                    entry: dict[str, object] = {"include": targets[0][len("table_"):], "depth": depth}
                    # An inclusion may be conditional, as "Include Table
                    # C.18.1-1 if and only if Value Type (0040,A040) is NUM".
                    rest = include_condition(own[0])
                    if rest:
                        entry["condition"] = rest
                        parsed = parse_condition(rest)
                        if parsed:
                            entry["when"] = parsed
                    cids = [int(link[len("sect_CID_"):]) for cell in own[1:] for link in links(cell)
                            if link.startswith("sect_CID_")]
                    if cids:
                        entry["cid"] = cids[0]
                        strength = context_group_strength(own[1:])
                        if strength:
                            entry["cidType"] = strength
                    entries.append(entry)
                continue
            if len(cells) <= max(name, tag, kind) or cells[tag] is None:
                continue
            match = TAG.match(text(cells[tag]).replace(" ", ""))
            if not match:
                continue
            attribute: dict[str, object] = {
                "tag": (match.group(1) + match.group(2)).upper(),
                "depth": depth,
                "type": text(cells[kind]),
            }
            if description is not None and description < len(cells) and cells[description] is not None:
                values = enumerated_values(cells[description])
                if values:
                    attribute["enumerated"] = values
                terms = defined_terms(cells[description])
                if terms:
                    attribute["defined"] = terms
                listed = value_terms(cells[description])
                if listed:
                    attribute["valueTerms"] = listed
                if str(attribute["type"]).endswith("C"):
                    sentence = condition(flatten(cells[description]))
                    if sentence:
                        attribute["condition"] = shown(sentence, titles)
                        parsed = parse_condition(sentence)
                        if parsed:
                            attribute["when"] = parsed
            entries.append(attribute)
        caption = table.find(f"{DB}caption")
        tables[(table.get(XML_ID) or "")[len("table_"):]] = {"name": text(caption), "entries": entries}
    return tables


def section_tables(root: ET.Element) -> dict[str, str]:
    """The first attribute table of each section, so that an IOD's module
    reference, a section, leads to the module's table."""
    result: dict[str, str] = {}
    for section in root.iter(f"{DB}section"):
        identifier = section.get(XML_ID) or ""
        for table in section.iter(f"{DB}table"):
            header = header_of(table)
            if column(header, "Attribute Name") is not None and column(header, "Tag") is not None:
                result[identifier[len("sect_"):]] = (table.get(XML_ID) or "")[len("table_"):]
                break
    return result


def iod_tables(root: ET.Element, sections: dict[str, str], titles: dict[str, str]) -> dict[str, dict[str, object]]:
    """IOD module tables and Functional Group Macro tables, keyed by the
    section that contains them directly."""
    parents = {child: parent for parent in root.iter() for child in parent}

    def owner(table: ET.Element) -> ET.Element | None:
        node = parents.get(table)
        while node is not None and node.tag != f"{DB}section":
            node = parents.get(node)
        return node

    iods: dict[str, dict[str, object]] = {}
    for table in root.iter(f"{DB}table"):
        section = owner(table)
        identifier = (section.get(XML_ID) or "")[len("sect_"):] if section is not None else ""
        if not identifier.startswith(("A.", "F.")):
            continue
        header = header_of(table)
        module, usage, reference = column(header, "Module"), column(header, "Usage"), column(header, "Reference")
        group_macro = column(header, "Functional Group Macro")
        entries = []
        for row, cells in laid_out(table):
            if usage is None or len(cells) <= usage:
                continue
            target_column = column(header, "Section") if group_macro is not None else reference
            if target_column is None or target_column >= len(cells):
                continue
            targets = [l for l in links(cells[target_column]) if l.startswith("sect_")]
            use = flatten(cells[usage])
            if not targets:
                continue
            entry = {"table": sections.get(targets[0][len("sect_"):]), "usage": use[:1]}
            if group_macro is None:
                entry = {"name": text(cells[module]) if module is not None else "", **entry}
                # The Information Entity of the module: the first column, one cell for the rows of an IE.
                if header[0:1] == ["IE"] and cells[0] is not None and text(cells[0]):
                    entry["ie"] = text(cells[0])
            else:
                entry = {"name": text(cells[group_macro]), **entry}
            if use.startswith("C"):
                sentence = use.split("-", 1)[-1].strip()
                entry["condition"] = shown(sentence, titles)
                parsed = parse_condition(sentence)
                if parsed:
                    entry["when"] = parsed
            entries.append(entry)
        if not entries:
            continue
        iod = iods.setdefault(identifier, {"name": text(section.find(f"{DB}title")), "modules": []})
        if group_macro is not None and usage is not None:
            iod["functionalGroups"] = entries
        elif module is not None and reference is not None and header[0:1] == ["IE"]:
            iod["modules"] = entries
    return iods


def sop_classes(root: ET.Element) -> dict[str, str]:
    result: dict[str, str] = {}
    for table in root.iter(f"{DB}table"):
        header = header_of(table)
        uid, specification = column(header, "SOP Class UID"), column(header, "IOD Specification")
        if uid is None or specification is None:
            continue
        for row, cells in laid_out(table):
            if len(cells) <= max(uid, specification) or cells[uid] is None:
                continue
            value = re.sub(r"\s", "", text(cells[uid]))
            targets = [l for l in links(cells[specification]) if l.startswith("sect_")]
            if re.match(r"^[0-9.]+$", value) and targets:
                result[value] = targets[0][len("sect_"):]
    return result


def generate(part03: Path, part04: Path, dictionary: Path) -> dict[str, object]:
    root3 = ET.parse(part03).getroot()
    sections = section_tables(root3)
    titles = {(section.get(XML_ID) or "")[len("sect_"):]: text(section.find(f"{DB}title"))
              for section in root3.iter(f"{DB}section")}
    SECTIONS.update(sections)
    # The names of PS3.6, each of one attribute only.
    names: dict[str, list[str]] = {}
    for entry in json.loads(dictionary.read_text(encoding="utf-8"))["tags"]:
        if not entry.get("retired") and re.fullmatch(r"[0-9A-Fa-f]{8}", entry["group"] + entry["element"]):
            names.setdefault(entry["name"], []).append((entry["group"] + entry["element"]).upper())
    NAMES.update({name: tags[0] for name, tags in names.items() if len(tags) == 1})
    iods = iod_tables(root3, sections, titles)
    sops = sop_classes(ET.parse(part04).getroot())
    # Functional Group Macro tables sit near the module table, such as
    # A.38.1.4 beside A.38.1.3, or A.52.4.3 for A.52.3: they join the only
    # IOD module table under their closest common ancestor section.
    for key, iod in list(iods.items()):
        if iod["modules"] or "functionalGroups" not in iod:
            continue
        ancestor = key
        while "." in ancestor[2:]:
            ancestor = ancestor.rsplit(".", 1)[0]
            owners = [other for other in iods if other.startswith(ancestor + ".") and iods[other]["modules"]]
            if len(owners) == 1:
                iods[owners[0]]["functionalGroups"] = iod["functionalGroups"]
                break
            if owners:
                break
    # A SOP Class references the IOD section; its module table may be in a
    # subsection, such as A.3 and A.3.3.
    resolved: dict[str, str] = {}
    for uid, section in sops.items():
        candidates = sorted(key for key in iods if (key == section or key.startswith(section + ".")) and iods[key]["modules"])
        if candidates:
            resolved[uid] = candidates[0]
    return {
        "edition": "2026d",
        "sopClasses": dict(sorted(resolved.items())),
        "iods": dict(sorted((key, value) for key, value in iods.items() if value["modules"])),
        "tables": dict(sorted(attribute_tables(root3, titles).items())),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("part03", type=Path)
    parser.add_argument("part04", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--dictionary", type=Path,
                        help="The PS3.6 resource, to read attribute names without their tag; by default "
                             "dicom-dictionary-2026d.json beside the output")
    parser.add_argument("--check", action="store_true", help="Fail if the output differs instead of writing it")
    arguments = parser.parse_args()
    dictionary = arguments.dictionary or arguments.output.parent / "dicom-dictionary-2026d.json"
    encoded = json.dumps(generate(arguments.part03, arguments.part04, dictionary), ensure_ascii=False, separators=(",", ":")) + "\n"
    if arguments.check:
        if arguments.output.read_text(encoding="utf-8") != encoded:
            raise SystemExit(f"{arguments.output} is not up to date")
        return
    arguments.output.write_text(encoded, encoding="utf-8")


if __name__ == "__main__":
    main()
