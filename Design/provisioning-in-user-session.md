# Showing provisioning in a signed-in user's session

Status: proposal, December 2026. No code has changed.

## Problem

When provisioning runs again on a Mac that's already set up, there's no window.
Examples: `reset --device` and a kickstart, or a package that arrives after
Setup Assistant. Administrators expect the provisioning window, but they
currently have to follow the run with `status --json` and the logs.

## Current behaviour

- **Daemon.** `SessionMonitor` polls the console user every 2 s. It launches the
  app only when the console user is `_mbsetupuser` and `isRunActive()` is true.
  The launch uses `launchctl asuser <uid> open -a … --args --mode
  setup-assistant` (`SetupAssistantLauncher`). It relaunches the app at most
  three times (`RelaunchPolicy`), and ⌃⌥⌘Q suppresses relaunching.
- **Agent.** The agent (`RunAtLoad`, `Aqua`) starts the app with `--mode user`.
  This happens at login, and at install because postinstall bootstraps the
  agent into `gui/<console uid>`. `AppDelegate` uses `UserSessionGate` to
  decide whether to show a window and otherwise exits before one appears. The
  window shows when:
  - onboarding is outstanding, or
  - the device isn't complete and `ProvisioningNews` isn't `.nothing`. A
    missing `progress.json` counts as `.inProgress`.
- **User mode.** The app already shows provisioning progress over XPC
  (`OnboardServiceClient`) as a normal window, not kiosk. It shows provisioning
  instead of onboarding when either of these holds:
  - there's an unseen failure, or
  - the run is in progress and no onboarding steps remain.

  Otherwise it shows onboarding.
- **`reset --device`** deletes `/Library/Application Support/IntuneOnboard/`,
  including `device.json` and `progress.json`.
- **The daemon exits** once the run settles. An XPC connection starts it again
  (MachServices), and it then runs again unless the device marker is present.

Options A and B below reuse the user-mode window. Neither adds kiosk behaviour:
no blocking windows, no window level, and Quit stays as it is today (removed
only under `onboarding.allowQuit: false`).

## Option A: `reset --device --show`

An administrator-initiated, one-shot launch.

| Topic | Behaviour |
|---|---|
| When it launches | Right after the state is removed, once, into the console user's session (`stat -f %u /dev/console`): `launchctl asuser <uid> open -a … --args --mode user --launched-by reset-show`. It doesn't launch if nobody is signed in, or if the console user is `_mbsetupuser` or `loginwindow`. It prints why and still resets. `--show` without `--device` is a usage error. |
| Starting the run | The app's XPC connection starts the daemon, so the run probably starts without a kickstart. Verify this on a test Mac. If confirmed, the docs can drop the kickstart step for `--show`. |
| Relaunch | None. The command launches once and exits. Closing the window ends it for this run. |
| Kiosk | None. |
| Onboarding outstanding | The app shows onboarding, as it does at login. Decision needed: either accept that, or add `--show-provisioning` so the provisioning card shows first and **Done** moves on to onboarding (the existing `showsProvisioningFirst` path). Recommended: accept it. The command is a testing aid, and the onboarding card is what the user would see at login anyway. |
| `existingMacs` | `reset --device` removes `device.json`, so `ExistingMac.applies` is true again on a Mac older than `setupOlderThanHours`. The daemon then marks it skipped instead of provisioning, and the app exits silently. `ExistingMac.recordUserSkipped()` also marks onboarding done for a user without `user.json`. This already happens with today's `reset --device`. `--show` should warn before launching: "existingMacs applies; the run will be skipped". |
| `requireADE` | The app's `EnrollmentCheck` exits before any window appears. `--show` prints that the Mac is out of scope and doesn't launch. |
| Fast user switching | Only the console user at the time of the command gets the window. Other sessions get nothing. A user who switches in later sees the window at their next login, following the normal rules. |
| End of a successful run | "Your Mac is ready" with **Done**. There's no auto-close: `exitIfFinished` is kiosk-only. Without onboarding configured, **Done** records the acknowledgement (`acknowledgeForThisUser`), so the next login shows nothing. |
| End of a failed run | "Setup finished with problems" with **Retry failed items**. **Continue anyway** appears only with `allowContinueOnError`, as today. The failure also shows at the next login until it's dismissed. |
| Where the code goes | `Reset` lives in `OnboardCLI`, which can't see `SetupAssistantLauncher` in the `onboardd` target. There are two ways to solve it: move the launcher to `OnboardCore` with a `mode` parameter, or handle `reset --show` in `onboardd/main.swift` after `OnboardCommands` resets. The first is cleaner and is also needed for Option B. |

