#!/bin/zsh
# ./build.sh          builds Folio for the Simulator
# ./build.sh phone    builds it signed and installs it on Isaac's iPhone Duo, waiting for the phone if it's away
# ./build.sh archive  makes the TestFlight build; ./build.sh upload sends it
# Shares the Mac's one-build-at-a-time lock with every other project here.
set -e
cd ${0:A:h}
xcodegen generate -q
locked() { python3 - "$@" <<'P'
import fcntl, os, sys
from pathlib import Path
lock = os.open(Path.home() / '.apple-build.lock', os.O_RDWR | os.O_CREAT, 0o600)
fcntl.flock(lock, fcntl.LOCK_EX)
os.set_inheritable(lock, True)
os.execvp('nice', ['nice', '-n', '5', *sys.argv[1:]])
P
}
build=(xcodebuild -project Folio.xcodeproj -scheme Folio -derivedDataPath build -jobs 4 -quiet ONLY_ACTIVE_ARCH=YES ARCHS=arm64)

if [[ -z $1 ]]; then
  locked $build -destination 'generic/platform=iOS Simulator' build
  exit
fi

duo=00008160-000819E80AE80036
key() { python3 -c "import json,os,sys; print(os.path.expanduser(json.load(open(os.path.expanduser('~/.config/corollary-personal-agent/release.json')))[sys.argv[1]]))" $1 }
~/.local/bin/signing-unlock
auth=(-allowProvisioningUpdates -authenticationKeyPath $(key keyPath) -authenticationKeyID $(key keyId) -authenticationKeyIssuerID $(key issuerId))
if [[ $1 == archive ]]; then
  locked $build -configuration Release -destination 'generic/platform=iOS' -archivePath build/next.xcarchive $auth CURRENT_PROJECT_VERSION=$(date +%Y%m%d%H%M) archive
  # Swapped in whole, so an upload never picks up half a build.
  rm -rf build/Folio.xcarchive && mv build/next.xcarchive build/Folio.xcarchive
  exit
fi
if [[ $1 == upload ]]; then
  locked xcodebuild -exportArchive -archivePath build/Folio.xcarchive -exportPath build/upload -exportOptionsPlist ~/.appstoreconnect/ExportOptions.plist $auth
  exit
fi
locked $build -configuration Release -destination 'generic/platform=iOS' -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  -authenticationKeyPath $(key keyPath) -authenticationKeyID $(key keyId) -authenticationKeyIssuerID $(key issuerId) \
  CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD) build
echo "Signed. Waiting for the phone (unlocked, on the same Wi-Fi as this Mac)."
until xcrun devicectl device install app --device $duo build/Build/Products/Release-iphoneos/Folio.app --timeout 30 >/dev/null 2>&1; do sleep 20; done
xcrun devicectl device process launch --device $duo com.isaacentebi.folio >/dev/null 2>&1 || true
echo "Folio is on the phone."
