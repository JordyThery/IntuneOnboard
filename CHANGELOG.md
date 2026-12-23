# Changelog

## Unreleased

### Fixed

- Setup Assistant is no longer held by a failed provisioning run. Without
  `allowContinueOnError`, once a failed required item has used its automatic
  retries, the window over Setup Assistant shows **Retry failed items** and
  **Continue anyway**. **Continue anyway** closes the window so Setup
  Assistant can create the user account; the Mac stays marked as not
  provisioned, `onboard.log` records the failed items, and the failure is
  shown again at the next login. `allowContinueOnError` works as before.
- A dry run no longer holds Setup Assistant: the window shows the result and
  closes, whatever the outcome. Once closed, the window no longer reopens
  during Setup Assistant, and a dry run whose preflight failed is not retried
  until a user logs in. Before, a failing preflight in a dry run reopened the
  window about every ten seconds until Setup Assistant ended. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A dry run's preflight failures no longer count toward a real run's limit of
  three attempts.
- Onboarding is no longer marked complete before its steps have run when none
  of them is `required`. The guide is now complete once the user has gone
  through every step: done it, kept the current setting, or moved on to
  another step. Steps marked `required` cannot be skipped this way. Until
  then the guide opens again at the next login. Versions 1.0.1 to 1.3.0 are
  affected: with only optional steps, the guide was marked complete before
  its first step ran, so later steps such as `demoteUser` only ran if the
  user opened them. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- At login, **Retry failed items** is disabled while a retry round runs and
  shows which attempt is in progress, for example "Retrying… (attempt 2 of
  3)". Repeated clicks no longer start extra runs. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- The documentation now states the retry limit correctly: a failed item is
  tried at most three times in total, the first attempt included. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- `reset --device` now always runs provisioning again, also when
  `existingMacs.skip` is on and the Mac was set up more than
  `setupOlderThanHours` ago. Until the run starts, `status` reports
  `provisioning: not started`.
- A Mac whose preflight failed three times can be retried: **Retry failed
  items** is now offered after preflight failures too, over Setup Assistant
  next to **Continue anyway** and at login. A retry checks preflight and
  sets the device name again before running the items. If that check fails
  again, the window shows the result straight away and the button can be
  pressed again. Before, such a Mac was never provisioned until an
  administrator ran `reset --device`.
- Preflight failures less than 30 seconds apart count as one attempt, so a
  network that is still coming up after a restart no longer uses up all
  three attempts within half a minute.
- A `demoteUser` step that failed, or that uses `mode: interactive`, can now
  run: the step shows **Try again** after a failure, and a button in
  interactive mode. A failed automatic demotion is also tried again at the
  next launch. Before, the user could stay an administrator.
- A wallpaper download or a demotion is no longer cut off when the service
  stops five seconds after starting. Both now have a time limit, so a step
  can no longer show its spinner forever.
