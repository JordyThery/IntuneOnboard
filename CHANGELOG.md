# Changelog

## 1.4.0 — 2026-12-23

### Added

- Steps and items without a `title` show a built-in title in the user's
  language, such as "Wallpaper", "Dock" or "App installation", instead of
  their `id`. Onboarding steps without a `subtitle` or `icon` get a built-in
  one too, and an `open` step is named after its app or website, for example
  "Open Company Portal". The configuration documentation lists them.
- `organization.supportURL` is shown as plain text under the support text
  when a provisioning item fails.

### Fixed

- Setup Assistant is no longer held by a failed provisioning run. Without
  `allowContinueOnError`, once a failed required item or a failed preflight
  check has used its three attempts, the window over Setup Assistant shows
  **Retry failed items** and **Continue anyway**. **Continue anyway** closes
  the window so Setup Assistant can create the user account; the Mac stays
  marked as not provisioned, `onboard.log` records the failed items, and the
  failure is shown again at the next login. `allowContinueOnError` works as
  before.
- A Mac whose preflight failed three times can be retried, over Setup
  Assistant and at login. A retry checks preflight and sets the device name
  again before running the items. Before, such a Mac was not provisioned
  until an administrator ran `reset --device`. Preflight failures less than
  30 seconds apart count as one attempt, so a network that is still coming
  up after a restart no longer uses up all three attempts.
