# Changelog

## 1.4.1 — 2026-12-24

### Fixed

- `reset --device` no longer deletes downloaded wallpapers, so a user's
  desktop picture stays in place until onboarding runs again.
- The example profile's Rosetta 2 item now installs Rosetta 2 with a script.
  Its Installomator label did not exist, so the item always failed.
- The validation steps in the documentation copy the file to `/var/root`
  instead of `/tmp`.
- Onboarding no longer stays away when a provisioning script given with
  `path` has been removed since, or is in a folder that only root can read.
  This affects versions 1.0.1 to 1.4.0. Contributed by
  [@MTL667](https://github.com/MTL667).
- `onboard.log` lists every error in an invalid settings profile, each on
  its own line, instead of only the number of errors, and logs them once
  instead of every five seconds.

## 1.4.0 — 2026-12-23

### Added

- Steps and items without a `title`, `subtitle` or `icon` get a built-in
  one, in the user's language where it has text. An `open` step is named
  after its app or website, for example "Open Company Portal".
- `organization.supportURL` is shown as plain text under the support text
  when a provisioning item fails.

### Fixed

- A failed run no longer holds Setup Assistant. After three attempts, the
  window offers **Retry failed items** and **Continue anyway**. The Mac stays
  marked as not provisioned, and the failure is shown again at the next
  login.
- A Mac whose preflight checks failed three times can be retried without
  `reset --device`. Failures less than 30 seconds apart count as one
  attempt.
- Onboarding with only optional steps was marked complete before the later
  steps ran, so `demoteUser` could be missed. This affects versions 1.0.1 to
  1.3.0.
- `demoteUser` demotes the user whose guide runs it, runs once per user, can
  be tried again after a failure, and doesn't demote a user who later gets
  administrator rights, for example with Privileges.
- Onboarding steps no longer stay on a spinner, and their results are
  recorded correctly.
- A dry run no longer holds Setup Assistant or uses up a real run's
  attempts.
- `allowQuit: false` no longer blocks logging out, restarting or shutting
  down.
- A damaged `device.json` no longer makes a finished Mac provision again.
- Nothing opens over Setup Assistant: exporting logs no longer opens Finder,
  and links in the help message are not opened.
- Keyboard, VoiceOver and translation fixes.

### Changed

- **Continue** skips optional steps and stays on required ones.
- While the Dock step waits for apps, it shows which ones and the time
  left, with **Don't Wait** to go on.
- An address that can't be reached is named in the window.
- Profile values are checked more strictly: out-of-range numbers are set to
  the nearest limit, and scripts given by `path` need every folder above
  them to be owned by root and not writable by others.
- `onboardd validate-config` warns when a file configures nothing.
- `reset --device` always makes provisioning run again, also on a Mac that
  `existingMacs` skipped.
- `onboard.log` records resets and when the window over Setup Assistant
  closes.

Thanks to [@peterwreiber](https://github.com/peterwreiber) for reporting many
of these issues and testing the fixes.

## 1.3.0 — 2026-12-08

### Added

- German (`de`), Spanish (`es`) and Italian (`it`) for the app's own text,
  the demo scenarios and the example profiles. Intune Onboard now follows the
  Mac's language in English, Dutch, French, German, Swedish, Spanish and
  Italian.

### Fixed

- The Dock step's result now uses the singular form for one app in French and
  Swedish ("1 ignoré" instead of "1 ignorés").

## 1.2.1 — 2026-12-01

### Fixed

- The provisioning window did not appear when the first attempt to open it
  into Setup Assistant failed, as seen on macOS 26.7. The daemon treated the
  attempt as successful and used up its relaunches within seconds. It now
  keeps trying every two seconds for as long as provisioning runs, and
  records the reason in `onboard.log`. Reported by
  [@peterwreiber](https://github.com/peterwreiber) (#3).

## 1.2.0 — 2026-11-18

### Added

- `existingMacs`: for rolling out to Macs already in use. A Mac set up at
  least `setupOlderThanHours` (default 24) before the first run is marked
  complete without running either stage or showing anything, and reports
  `provisioning: skipped (existing Mac)`. Contributed by
  [@peterwreiber](https://github.com/peterwreiber).

## 1.1.0 — 2026-11-16

### Added

- Swedish (`sv`) for the app's own text, the demo scenarios and the example
  profiles. Contributed by [@peterwreiber](https://github.com/peterwreiber).

### Fixed

- Localized profile strings now match language keys case-insensitively and
  with `_` or `-` (`sv_SE`, `sv-SE`, `SV`), try script subtags before the bare
  language (`zh-Hans-CN` → `zh-Hans`), and fall back to another region of the
  same language and script (`sv` → `sv-SE`) before English.
- A `status:` line arriving just after an item finished could be shown on the
  next item.
- Upgrades and `uninstall.sh` left the login agent running in Setup
  Assistant's `_mbsetupuser` session.

## 1.0.2 — 2026-10-05

### Fixed

- A **Try again** started shortly after a run finished could be terminated
  mid-item when the daemon exited.
- Scripts writing more than 64 KB to stderr hung until their timeout.
- A timeout left the script's child processes running.
- Items interrupted mid-run (daemon killed, Mac restarted) were retried
  indefinitely; they now count toward the three-attempt limit.
- A corrupt state file was read as empty, which could re-provision a finished
  Mac. It is now moved aside as `<name>.corrupt` and logged.
- Log rotation settings were ignored on the first run.
- The Setup Assistant click blocker covered only the primary display.
- Upgrades and `uninstall.sh` left the login agent running in background user
  sessions.
- `onboardd reset --user` deleted a file that is never written, so it never
  reset anything. It now removes the user's `user.json`, the file `status`
  reads.
- With `windowPosition: focus`, the backdrop kept showing the previous
  wallpaper after the wallpaper step until the Dock restarted.

### Changed

- `script` items with a `path` are verified through an open file descriptor and
  run from a root-only copy. `$0` is the copy's path.
- Installomator options may not contain unquoted spaces. Quote values that need
  them: `LOGO="/Library/Application Support/logo.png"`.
- Release builds refuse XPC connections when the running binary has no Team ID.
- Onboarding helpers run only from the app bundle.
- `reset --user` rejects names containing path separators.

## 1.0.1 — 2026-09-29

First public release.

- **Provisioning** during Setup Assistant: Installomator labels, scripts,
  waits and device naming, shown in a full-screen window.
- **Onboarding** at first login: wallpaper, Dock, default apps,
  open-and-sign-in steps, and demotion to a standard account.
- `dryRun` renders a complete run without changing the Mac.
- `--demo provisioning` and `--demo onboarding` run without a profile.
- Step status is re-derived from the system on every launch.
- Intune custom attribute reporting both stages.
- Unknown profile keys are reported as errors.
- English, Dutch and French.
- Log panel (⌘L) with export.