## Option B: `provisioning.showInUserSession`

A configuration key (bool, default `false`). When set, `SessionMonitor` also
launches the user-mode window for a signed-in user while a run is active.

| Topic | Behaviour |
|---|---|
| When it launches | On a poll where all of these hold: the key is true, the console user is a real user (not `_mbsetupuser`), the run is active, and the coordinator phase is `.running`. Waiting for `.running` means preflight has passed, so `existingMacs` and `requireADE` have already been decided. The app must also not already be running in that session (`AppPresence`): the agent may have started it at login or install. Command: `--mode user --launched-by daemon-user-session`. |
| Relaunch | Never. The monitor keeps a set of uids it launched into during this daemon run and launches into each uid at most once. It doesn't relaunch after the window is closed, quit or crashed: a closed window and a crash can't be told apart cheaply, and the user's choice wins. `RelaunchPolicy` stays Setup Assistant-only. A failed launch command (`launchctl asuser` non-zero) is retried on the next poll, as for Setup Assistant. Nothing was shown, so it isn't a relaunch. |
| Kiosk | None. |
| Onboarding outstanding | No launch. The agent already shows onboarding at login, and a provisioning card on top would interrupt it. The app decides this, because it already has `LiveOnboarding.hasOutstandingWork` and the daemon shouldn't read home folders: launched with `daemon-user-session` and onboarding outstanding, it exits before a window, like the existing `AppDelegate` gate. The uid still counts as launched. |
| `existingMacs` | Never launches: the daemon marks the Mac skipped before preflight, so the phase never reaches `.running`. |
| `requireADE` | Never launches: preflight fails with `notADE`, so the phase never reaches `.running`. |
| Fast user switching | Each user who becomes the console user while the run is `.running` gets the window once. A session that's switched away keeps its window. Users who log in during the run are covered by the agent, and the `AppPresence` check prevents a second copy. |
| End of a successful run | Same as Option A: "Your Mac is ready" with **Done**, no auto-close. An alternative is to close after 5 s, as kiosk mode does, because the user didn't ask for this window. Recommended: keep **Done**, which matches user mode everywhere else. |
| Validation | `validate-config` accepts the key under `provisioning`, as a bool. Document it in `Docs/Configuration.md` and add it to the example profile. |

## Option C: `provisioning.runAt` (Setup Assistant or after first login)

Suggested by the same tester: a setting that chooses when provisioning runs.
Design only; nothing is built.

| Topic | Behaviour |
|---|---|
| The key | `provisioning.runAt`, a string: `setupAssistant` (default, today's behaviour) or `afterLogin`. `validate-config` rejects other values. |
| `setupAssistant` | Unchanged: the run starts as soon as the profile arrives, and the window is shown over Setup Assistant. |
| `afterLogin` | The daemon waits until the console user is a real user (not `_mbsetupuser` or `loginwindow`), then starts preflight and the items. Setup Assistant shows nothing and is never held. The agent's user-mode window shows the progress, as it already does for a run in progress when no onboarding steps remain. |
| Onboarding | Under `afterLogin`, provisioning would normally run while onboarding is on screen. Decision needed: hold onboarding until provisioning finishes (the `showsProvisioningFirst` path, showing provisioning first), or run both side by side. Recommended: provisioning first, so installed apps exist before the Dock and default-app steps run. |
| `existingMacs` | Unchanged: decided before the run. `afterLogin` only moves when a new Mac's run starts. |
| `requireADE` | Unchanged: preflight still decides, and nothing is shown on an ineligible Mac. |
| Logging out mid-run | The run continues in the background, as any run does. The next user to log in gets the window through the agent. |
| Interaction with A and B | `afterLogin` needs the user-session window to appear reliably at first login, which the agent already does. Option B would only matter for a run that starts while a user is already signed in. |
| Why it might be wanted | Setup Assistant finishes quickly and the user lands on the desktop at once; a failure never touches Setup Assistant. The cost: the user may start working before required apps are installed. |

Tests, if built: `runAt` decodes and defaults to `setupAssistant`; an unknown
value is a validation error; the daemon's start decision (a pure type, inputs:
the setting and the console user) waits under `_mbsetupuser` and
`loginwindow` and starts for a real user; the Setup Assistant launch never
happens under `afterLogin`.