- **Retry failed items** is disabled while a retry round runs and shows the
  attempt in progress, for example "Retrying… (attempt 2 of 3)", so
  repeated clicks no longer start extra runs. The documentation now states
  the limit correctly: an item is tried at most three times in total, the
  first attempt included. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A dry run no longer holds Setup Assistant: the window shows the result,
  closes whatever the outcome, and does not reopen during Setup Assistant.
  A dry run whose preflight failed is not retried until a user logs in, and
  its failures no longer count toward a real run's attempts. Before, a
  failing preflight in a dry run reopened the window about every ten
  seconds. Reported by [@peterwreiber](https://github.com/peterwreiber).
- Setup over Setup Assistant can no longer wait without end. When it makes
  no progress for longer than the running item's `timeout` plus two
  minutes, the window says so and offers **Continue anyway**, and
  **Continue anyway** stays available when no settings profile arrives
  within ten minutes. Setup also no longer stops when a helper program
  finishes very quickly.
- Onboarding is no longer marked complete before its steps have run when
  none of them is `required`. The guide is complete once the user has gone
  through every step: done it, kept the current setting, or moved on to
  another step; `required` steps cannot be skipped. Until then the guide
  opens again at the next login. Once it is complete, Continue becomes
  **Done** and the window closes. Versions 1.0.1 to 1.3.0 are affected: with
  only optional steps, later steps such as `demoteUser` only ran if the user
  opened them. Reported by [@peterwreiber](https://github.com/peterwreiber).
- `demoteUser` is reliable. It demotes the user whose guide runs it (before,
  with fast user switching, whoever was at the screen). A failed demotion
  shows **Try again** and is tried again at the next launch, and
  `mode: interactive` shows its button. A demotion that got no answer from
  the background service is checked again, and an account that is now a
  standard account counts as demoted. The step runs once per user: once it
  has demoted the user, or found a standard user, it stays done and does not
  demote a user who later gets administrator rights, for example with
  Privileges. `reset --user` runs it again. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- Onboarding steps finish and report their result reliably. A wallpaper
  download or a demotion is no longer cut off when the service stops five
  seconds after starting, and both have a time limit, so a spinner can no
  longer stay forever. A step that was running when the app quit is offered
  again at the next launch. A step that failed but is now done on the Mac
  (`demoteUser`, `wallpaper`, and `open` with `validatePath`) is recorded as
  done, so the step, the "x of y done" count, `user.json` and the completion
  marker agree. An icon that could not be downloaded because the network was
  not up yet is tried again every 15 seconds, up to five times. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A damaged `device.json` no longer makes a finished Mac provision again, or
  an unfinished Mac count as an existing one. Provisioning stops, the window
  shows that setup can't start, and `onboard.log` says to restore the file
  or run `onboardd reset --device`.
- `reset --device` always runs provisioning again, also when
  `existingMacs.skip` is on, and prints the command that starts it at once.
  Until the run starts, `status` reports `provisioning: not started`.
  Reported by [@peterwreiber](https://github.com/peterwreiber).
- With `allowQuit: false`, logging out, restarting and shutting down are no
  longer blocked; only Quit is. The guide opens again at the next login, and
  the window over Setup Assistant gives way to a restart or shutdown.
- Nothing opens over Setup Assistant: exporting logs no longer opens Finder
  (the log panel shows the folder's name instead), and links in the help
  message are not opened. The app no longer starts inside Setup Assistant's
  own account, and an installation during Setup Assistant no longer starts
  the login item there.
- Keyboard and VoiceOver: with Keyboard navigation on, Space presses the
  focused button, such as **Retry failed items**. Onboarding steps can be
  opened from the keyboard and with VoiceOver, and the controls inside an
  open step are reached one by one. The wallpaper thumbnails, the log export
  button and the help button have VoiceOver labels.
- Exported logs go into a folder named like
  `IntuneOnboardLogs-20261221-003641`. Before, the name had a colon, which
  Finder shows as a slash and some archive tools reject.
- Translation fixes in German, Dutch, Swedish and Italian.

### Changed

- Continue in the onboarding guide skips an unfinished optional step and
  moves on. On a required step that is not done, it stays and says that the
  step is required. Continue never starts a step. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A Dock step that waits for apps (`waitForItemsTimeout`) shows which apps it
  waits for and the time left, for example "Waiting for Microsoft Edge…
  4:30". Other unfinished steps the user opens meanwhile say which step they
  wait for, and offer **Don't Wait**; steps that are already done don't.
  **Don't Wait**, or Continue, ends the wait and sets up the Dock with the
  apps that are installed. Continue on the Dock's card then moves on; on
  another card it stays there, and an automatic demotion opened meanwhile
  starts once the Dock is done. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- When setup cannot start because a required address cannot be reached, the
  window names it, for example "Couldn't reach login.microsoftonline.com.
  Check the network connection.", over Setup Assistant and at login.
  Reported by [@peterwreiber](https://github.com/peterwreiber).
- Profile values are checked more strictly. A number outside its documented
  range is set to the nearest limit, with a warning in `onboard.log` and from
  `onboardd validate-config`; the profile still loads, and a negative number
  stays an error. An Installomator `label` may only contain letters, digits,
  `_` and `-`. A `script` given by `path` runs only when every folder above
  it is owned by root and not writable by group or others; otherwise that
  item fails and the rest of the profile still runs. A downloaded
  wallpaper's file name keeps only letters, digits, `.`, `_` and `-`.
- `onboardd validate-config` warns when a file configures nothing (no
  provisioning and no onboarding items), and says when the file is a whole
  `.mobileconfig` whose `be.jordythery.intuneonboard` payload has to be
  extracted first. The exit code stays `0`.
- `onboardd status` and `reset --user` no longer follow symbolic links inside
  the user's home folder. `managed-login-items.mobileconfig` approves the
  launchd jobs and the app only when they are signed with the release Team
  ID.
- Better logs. `onboard.log` records `reset --device` and `reset --user`
  with the time, and when the window over Setup Assistant actually closes.
  The guide's lines are in the unified log, and the documentation gives the
  `log show` command that finds them (it needs an administrator account).
  Opening a step and pressing **Export…** are logged, with the export
  folder's name. "daemon not answering" appears once per launch, a dry run's
  completion line is marked "(dry run, not saved)", and without
  `progress.json` the app logs "not started" at login. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- The documentation notes that a demoted account loses Remote Login (SSH)
  when Remote Login is limited to administrators. Reported by
  [@peterwreiber](https://github.com/peterwreiber).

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
