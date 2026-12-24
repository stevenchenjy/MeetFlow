#!/bin/zsh
# User-launched setup for the optional local Chrome companion.
set -eu
cd -- "${0:A:h}"
echo "This registers the local MeetFlow Slides helper for your Chrome profile."
echo "It does not start a call, enable Developer mode or grant recording permissions."
python3 -I native/install.py
echo
echo "In Chrome, enable Developer mode, click Load unpacked and choose the extension folder shown in Finder."
echo "For an existing install, reload MeetFlow Slides. Allow access on meet.google.com and keep this folder in place."
echo "Join Meet, press Record in MeetFlow, and wait for Meet tab linked before switching tabs."
open -R "$PWD/extension"
open -a "Google Chrome" "chrome://extensions/"
