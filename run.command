#!/bin/bash
# Double-click launcher: creates .venv, installs dependencies, launches Human Typer.
cd "$(dirname "$0")" || exit 1

PY=""
for c in python3.13 python3.12 python3.11 python3.10 python3; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3,10) else 1)' 2>/dev/null; then
    PY="$c"; break
  fi
done
if [ -z "$PY" ]; then
  echo "Python 3.10+ is required. Install it from https://www.python.org/downloads/ or: brew install python"
  read -r -p "Press Enter to close..." _; exit 1
fi

if ! "$PY" -c 'import tkinter' 2>/dev/null; then
  echo "tkinter is missing for $PY."
  echo "Fix: brew install python-tk   (or use the python.org installer, which includes it)"
  read -r -p "Press Enter to close..." _; exit 1
fi

if [ ! -d .venv ]; then
  echo "Creating virtual environment..."
  "$PY" -m venv .venv || { echo "Could not create .venv"; read -r -p "Press Enter to close..." _; exit 1; }
fi
# shellcheck disable=SC1091
source .venv/bin/activate
if [ ! -f .venv/.deps_installed ] || [ requirements.txt -nt .venv/.deps_installed ]; then
  echo "Installing dependencies..."
  pip install --quiet --upgrade pip && pip install --quiet -r requirements.txt \
    && touch .venv/.deps_installed || { echo "Dependency install failed"; read -r -p "Press Enter to close..." _; exit 1; }
fi
# venv python can lose tkinter if the venv was built from a different Python; re-check
python -c 'import tkinter' 2>/dev/null || { echo "tkinter missing in .venv: brew install python-tk, then delete .venv and retry"; read -r -p "Press Enter to close..." _; exit 1; }
exec python human_typer.py "$@"
