# Building and testing

## Signing prerequisites

```sh
security find-identity -v -p codesigning | grep "Developer ID Application"
security find-identity -v | grep "Developer ID Installer"
xcrun notarytool store-credentials intuneonboard-notary
```

`store-credentials` needs an Apple ID and an app-specific password. Xcode's
account sign-in is not used by `notarytool`.

## Building

```sh
TEAM_ID="<TEAMID>" \
DEVELOPER_ID_APP="Developer ID Application: <name> (<TEAMID>)" \
DEVELOPER_ID_INSTALLER="Developer ID Installer: <name> (<TEAMID>)" \
NOTARY_PROFILE="intuneonboard-notary" \
Scripts/build-pkg.sh
```

Output: `dist/IntuneOnboard-<version>.pkg`. The script deletes `build/` and
`dist/` before starting. It ends by reporting whether the package is stapled
and accepted by Gatekeeper. Without the signing variables it builds an
unsigned package.

To notarize an existing package:

```sh
xcrun notarytool submit dist/IntuneOnboard-<version>.pkg \
    --keychain-profile intuneonboard-notary --wait
xcrun stapler staple dist/IntuneOnboard-<version>.pkg
```

Unit tests:

```sh
cd Packages/OnboardCore
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## Testing on a device

1. Upload the package as a required line-of-business app and the settings as
   a Custom profile, both to a device group.
2. Enable **Await Final Configuration** in the ADE enrollment profile.
3. Erase the Mac and enroll it. The provisioning window appears once
   enrollment completes.

During Setup Assistant:

| Keys | Action |
|---|---|
| ⌘L | Log panel. **Export…** writes all logs to `/Users/Shared/IntuneOnboardLogs-<timestamp>` and shows the folder name; Finder does not open. |
| ⌃⌥⌘Q | Quit the window. Provisioning continues. |
| Space | Serial number barcode. With Keyboard navigation on, Space presses the focused button instead. |
| ⌃⌥⌘T | Root Terminal (macOS), if the window cannot be quit. |

If the window shows "Waiting for the configuration profile…", check that the
profile arrived:

```sh
ls -l "/Library/Managed Preferences/be.jordythery.intuneonboard.plist"
sudo profiles show -type configuration | grep -i intuneonboard
```

### Script files given by path

This checks that a provisioning script given with `path` runs when it is in a
folder only root can read, and that onboarding still opens when a script has
removed itself. The files must exist before the daemon reads the settings, so
run it on a Mac that is already enrolled.

1. Create the two scripts in a folder only root can read:

   ```sh
   sudo mkdir -p -m 700 /Library/OnboardTest/Scripts
   printf '#!/bin/zsh\necho "status: root-only script ran"\n' \
     | sudo tee /Library/OnboardTest/Scripts/root-only.sh >/dev/null
   printf '#!/bin/zsh\nrm -f /Library/OnboardTest/Scripts/remove-me.sh\necho "status: removed itself"\n' \
     | sudo tee /Library/OnboardTest/Scripts/remove-me.sh >/dev/null
   sudo chmod 700 /Library/OnboardTest
   sudo chmod 755 /Library/OnboardTest/Scripts/*.sh
   ```

   The script runs from a copy, so `remove-me.sh` names its own path instead
   of using `$0`.
2. Add two `script` items to the provisioning items in the settings profile,
   with `path` set to `/Library/OnboardTest/Scripts/root-only.sh` and
   `/Library/OnboardTest/Scripts/remove-me.sh`, and keep the onboarding items.
   Check the profile on the Mac with `validate-config` (see
   [Configuration](Configuration.md)).
3. Run provisioning again (see [Re-running](#re-running)). Both items must
   end as done in `onboard.log`, and `remove-me.sh` must be gone.
4. Create a new local user and log in as that user. The onboarding guide must
   open, with every onboarding step.

`validate-config` now reports the settings as invalid, because `remove-me.sh`
no longer exists. That is expected: the daemon and `validate-config` check the
files, and the app at login does not. Afterwards, remove the test folder with
`sudo rm -rf /Library/OnboardTest` and the two items from the profile.

## Collecting diagnostics

```sh
ONBOARDD="/Applications/Utilities/Intune Onboard.app/Contents/MacOS/onboardd"
mkdir ~/Desktop/onboard
sudo cp /var/log/IntuneOnboard/*.log ~/Desktop/onboard/
sudo "$ONBOARDD" status --json > ~/Desktop/onboard/status.json
log show --last boot --info \
    --predicate 'subsystem == "be.jordythery.intuneonboard"' \
    > ~/Desktop/onboard/unified.log
```

Session and window events are only in the unified log, and so are the
guide's own lines: the `onboarding …` lines, "daemon not answering" and the
dry-run completion line. `onboard.log` is written by the background service
only. To find the guide's lines (run this from an administrator account; a
demoted user can't read these entries):

```sh
log show --last 1d --info \
    --predicate 'subsystem == "be.jordythery.intuneonboard" AND category == "app"' \
    | grep onboarding
```

## Re-running

```sh
sudo "$ONBOARDD" reset --device
sudo launchctl kickstart -k system/be.jordythery.intuneonboard.daemon
```

To test settings without Intune on a Mac that is not MDM-enrolled, copy a bare
settings plist to `/Library/Managed Preferences/be.jordythery.intuneonboard.plist`
(owner root:wheel, mode 644).
