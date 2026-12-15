#!/usr/bin/env bash
# Proves the edited file is still valid Python, inside the recording.
python3 -c 'import ast; ast.parse(open("demo/out/demo.py").read()); print("parses cleanly")'
