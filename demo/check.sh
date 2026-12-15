#!/usr/bin/env bash
# Proves the edited file is valid Python. compile(), not ast.parse() - the
# latter accepts `return` outside a function, which would have passed an
# earlier take that was in fact broken.
python3 -c 'compile(open("demo/out/demo.py").read(), "demo.py", "exec"); print("compiles cleanly")'
