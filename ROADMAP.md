# Roadmap

Planned for the next release:

- **Enrollment timing:** how long each item took, kept in state and shown by
  `onboardd status` and in the log export.
- **A profile manifest** for iMazing Profile Editor, so the settings can be
  edited with a form instead of raw XML.
- **`validate-config` reads a `.mobileconfig`:** it unwraps the payload instead
  of reporting 0 items, so the file you upload is the file you check.
- **No production profile in the repository root:** a `.gitignore` rule keeps a
  local settings profile from being committed by accident.
- **A required `demoteUser` step that does not depend on the guide:** it runs
  even when the user closes the guide before reaching it, for example from
  the daemon at first login or when the guide closes. Today a user who
  closes the guide early stays an administrator until the next login; the
  workaround is to put the demotion step first.
- **Small things from hardware testing:**
  - A finished onboarding step can be run again, and `status` keeps only the
    last run; record each run, or ask before running a finished step again.
  - `status` lists onboarding steps the user skipped, and an unchanged Dock
    is recognised as not needed, like the wallpaper and default apps.
  - While the daemon waits for the configuration profile it logs that it is
    waiting, instead of nothing after `onboardd run starting`.
  - `reset --device` prints the `launchctl kickstart` command, since the
    daemon is not running on a finished Mac and a new profile alone does not
    start it.
  - A preflight failure followed by a successful attempt seconds later (for
    example right after a restart, before the network is up) is not shown to
    the user as a failure.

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
