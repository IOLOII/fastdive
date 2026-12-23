#!/usr/bin/env python3
"""Puts the content's own hash behind the address of each style and script, as in style.css?v=1a2b3c4d.

The host lets browsers keep every file for ten minutes, each on its own clock. Without this, somebody
who comes back gets the new page with the old styles. Run it before each commit: ./stamp.py
"""
import hashlib, pathlib, re

here = pathlib.Path(__file__).parent
name = r"[\w-]+\.(?:css|js)"
seen = {}


def stamp(text):
    text = re.sub(rf'((?:href|src)="/?)({name})(?:\?v=\w+)?"', lambda m: f'{m[1]}{m[2]}?v={version(m[2])}"', text)
    return re.sub(rf"(from '\./)({name})(?:\?v=\w+)?'", lambda m: f"{m[1]}{m[2]}?v={version(m[2])}'", text)


def version(file):
    """A script that takes in another one changes with it."""
    if file not in seen:
        path = here / file
        text = path.read_text()
        new = stamp(text)
        if new != text:
            path.write_text(new)
        seen[file] = hashlib.sha256(new.encode()).hexdigest()[:8]
    return seen[file]


for page in sorted(here.glob("*.html")):
    text = page.read_text()
    new = stamp(text)
    if new != text:
        page.write_text(new)
        print("stamped", page.name)
