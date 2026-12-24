#!/bin/zsh
# User-launched setup for the optional local Chrome companion.
set -eu
cd -- "${0:A:h}"
echo "This registers the local MeetFlow Slides helper for your Chrome profile."
echo "It does not start a call, enable Developer mode or grant recording permissions."
python3 -I native/install.py
echo
echo "In Chrome, enable Developer mode, click Load unpacked and choose the extension folder shown in Finder."
echo "Keep this folder in place. Pin MeetFlow Slides and use it on a joined Meet tab after approving recording."
open -R "$PWD/extension"
open -a "Google Chrome" "chrome://extensions/"
