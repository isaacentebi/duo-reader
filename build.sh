#!/bin/zsh
# Build Folio. `./build.sh` makes it for the Simulator; `./build.sh phone` makes a signed copy for Isaac's iPhone.
# Shares the Mac's one-build-at-a-time lock with every other project here.
set -e
cd ${0:A:h}
xcodegen generate -q
[[ $1 == phone ]] && where='generic/platform=iOS' || where='generic/platform=iOS Simulator'
python3 - "$where" <<'P'
import fcntl, os, sys
from pathlib import Path
lock = os.open(Path.home() / '.apple-build.lock', os.O_RDWR | os.O_CREAT, 0o600)
fcntl.flock(lock, fcntl.LOCK_EX)
os.set_inheritable(lock, True)
os.execvp('nice', ['nice', '-n', '5', 'xcodebuild', '-project', 'Folio.xcodeproj', '-scheme', 'Folio', '-destination', sys.argv[1],
    '-derivedDataPath', 'build', '-jobs', '4', '-quiet', 'ONLY_ACTIVE_ARCH=YES', 'ARCHS=arm64', 'build'])
P