- A `demoteUser` step whose request got no answer from the background
  service is checked again: an account that is now a standard account counts
  as demoted. The message shown when the service does not answer is now in
  the user's language. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A step that failed but is now done on the Mac is recorded as done, so the
  step, the "x of y done" count, `user.json` and the completion marker agree.
  This applies to `demoteUser`, `wallpaper`, and `open` steps with
  `validatePath`; other steps keep their failure. Before, such a step could
  show a check mark and an error at the same time and keep the guide from
  completing. Reported by [@peterwreiber](https://github.com/peterwreiber).
- Setup could stop indefinitely when a helper program finished very
  quickly. This affected provisioning items as well as onboarding steps.
- In the onboarding guide, Continue on a required step that is not done
  stays on that step and says that it is required, instead of moving to a
  skipped step. Continue never starts a step. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- The guide's window closes when the guide is complete: Continue becomes
  **Done** as soon as the completion marker is written, also while skipped
  steps are still listed. Before, the window stayed open. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A step that was running when the app quit is offered again at the next
  launch instead of staying "running", and a skipped step that later runs is
  no longer listed as skipped. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- Exported logs go into a folder named like
  `IntuneOnboardLogs-20261221-003641`. Before, the name had a colon between
  the hour and the minutes, which Finder shows as a slash and some file
  systems and archive tools reject.
- `demoteUser` now demotes the user whose guide runs the step. Before, with
  fast user switching, it demoted whoever was at the screen.
- A damaged `device.json` no longer makes a finished Mac provision again, or
  an unfinished Mac count as an existing one. Provisioning stops, the window
  shows that setup can't start, and `onboard.log` says to restore the file
  or run `onboardd reset --device`.
- When no settings profile arrives within ten minutes during Setup
  Assistant, **Continue anyway** stays available. Before, the window could
  start another ten-minute wait and hide the button.
- With `allowQuit: false`, logging out, restarting and shutting down are no
  longer blocked; only Quit is. The guide opens again at the next login. The
  window over Setup Assistant also gives way to a restart or shutdown.
- The app no longer starts inside Setup Assistant's own account, and an
  installation during Setup Assistant no longer starts the login item there.
- An icon that could not be downloaded because the network was not up yet
  is tried again, every 15 seconds up to five times.
- Over Setup Assistant, exporting logs no longer opens Finder (the log panel
  shows the folder's name instead), and links in the help message are not
  opened.
- With Keyboard navigation on, Space presses the focused button, such as
  **Retry failed items**, instead of showing the barcode.
- Onboarding steps can be opened from the keyboard and with VoiceOver, and
  the controls inside an open step are reached one by one. The wallpaper
  thumbnails, the log export button and the help button have VoiceOver
  labels.
- `organization.supportURL` is now shown, as plain text under the support
  text when provisioning fails.
- Translation fixes in German, Dutch, Swedish and Italian.
- An onboarding step or provisioning item without a `title` now shows a
  built-in title in the user's language, such as "Wallpaper", "Dock" or
  "App installation", instead of its `id`. Onboarding steps without a
  `subtitle` or `icon` also get a built-in one, and an `open` step is named
  after its app or website, for example "Open Company Portal". The built-in
  titles and icons are listed in the configuration documentation.

### Changed

- Numbers in the settings profile are kept within documented ranges. A value
  outside its range is set to the nearest limit, with a warning in
  `onboard.log` and from `onboardd validate-config`; the profile still
  loads. A negative number stays an error.
- An Installomator `label` may only contain letters, digits, `_` and `-`.
- A `script` given by `path` runs only when every folder above it is owned by
  root and not writable by group or others. Otherwise the item fails with
  that reason; the rest of the profile still runs.
- A downloaded wallpaper's file name keeps only letters, digits, `.`, `_`
  and `-` from its URL.
- `onboardd status` and `reset --user` no longer follow symbolic links
  inside the user's home folder.
- `managed-login-items.mobileconfig` approves the launchd jobs and the app
  only when they are signed with the release Team ID.
- `reset --device` and `reset --user` now record the reset, with the time, in
  `onboard.log`, so a provisioning run that follows a reset shows its cause.
- Continue in the onboarding guide now also works on an unfinished optional
  step: it skips the step and moves on, as selecting another step already
  did.
- A Dock step that waits for apps (`waitForItemsTimeout`) shows which apps it
  waits for and the time left, for example "Waiting for Microsoft Edge…
  4:30". Only the step that is running shows a spinner. **Don't Wait**, or
  Continue, ends the wait and sets up the Dock with the apps that are
  installed; Continue on the Dock's card then moves on. Before, the window
  offered nothing to do until the wait was over. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- While a step runs, another step that the user opens says which step it is
  waiting for, and an automatic demotion opened meanwhile starts once that
  step has finished. While the Dock waits, that step also offers **Don't
  Wait**, and Continue there ends the wait without leaving the step. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- When setup cannot start because a required address cannot be reached, the
  window names it, for example "Couldn't reach login.microsoftonline.com.
  Check the network connection.", over Setup Assistant and at login.
  Reported by [@peterwreiber](https://github.com/peterwreiber).
- If setup over Setup Assistant makes no progress for longer than the
  running item's `timeout` plus two minutes, the window says that setup is
  taking longer than expected and offers **Continue anyway**.
- `onboard.log` records when the window over Setup Assistant actually
  closes. In the unified log, "daemon not answering" appears once per launch
  instead of at every retry, and the completion line of a dry run is marked
  "(dry run, not saved)". An `open` step that has opened its app is logged as
  waiting for the user, and is stored as done once its `validatePath` exists.
  Reported by [@peterwreiber](https://github.com/peterwreiber).
- The documentation notes that a demoted account loses Remote Login (SSH)
  when Remote Login is limited to administrators, and that an automatic
  `demoteUser` step also starts when the user arrives there with Continue. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- A `demoteUser` step runs once per user. Once it has demoted the user, or
  found a standard user, it stays done, also after a relaunch, and no longer
  demotes a user who later gets administrator rights, for example with
  Privileges. A failed demotion is still tried again; `reset --user` runs
  the step again. Before, an open guide demoted the user again each time
  they became an administrator. Reported by
  [@peterwreiber](https://github.com/peterwreiber).
- The guide's lines (`onboarding …`, "daemon not answering", the dry-run
  completion line) are in the unified log, not in `onboard.log`. The
  documentation now gives the `log show` command that finds them; it needs
  an administrator account. Opening a step and pressing **Export…** are
  now logged, with the export folder's name.
- `reset --device` prints the command that starts provisioning at once. At
  login without `progress.json`, the app logs "not started" instead of
  "inProgress". Reported by [@peterwreiber](https://github.com/peterwreiber).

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
