#!/usr/bin/env python3
"""Prints the next release version.

The VERSION file holds the base version (e.g. 1.0.0). If no release tag at or
above it exists yet, that version is used; otherwise the patch number of the
newest tag is incremented (1.0.0 -> 1.0.1 -> 1.0.2 ...). Bump VERSION by hand
(e.g. to 1.1.0) to start a new minor or major line.
"""
import re
import subprocess
import sys

def parse(v):
    return tuple(int(x) for x in v.split("."))

base = open("VERSION").read().strip()
tags = subprocess.run(["git", "tag", "-l", "v*"], capture_output=True, text=True).stdout.split()
versions = sorted(parse(t[1:]) for t in tags if re.fullmatch(r"v\d+\.\d+\.\d+", t))
if not versions or parse(base) > versions[-1]:
    print(base)
else:
    major, minor, patch = versions[-1]
    print(f"{major}.{minor}.{patch + 1}")