## Tests

**Unit tests (Swift Testing, `OnboardCore`):**
- **Launch decision.** Extract the user-session decision into a pure type next
  to `RelaunchPolicy`, for example `UserSessionLaunchPolicy`. Its inputs are the
  setting, the console user, the phase, the app running, and the uids already
  launched; its output is launch or skip. Cases:
  - `_mbsetupuser` is never a user-session launch.
  - Every phase other than `.running` skips.
  - A uid is launched once, and is never launched again after the app is gone.
  - A failed launch command doesn't count as launched.
  - Two uids under fast user switching each launch once.
  - The setting off skips.
- **App gate.** Add a `launchedBy: daemon-user-session` input to the
  `UserSessionGate` tests: onboarding outstanding means no window.
- **`LaunchArguments.parse`:** `--launched-by reset-show` and
  `daemon-user-session` parse as user mode.
- **`Reset`:**
  - `--show` without `--device` throws a `ValidationError`.
  - With no console user, it prints and doesn't launch. Use an injected
    launcher.
  - With `existingMacs` applying, it warns.
- **Configuration:** `showInUserSession` decodes, defaults to `false`, and a
  non-bool value is a validation error.

**On a test Mac (add to `Docs/TestRunbook.md`):**
- **A:** on a set-up Mac without `existingMacs`, run `reset --device --show`
  with a user signed in. Check that the window appears, shows progress, ends
  on "Your Mac is ready", and doesn't come back after **Done**.
- **B:** set the key, run `reset --device`, then kickstart. Check that the
  window appears once. Close it, and check that it stays closed until the run
  ends.
- **Both:** with onboarding outstanding, `existingMacs` applying, and
  `requireADE` on a non-ADE Mac, check that no provisioning window appears.

## Try first on a test Mac

The agent may already cover the most common case. Check this before building
either option.

1. **Late package install with a user signed in.** Use a Mac that went through
   Setup Assistant without the package and is younger than
   `setupOlderThanHours`, or has no `existingMacs` in the profile. Install the
   profile, then the package, while the user is signed in. Expected:
   postinstall bootstraps the agent, the app starts in user mode, sees no
   `progress.json` (`.inProgress`), and shows the progress window. Check
   `onboard.log` and the unified log for `provisioning news: inProgress`.
2. **Same, with onboarding outstanding** for that user. Expected: onboarding
   shows, not provisioning.
3. **Same, with `existingMacs` applying.** Expected: no window, and `status`
   shows `skipped (existing Mac)`.
4. **Upgrade on a completed Mac.** Install a newer package. Expected: the agent
   starts the app, which exits without a window.
5. **`reset --device`, then open the app from `/Applications/Utilities`
   without a kickstart.** Expected: the XPC connection starts the daemon and the
   run. This confirms Option A doesn't need a kickstart.
6. **Close the user-mode window during a run.** Note whether the process
   stays alive without a window. If it does, a second `open -a` only activates
   it and shows nothing, which matters if `--show` is run twice.

If step 1 shows the window, a late install needs neither option. Option A then
remains useful for deliberate re-runs, and Option B only for re-runs that an
administrator starts without `--show`, such as a remote kickstart.

## Recommendation

Build Option A first: it's small, administrator-initiated, and adds no
configuration surface. Defer Option B until the test-Mac results show a case
that the agent and `--show` don't cover.
