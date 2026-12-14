#!/bin/bash
# scripts/shot.sh <demo-state> <light|dark> <outfile.png> [window title]
# Launches the built app in demo mode (silent backend, no key events) and captures its window.
cd "$(dirname "$0")/.."
pkill -x HumanTyper 2>/dev/null; sleep 0.6
defaults delete com.local.humantyper "NSWindow Frame main" 2>/dev/null
defaults delete com.local.humantyper "NSWindow Frame com_apple_SwiftUI_Settings_window" 2>/dev/null
open -n "build/Human Typer.app" --args --demo "$1" --appearance "$2"
sleep 4
osascript -e 'tell application "Human Typer" to activate' >/dev/null 2>&1
sleep 2
ID=$(swift scripts/windowid.swift Typer ${4:+"$4"} 2>/dev/null)
if [ -z "$ID" ]; then echo "no window for $1"; exit 1; fi
screencapture -o -l "$ID" "$3" && echo "saved $3"
