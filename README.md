<p align="center">
  <img src="Docs/icon.png" width="128" alt="Intune Onboard app icon">
</p>

# Intune Onboard

*Profile-driven enrollment for Macs managed by Microsoft Intune.*

[![Latest release](https://img.shields.io/github/v/release/JordyThery/IntuneOnboard?label=release)](https://github.com/JordyThery/IntuneOnboard/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/JordyThery/IntuneOnboard/total)](https://github.com/JordyThery/IntuneOnboard/releases)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

A SwiftUI app and a root daemon, configured by a single configuration profile.

| Stage | When | Runs as | Does |
|---|---|---|---|
| **Provisioning** | During Setup Assistant | root (`onboardd`) | Installomator labels, scripts, waits, device naming |
| **Onboarding** | At first login | the signed-in user | Wallpaper, Dock, default apps, open-and-sign-in steps, admin demotion |

The profile has a `provisioning` and an `onboarding` dictionary; either may be
omitted.

[![Intune Onboard: provisioning during Setup Assistant](Docs/media/intune-onboard-demo.jpg)](Docs/media/intune-onboard-demo.mp4)

[Watch a full enrollment](Docs/media/intune-onboard-demo.mp4) (2 min): Automated Device Enrollment, provisioning, Platform SSO registration and onboarding.

## Requirements

- macOS 15 or later, on Apple silicon or Intel.
- Automated Device Enrollment for the provisioning window over Setup
  Assistant. Without it, provisioning runs in the background without a
  window; with `requireADE` set, neither stage runs.
- Settings delivered as a device-assigned **Custom** configuration profile.

## Installation

Download `IntuneOnboard-<version>.pkg` (for 1.4.1:
`IntuneOnboard-1.4.1-G2.pkg`) from the
[latest release](https://github.com/JordyThery/IntuneOnboard/releases/latest)
and deploy it in Intune as a **required** line-of-business app, after the
settings profile. [`Docs/GettingStarted.md`](Docs/GettingStarted.md) walks
through it; [`Docs/Operations.md`](Docs/Operations.md) lists the installed
files and where state and logs are kept.

## Documentation

| Document | Contents |
|---|---|
| [`Docs/GettingStarted.md`](Docs/GettingStarted.md) | First deployment, step by step |
| [`Docs/Configuration.md`](Docs/Configuration.md) | Every profile key |
| [`Docs/Operations.md`](Docs/Operations.md) | What to deploy, status reporting, troubleshooting |
| [`Docs/Onboarding-Behavior.md`](Docs/Onboarding-Behavior.md) | How each onboarding step is evaluated and applied |
| [`Docs/SetupAssistant-Findings.md`](Docs/SetupAssistant-Findings.md) | Implementation notes: how the provisioning window works over Setup Assistant |
| [`Docs/TestRunbook.md`](Docs/TestRunbook.md) | Building, signing and testing a release on hardware |
| [`Deploy/`](Deploy/) | Example profiles, background-items profile, Intune custom attribute |
| [`ROADMAP.md`](ROADMAP.md) | What's planned next |

## Trying it

Both stages run without a profile or daemon, against an in-memory Mac. The
provisioning demo loads its icons from `upload.wikimedia.org`:

```sh
open -a "Intune Onboard.app" --args --demo provisioning
open -a "Intune Onboard.app" --args --demo onboarding
```

## Network use

Intune Onboard contacts only:

- the download hosts of the apps your Installomator labels install (the
  example's Rosetta 2 script uses Apple's software update service);
- the `logo`, icon, wallpaper and `onboarding.background` URLs in your
  profile (the starter profile loads two icons from `upload.wikimedia.org`);
- the hosts in `network.requiredURLs` and `network.warnURLs`;
- whatever your own script items download.

The `help` URL is only shown as a QR code; the app doesn't open it. It sends
no analytics and has no server of its own.

## Building

Open `IntuneOnboard.xcodeproj` and build the `IntuneOnboard` scheme, or run
`Scripts/build-pkg.sh` for an installer package. Set `TEAM_ID`,
`DEVELOPER_ID_APP`, `DEVELOPER_ID_INSTALLER` and `NOTARY_PROFILE` for a signed,
notarized build. See [`Docs/TestRunbook.md`](Docs/TestRunbook.md).

| Path | Contents |
|---|---|
| `IntuneOnboard/` | App target |
| `onboardd/` | Root daemon, embedded in the app bundle |
| `Packages/OnboardCore/` | `OnboardCore` (logic), `OnboardCLI` (`onboardd` subcommands), `OnboardUI` (views) |
| `LaunchServices/` | LaunchDaemon and LaunchAgent |
| `Scripts/` | Packaging, uninstall and vendoring scripts |
| `Vendor/` | Bundled tools, pinned by checksum |

## Status

1.4.1 is the current release. It has run in production; pilot it on a few Macs
before deploying fleet-wide. Changes are listed in
[`CHANGELOG.md`](CHANGELOG.md).

Known limitations:

- Not yet verified on hardware: expiry of the ten-minute configuration wait,
  fast user switching while the provisioning window is shown, a restart sent
  from Intune while the window is over Setup Assistant, and onboarding-only
  profiles.
- `validate-config` validates the settings `.plist`, not a whole
  `.mobileconfig`. Given a `.mobileconfig`, it warns that nothing is
  configured and that the inner payload has to be extracted first.

Profile scripts run as root. Configuration is read only from managed
preferences, and the app and daemon verify each other's code signature. The
code has had no external security review.

Issues and pull requests are welcome. For enrollment problems, attach the
export from the log panel (⌘L).

## Credits

Inspired by **Jamf Setup Manager** and **Jamf Setup Checklist**. Intune Onboard
is an independent implementation and shares no code with either.

Bundled, unmodified, under the Apache License 2.0:

| Tool | Upstream | Version | Used for |
|---|---|---|---|
| Installomator | [Installomator/Installomator](https://github.com/Installomator/Installomator) | `fb2b233` | App installation |
| dockutil | [kcrawford/dockutil](https://github.com/kcrawford/dockutil) | 3.1.3 | Dock |
| desktoppr | [scriptingosx/desktoppr](https://github.com/scriptingosx/desktoppr) | v0.5 | Wallpaper |
| utiluti | [scriptingosx/utiluti](https://github.com/scriptingosx/utiluti) | v1.5 | Default apps |

`onboardd` is built with
[swift-argument-parser](https://github.com/apple/swift-argument-parser)
(Apache License 2.0 with Runtime Library Exception).

Swedish and `existingMacs` were contributed by
[@peterwreiber](https://github.com/peterwreiber).

## Support

If Intune Onboard saves you time, you can [buy me a coffee](https://buymeacoffee.com/jordythery). ☕️

## Disclaimer

This tool is provided as-is, without warranty of any kind. Use it at your own risk. This is a personal project. It is not affiliated with or endorsed by my employer or Microsoft. Issues and pull requests are appreciated. Support is best-effort.

## License

[MIT](LICENSE). Bundled tools keep their own licenses.
