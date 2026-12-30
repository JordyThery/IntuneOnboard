# Operations

## Installed files

| Path | Contents |
|---|---|
| `/Applications/Utilities/Intune Onboard.app` | App, daemon (`Contents/MacOS/onboardd`) and bundled tools |
| `/Library/LaunchDaemons/be.jordythery.intuneonboard.daemon.plist` | Daemon; runs provisioning |
| `/Library/LaunchAgents/be.jordythery.intuneonboard.agent.plist` | Agent; runs onboarding at login |
| `/Library/Application Support/IntuneOnboard/` | Device state and downloaded wallpapers |
| `~/Library/Application Support/IntuneOnboard/state/user.json` | Onboarding state per user |
| `/var/log/IntuneOnboard/` | `onboard.log`, `onboard-installomator.log` and their rotated archives (`.1`, `.2`, …); `onboardd.stdout.log`, `onboardd.stderr.log` |

## Deploying in Intune

Assign everything to the same **device** group, in this order.

1. **Settings profile** (required). Your settings profile, for example the
   [starter profile](../Deploy/README.md) after editing, as Devices →
   Configuration → macOS → Templates → **Custom**, with **Deployment channel**
   set to **Device channel**. The Preference file template rejects it
   (`-2016341103`), and user-assigned profiles are not read.
2. **Package** (required). `IntuneOnboard-<version>.pkg` (for 1.4.1:
   `IntuneOnboard-1.4.1-G2.pkg`) as a line-of-business app, assignment
   **required**. Intune redeploys when the build number changes.
3. **Background items profile** (recommended).
   `managed-login-items.mobileconfig` as a Custom profile. Without it, macOS
   shows "Background Items Added" and lets the user disable the agent.
4. **Custom attribute** (recommended). `custom-attribute-onboard-status.sh`
   under Devices → By platform → macOS → Organize devices → Custom attributes
   for macOS → Add. Type **String**; do **not** run as the signed-in user.

If the package arrives before the profile, the app waits ten minutes for it,
then retries at the next login.

Enable **Await Final Configuration** in the Automated Device Enrollment profile,
so Setup Assistant waits and the provisioning window has a pane to appear over.

## Status reporting

The custom attribute reports both stages:

```
provisioning: complete (4/4) · onboarding: in progress (jordy, 3/8)
provisioning: failed (1 failed, 4/4 finished) · onboarding: no console user
provisioning: not applicable (requireADE)
provisioning: skipped (existing Mac) · onboarding: complete (jordy)
not installed
```

| Value | Meaning |
|---|---|
| `not applicable (requireADE)` | `requireADE` is set and the Mac was not enrolled through ADE; nothing runs. |
| `skipped (existing Mac)` | `existingMacs` marked the Mac complete without running either stage. |
| `not installed` | The package is not installed. |
| `onboarding: not started (<user>)` | Common right after enrollment; Intune reports the value from its last script run. |

On a Mac:

```sh
ONBOARDD="/Applications/Utilities/Intune Onboard.app/Contents/MacOS/onboardd"
sudo "$ONBOARDD" status          # the attribute's line
sudo "$ONBOARDD" status --json   # per-item detail
```

## Logs

Press **⌘L** in the app for the log panel. It has tabs for Intune Onboard,
Installomator, the macOS installer and Intune, and **Export…** copies them, with
recent MDM log entries, to `/Users/Shared`. During Setup Assistant it is the
only way to view logs. There the export does not open Finder; the panel shows
the folder's name instead, and links in the help message are not opened.

Script output is logged line by line in `onboard.log`, prefixed with the
item id. Every user on the Mac can read it, so scripts must not print
secrets:

```
item rosetta: starting (attempt 1)
[rosetta] status: Rosetta 2 already installed
item rosetta: success
```

`onboard.log` is written by the background service only. The app's own lines,
such as the guide's `onboarding …` lines, "daemon not answering" and window
events, are in the unified log. From an administrator account (a demoted user
can't read these entries):

```sh
log show --last 1d --info \
    --predicate 'subsystem == "be.jordythery.intuneonboard" AND category == "app"' \
    | grep onboarding
```

## Running again

```sh
sudo "$ONBOARDD" reset --device          # provisioning
sudo "$ONBOARDD" reset --user <name>     # onboarding, that user
```

Steps already in their desired state complete without being repeated.

`reset --device` always makes provisioning run again, also on a Mac that
`existingMacs` skipped or would skip. It leaves a `device.json` that records
the reset (`resetAt`) and has no completion marker. Until the next run starts,
`status` reports `provisioning: not started`, and `status --json` shows
`deviceResetAt`.

On a Mac that is already set up, a provisioning re-run (`reset --device`, then
`sudo launchctl kickstart -k system/be.jordythery.intuneonboard.daemon`) runs
in the background without a window. The provisioning window opens by itself
only during Setup Assistant, and the agent decides whether to show anything
only at login.

To follow the run:

- Open Intune Onboard from `/Applications/Utilities` while it runs. It shows
  the provisioning progress if the signed-in user has no onboarding steps
  left. If onboarding steps remain, it shows onboarding instead.
- `sudo "$ONBOARDD" status --json`
- The log panel (**⌘L**) in the app.
- `/var/log/IntuneOnboard/onboard-installomator.log`

After the run, a failure is shown at the next login, with **Retry failed
items**. A successful run shows nothing.

## Upgrading

Deploy the new package. The installer restarts the daemon and agent without a
reboot. State is kept: completed provisioning and onboarding do not run again.

## Uninstalling

```sh
sudo sh Scripts/uninstall.sh
```

Run it from a copy of the repository (or the release's source): the package
doesn't install it. It removes the app, the launchd jobs, all state and logs.
