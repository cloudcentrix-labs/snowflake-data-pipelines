"""Lint SQL files statement by statement, skipping statements marked as new syntax.

sqlfluff stops linting a file at the first statement its Snowflake dialect cannot
parse. Files that use brand-new Snowflake syntax are therefore listed in
.sqlfluffignore and linted here instead: every statement is linted on its own,
except those preceded by a line starting with `-- lint: skip`, which name the
syntax the dialect does not support yet.

Usage: python scripts/lint_statements.py ingestion/05_error_tables.sql [...]
"""

import os
import re
import subprocess
import sys

MARKER = "-- lint: skip"


def statements(sql: str) -> list[str]:
    return [s for s in re.split(r";[ \t]*\n", sql) if re.sub(r"--[^\n]*", "", s).strip()]


def main(paths: list[str]) -> int:
    failures = 0
    for path in paths:
        with open(path, encoding="utf-8") as f:
            parts = statements(f.read())
        for part in parts:
            body = part.strip("\n")
            first = next(line for line in body.splitlines() if line.strip() and not line.startswith("--"))
            if MARKER in body:
                reason = next(line for line in body.splitlines() if line.startswith(MARKER))
                print(f"skip  {path}: {first.strip()[:60]}  {reason[len(MARKER):].strip()}")
                continue
            # Strip leading comments so the fragment starts at its statement.
            code = "\n".join(line for line in body.splitlines() if not line.startswith("--")).strip()
            # Lint under a neutral name in the same folder: the folder's .sqlfluff
            # config still applies, but the name is not in .sqlfluffignore (linting
            # under the real path would make sqlfluff skip it and report success).
            result = subprocess.run(
                ["sqlfluff", "lint", "-", "--stdin-filename", os.path.join(os.path.dirname(path), "_statement.sql"), "--nocolor"],
                input=code + ";\n",
                capture_output=True,
                text=True,
            )
            if result.returncode == 0:
                print(f"ok    {path}: {first.strip()[:60]}")
            else:
                failures += 1
                print(f"FAIL  {path}: {first.strip()[:60]}\n{result.stdout}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
