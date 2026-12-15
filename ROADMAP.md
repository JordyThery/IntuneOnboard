# Roadmap

## To fix

- `reset --device` doesn't re-run provisioning on a Mac older than
  `existingMacs.setupOlderThanHours` when `existingMacs.skip` is on: it deletes
  the device state, so `ExistingMac.applies` marks the Mac complete instead. An
  explicit reset must always re-run.

Planned for the next release:

- **Enrollment timing:** how long each item took, kept in state and shown by
  `onboardd status` and in the log export.
- **A profile manifest** for iMazing Profile Editor, so the settings can be
  edited with a form instead of raw XML.
- **`validate-config` reads a `.mobileconfig`:** it unwraps the payload instead
  of reporting 0 items, so the file you upload is the file you check.
- **No production profile in the repository root:** a `.gitignore` rule keeps a
  local settings profile from being committed by accident.

Maybe later:

- Waiting for apps Intune deploys itself.
- A completion webhook.
- A scriptable onboarding step, once it's clear whether it should run as root or
  as the signed-in user.

Not planned: issue templates; Platform SSO, Touch ID or FileVault steps (Setup
Assistant already does them); per-item conditions (scope several profiles to
groups instead); a Rosetta item kind or architecture conditions; running
Installomator installs in parallel; more languages until someone asks.
