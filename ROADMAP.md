# Roadmap

Planned for the next release:

- **Enrollment timing:** how long each item took, kept in state and shown by
  `onboardd status` and in the log export.
- **A profile manifest** for iMazing Profile Editor, so the settings can be
  edited with a form instead of raw XML.
- **`validate-config` reads a `.mobileconfig`:** it unwraps the payload instead
  of warning that the payload has to be extracted, so the file you upload is
  the file you check.
- **A required `demoteUser` step that does not depend on the guide:** it runs
  even when the user closes the guide before reaching it, for example from
  the daemon at first login or when the guide closes. Today a user who
  closes the guide early stays an administrator until the next login; the
  workaround is to put the demotion step first.
- **An invalid settings profile is shown as invalid in the window:** when
  the profile is there but invalid, the window says so and points to
  `onboard.log` and `onboardd validate-config`, instead of "Waiting for the
  configuration profile…". A corrected profile is still picked up by itself.
  `onboard.log` already lists each error once, on its own line.
- **Small things from hardware testing:**
  - A finished onboarding step can be run again, and `status` keeps only the
    last run; record each run, or ask before running a finished step again.
  - `status` lists onboarding steps the user skipped, and an unchanged Dock
    is recognized as not needed, like the wallpaper and default apps.
  - While the daemon waits for the configuration profile it logs that it is
    waiting, instead of nothing after `onboardd run starting`.
  - A preflight failure followed by a successful attempt seconds later (for
    example right after a restart, before the network is up) is not shown to
    the user as a failure.

Not yet checked on a Mac:

- **A restart sent from Intune while the window is over Setup Assistant.** The
  window gives way to a restart or shutdown; a restart from the Apple menu
  after login has been checked, a restart from Intune during enrollment has
  not.

Later:

- **Installomator from a release:** vendor a tagged Installomator release
  instead of a snapshot of `main`, and check the helper packages' signatures
  (dockutil, desktoppr, utiluti) before extracting them.
- **No hot-linked logos:** the starter profile and `--demo` load Microsoft
  logos from Wikimedia; use `bundleid:` icons or SF Symbols instead.
- **Kiosk mode only for Setup Assistant:** `--mode setup-assistant` can be
  started by any user and shows a window that cannot be quit (⌃⌥⌘Q still
  works); start it only for `_mbsetupuser`.
- **Clean log lines from the app:** item ids that the app reports with
  Continue anyway are written to `onboard.log` as received; strip line
  breaks.
- **A log file for the app:** the guide's lines (`onboarding …`, "daemon not
  answering", the dry-run completion line) are only in the unified log,
  which a demoted user can't read with `log show`. Let the app write its own
  log file and include it in Export.

Maybe later:

- Waiting for apps Intune deploys itself.
- Other onboarding steps while an optional step waits (an idea, not planned):
  the waiting step keeps its countdown and an "Add now" button that goes
  ahead with the apps already installed, the rest of the guide stays usable,
  and the completion marker waits until that step ends. Required steps and
  the demotion would still hold the guide.
- A completion webhook.
- A scriptable onboarding step, once it's clear whether it should run as root or
  as the signed-in user.

Not planned: issue templates; Platform SSO, Touch ID or FileVault steps (Setup
Assistant already does them); per-item conditions (scope several profiles to
groups instead); a Rosetta item kind or architecture conditions; running
Installomator installs in parallel; more languages until someone asks.

Maintenance:

- **No production profile in the repository root:** a `.gitignore` rule keeps a
  local settings profile from being committed by accident.
- **Unit tests for the daemon's own code:** `DaemonCoordinator` has none
  today. Start with the Retry run claim (two Retry requests at the same
  moment start one run), then the stop on an unreadable `device.json` and
  the expired configuration wait over Setup Assistant.
- **Signing as a separate step:** `build-pkg.sh` signs and notarizes when the
  variables are set; make that an explicit, separate step.
