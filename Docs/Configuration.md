# Configuration reference

Preference domain `be.jordythery.intuneonboard`, read only from
`/Library/Managed Preferences/be.jordythery.intuneonboard.plist`. Deliver it as
a device-assigned Custom configuration profile. User-level preferences are
ignored because the configuration can run scripts as root.

Validate a file with `onboardd validate-config --path <plist>` (see
[Validating](#validating)). An unknown key makes the profile invalid.
`onboardd` isn't on the `PATH`; commands on this page use `$ONBOARDD`, set as
in [Validating](#validating).

Examples on this page are fragments of the settings dictionary.
`Deploy/be.jordythery.intuneonboard.example.plist` is a complete profile with
every key.

## Value types

| Type | Forms |
|---|---|
| localized string | A string, or a dictionary of language code → string. Resolved as exact tag → shorter tag (`nl-BE` → `nl`) → another region of the same language, if the script matches or either has none (`sv` → `sv-SE`, but `zh-Hant` never gets `zh-Hans`) → `en` → first key. Tags are case-insensitive and `sv_SE` equals `sv-SE`. |
| icon | `symbol:<SF Symbol>`, `name:<asset>`, an absolute path to an image or `.app`, `bundleid:<id>`, or an `https` URL. Unresolvable icons show a placeholder. |
| URL | `https` only. Exception: `open` `target` and `launchOnCompletion` accept any URL scheme, such as `x-apple.systempreferences:`. |

```xml
<key>title</key>
<dict>
	<key>en</key>
	<string>Setting up your Mac</string>
	<key>nl</key>
	<string>Je Mac wordt ingesteld</string>
	<key>fr</key>
	<string>Configuration de votre Mac</string>
	<key>sv</key>
	<string>Din Mac ställs in</string>
	<key>de</key>
	<string>Dein Mac wird eingerichtet</string>
	<key>es</key>
	<string>Configurando tu Mac</string>
	<key>it</key>
	<string>Configurazione del Mac in corso</string>
</dict>
```

The app's own text is English, Dutch, French, German, Swedish, Spanish or
Italian, following the Mac's language. Include an `en` entry in every localized dictionary.

## Top level

| Key | Type | Default | Notes |
|---|---|---|---|
| `schemaVersion` | int | `1` | Other versions are rejected. |
| `dryRun` | bool | `false` | Renders both stages without changing the Mac or writing completion markers. A **DRY RUN** badge is shown. |
| `requireADE` | bool | `false` | If the Mac was not enrolled through ADE, neither stage runs and nothing is shown (exit 12). |
| `existingMacs` | dict | — | Skip Macs set up before the rollout. [Below](#existingmacs). |
| `organization` | dict | — | `name` is required inside it. [Below](#organization). |
| `network` | dict | — | [Below](#network). |
| `installomator` | dict | — | [Below](#installomator). |
| `provisioning` | dict | — | [Below](#provisioning). |
| `onboarding` | dict | — | [Below](#onboarding). |
| `logging` | dict | — | `maxFileSizeMB` (int, `10`, 1–1024), `keepArchives` (int, `3`, 0–100). See [number ranges](#number-ranges). |

## `existingMacs`

For rolling out to a fleet that is already in use. A Mac whose Setup
Assistant finished at least `setupOlderThanHours` before the daemon's first
run is marked complete: neither provisioning nor onboarding runs, and nothing
is shown to any user on it. New Macs get the full flow. The rule is ignored
while `dryRun` is set.

| Key | Type | Default | Notes |
|---|---|---|---|
| `skip` | bool | `false` | Turns the rule on. |
| `setupOlderThanHours` | int | `24` | 1–8760. Setup time is the modification date of `/var/db/.AppleSetupDone`. |

The decision is taken once, before the first run, and stored in
`device.json` (`skippedAsExisting`), so a new Mac never turns into an
existing one later. Turning the rule off afterwards does not undo it. To run
a skipped Mac anyway, run `sudo "$ONBOARDD" reset --device --user <name>`.
A reset Mac always runs provisioning again, with `skip` on or off, and is
never classified as existing afterwards.

Deploy the profile before or together with the package. Without it, an
existing Mac that installs the package waits for the profile like any other
Mac, and shows that it is waiting.

```xml
<key>existingMacs</key>
<dict>
	<key>skip</key>
	<true/>
	<key>setupOlderThanHours</key>
	<integer>24</integer>
</dict>
```

## `organization`

| Key | Type | Default | Notes |
|---|---|---|---|
| `name` | string | required | Shown when there is no `logo`. |
| `logo` | icon | — | Window header. |
| `accentColor` | string | system blue | `#RRGGBB`. |
| `supportText` | localized | — | Shown when a provisioning item fails. |
| `supportURL` | URL | — | Shown as plain text under `supportText` when a provisioning item fails, without `https://`. It can be selected but is never opened, so no browser starts over Setup Assistant. |
| `help` | dict | — | Adds a help button. Keys: `title` (localized), `message` (localized, Markdown), `url` (URL, shown as a QR code). |

```xml
<key>organization</key>
<dict>
	<key>name</key>
	<string>Contoso</string>
	<key>accentColor</key>
	<string>#0F6CBD</string>
	<key>logo</key>
	<string>https://example.com/logo.png</string>
	<key>help</key>
	<dict>
		<key>message</key>
		<string>Scan this code to reach the **IT service desk**.</string>
		<key>url</key>
		<string>https://example.com/support</string>
	</dict>
</dict>
```

Provisioning runs before other content reaches the Mac, so a local `logo` path
is usually empty at that point. Use an `https` URL that returns the image
without authentication (`curl -sSI <url>` should report `200` and an image
content type). For item icons, `bundleid:` resolves as soon as the app is
installed.

## `network`

| Key | Type | Default | Notes |
|---|---|---|---|
| `requiredURLs` | [URL] | `[]` | Provisioning stops if any is unreachable (exit 13). |
| `warnURLs` | [URL] | `[]` | Logged only. |
| `timeoutSeconds` | int | `30` | Per URL. 1–300. |

## `installomator`

| Key | Type | Default |
|---|---|---|
| `defaultOptions` | [string] | `NOTIFY=silent`, `BLOCKING_PROCESS_ACTION=ignore`, `INSTALL=force`, `IGNORE_APP_STORE_APPS=yes`, `LOGGING=REQ` |

Options apply to every `installomator` item. Each must match
`^[A-Z_]+=[A-Za-z0-9_.,:/@-]*$`. A value containing spaces must be quoted:
`LOGO="/Library/Application Support/logo.png"`; quoted values may not contain
`"`, `` ` ``, `$` or `\`. `DEBUG` is not accepted; `DEBUG=0` is always
appended.

## `provisioning`

| Key | Type | Default | Notes |
|---|---|---|---|
| `title`, `message` | localized | — | |
| `showDeviceInfo` | bool | `true` | Shows device details in the window. |
| `allowContinueOnError` | bool | `false` | See [Failures](#failures). |
| `deviceNameTemplate` | string | — | See [Device name](#device-name). |
| `items` | array | `[]` | [Provisioning items](#provisioning-items). |

### Failures

- Items run in order; a failure does not stop the remaining items.
- A failed **required** item withholds the completion marker.
- A failed item is tried at most three times in total: the first attempt and
  two automatic retries.
- After that, it is retried only when a user presses **Retry failed items**.
  This starts a new round of three.
- Preflight has the same limit. Preflight failures less than 30 seconds apart
  count as one, so a network that is still coming up does not use up the
  attempts.
- After a preflight failure, **Retry failed items** runs preflight and the
  device name again before the items. If that preflight fails, the result is
  shown at once and nothing is retried automatically; press the button again
  to try again.
- **Retry failed items** is not offered when `requireADE` excludes the Mac.
  While a round runs, the button is disabled and shows which attempt is
  running.
- When preflight cannot reach a `requiredURLs` address, the window names the
  address's host, over Setup Assistant and at login.
- During Setup Assistant the window shows the failure (with `supportText`
  when an item failed), and never keeps Setup Assistant from going on:
  - With `allowContinueOnError`, it closes after five seconds when items
    failed. A preflight failure is not covered by the key.
  - Otherwise, and always after a preflight failure, it shows **Retry failed
    items** and **Continue anyway** once the automatic retries are used up.
    **Continue anyway** closes the window so Setup Assistant can create the
    user account. The completion
    marker stays withheld, and `onboard.log` records the failed item ids.
  - With `dryRun` it always closes five seconds after the run, whatever the
    result. A dry run whose preflight failed is not retried until a user
    logs in.
  - Once the window has closed, it is not shown again during Setup
    Assistant.
  - If setup makes no progress for longer than the running item's
    `timeout` plus two minutes (twelve minutes before the first item), the
    window says that setup is taking longer than expected and offers
    **Continue anyway**.
- At the next login the failure is shown before onboarding, with **Retry
  failed items** and **Continue anyway**. **Continue anyway** requires
  `allowContinueOnError` unless onboarding is configured. Dismissing the
  window is remembered until a later run fails.

### Device name

Sets `ComputerName` to the rendered template, and `LocalHostName` and
`HostName` to a sanitized form (ASCII letters, digits and hyphens, at most 63
characters). Applied before the items run.

| Token | Value |
|---|---|
| `%serial%` | Serial number |
| `%udid%` | Hardware UUID |
| `%model%` | Model family, e.g. `MacBook Air` |
| `%model-short%` | First word of the model |

Modifiers: `%serial:6%` first six characters, `%serial:-6%` last six,
`%serial:=6%` middle six. `%%` is a literal `%`. Unknown tokens are
configuration errors. If a token has no value on the Mac, the name is left
unchanged.

```xml
<key>deviceNameTemplate</key>
<string>CONTOSO-%serial:-6%</string>
```

## `onboarding`

| Key | Type | Default | Notes |
|---|---|---|---|
| `title`, `message` | localized | — | |
| `launchOnCompletion` | string | — | App path, `bundleid:` or URL, opened when the user presses Done. |
| `hideOtherApps` | bool | `true` | Hides other apps once, at launch. |
| `allowQuit` | bool | `true` | `false` disables quitting, closing and minimizing until all steps are done. Logging out, restarting and shutting down still go through; the guide opens again at the next login. |
| `windowPosition` | string | `center` | `center` or `focus`. `focus` covers every screen behind the window. |
| `background` | icon | current wallpaper | Backdrop for `focus`. |
| `blur` | bool | `false` | Blurs the `focus` backdrop. |
| `items` | array | `[]` | [Onboarding items](#onboarding-items). |

With `focus`, the backdrop is lifted while an `open` step is in progress and
removed when all steps are done. Preview with
`--demo onboarding --focus [blur]`. ⌃⌥⌘Q always quits.

## Item keys

| Key | Type | Default | Notes |
|---|---|---|---|
| `id` | string | required | `[A-Za-z0-9._-]{1,64}`, unique per stage. Keep it stable; state is stored by id. |
| `kind` | string | required | |
| `title`, `subtitle` | localized | per kind | |
| `icon` | icon | per kind | |
| `required` | bool | `true` | A failure withholds the completion marker. Onboarding: the step cannot be skipped. |
| `enabled` | bool | `true` | Disabled items are skipped. |
| `timeout` | int | per kind | Seconds, 1–86400. Used by provisioning items; accepted on onboarding items but has no effect there. |
| `validatePath` | string | — | Provisioning: must exist after the item succeeds, or the item fails. Onboarding: used only by `open` with `completion: validatePath`, and required there. |

Onboarding items also accept `mode` and `buttonTitle` (localized). `mode` is
`automatic` (default) or `interactive`, and only `demoteUser` uses it: see
[`demoteUser`](#demoteuser). Other kinds accept it without effect.

Without a `title`, `subtitle` or `icon`, an item shows the kind's built-in
one, in the user's language. The `id` is never shown.

| Kind | Built-in title | Built-in icon |
|---|---|---|
| `message` | Information | `info.circle` |
| `wallpaper` | Wallpaper | `photo` |
| `dock` | Dock | `dock.rectangle` |
| `defaultApps` | Default apps | `checkmark.rectangle.stack` |
| `demoteUser` | Standard account | `person.crop.circle.badge.checkmark` |
| `open` | Open *app name* or Open *website host*; Open app when the app is not installed yet | the app's icon, `globe` for a website, or `arrow.up.forward.app` for another link |
| `installomator` | App installation | `app.dashed` |
| `script` | Configuration | `gearshape` |
| `wait` | Getting ready | `hourglass` |
| `awaitPath` | Checking your Mac | `magnifyingglass` |

Onboarding kinds other than `message` also have a built-in subtitle, such as
"Add the recommended apps to your Dock." Provisioning items have none.

An item ends as **success**, **skipped** (not applicable, or already in the
desired state) or **failed**. The provisioning completion marker is written
when every required item succeeded or was skipped. The onboarding marker also
waits until the user has gone through every step; see
[Onboarding behavior](Onboarding-Behavior.md#status).

## Provisioning items

### `installomator`

Timeout 1800.

| Key | Type | Notes |
|---|---|---|
| `label` | string | Required. Letters, digits, `_` and `-` only, like every Installomator label. |
| `options` | [string] | Added after `defaultOptions`; same rules. |

### `script`

Timeout 1800.

| Key | Type | Default | Notes |
|---|---|---|---|
| `script` or `path` | string | one required | `path` must exist, be owned by root and not be writable by group or others. The daemon checks this before provisioning, and so does `validate-config`; otherwise the profile is invalid for them. The app doesn't check the file at login, so onboarding still runs when the file has been removed since or is in a folder only root can read. It must be a regular file, and every folder above it must be owned by root and not writable by group or others; otherwise only this item fails when it would run, and the profile loads with a warning for the folder. |
| `interpreter` | string | `/bin/zsh` | `/bin/zsh` or `/bin/bash`. |
| `arguments` | [string] | `[]` | |
| `successExitCodes` | [int] | `[0]` | |
| `statusFromOutput` | bool | `true` | Output lines starting with `status:` update the item's status text. |

Scripts run as root with a minimal environment, from a copy in a root-only
temporary directory; `$0` is that copy's path.

Script output goes to `onboard.log`, which every user on the Mac can read.
Don't print secrets.

### `wait`

| Key | Type | Notes |
|---|---|---|
| `seconds` | int | Required, at least 1; at most 3600. Also the timeout. |
| `message` | localized | |

### `awaitPath`

Timeout 300.

| Key | Type | Default |
|---|---|---|
| `path` | string | required |
| `condition` | string | `exists` or `absent`; default `exists` |

## Onboarding items

A single value asks the user to confirm; an array lets the user choose.

### `message`

Informational. Completes when viewed.

### `wallpaper`

| Key | Type | Default | Notes |
|---|---|---|---|
| `source` | path or URL, or an array | required | URLs are downloaded to `/Library/Application Support/IntuneOnboard/wallpaper/`. The file name is an 8-character hash of the URL, `-`, and the URL's file name, in which characters other than letters, digits, `.`, `_` and `-` become `_`. |
| `sha256` | string | — | Verified after download. Only with a single source. |
| `allowKeepExisting` | bool | `false` | Offers keeping the current wallpaper. |

A local `source` that does not exist is skipped.

### `dock`

| Key | Type | Default | Notes |
|---|---|---|---|
| `dockStrategy` | `keep`, `add` or `replace`, or an array | `add` | An array shows the options with a preview. |
| `items` | [string] | `[]` | Paths or `bundleid:`. Missing apps are skipped. |
| `waitForItemsTimeout` | int | `0` | Seconds to wait for listed apps to be installed, 0–3600. |
| `restartDock` | bool | `true` | |

### `defaultApps`

| Key | Type | Default | Notes |
|---|---|---|---|
| `browser` | string or array | — | Bundle id(s). |
| `urlSchemes` | dict | — | Scheme → bundle id(s), e.g. `mailto`. |
| `types` | dict | — | UTI → bundle id(s). |
| `allowKeepExisting` | bool | `false` | Offers the current handler as a choice. |
| `explanation` | localized | — | Shown before macOS asks the user to confirm the change. |

At least one of `browser`, `urlSchemes` or `types` is required. Targets
already set to a listed app, and targets whose apps are not installed, are
skipped.

### `open`

| Key | Type | Default | Notes |
|---|---|---|---|
| `target` | string | required | App path, `bundleid:` or URL. |
| `completion` | string | `manual` | `manual` (the user confirms) or `validatePath` (done once the item's `validatePath` exists; `validatePath` is then required). |

### `demoteUser`

Removes the user whose guide runs the step from the admin group. With fast
user switching that is the guide's own user, not whoever is at the screen.
Root and system accounts are never demoted.

| Key | Type | Default | Notes |
|---|---|---|---|
| `exclude` | [string] | `[]` | Accounts never demoted. |
| `mode` | string | `automatic` | `automatic` runs when the step opens, also when the user arrives with Continue. `interactive` shows a button. |

A demoted account loses Remote Login (SSH) when Remote Login is limited to
administrators. How the step runs: [Onboarding
behavior](Onboarding-Behavior.md#actions).

A demotion runs once per user. When it has demoted the user, or the guide
finds that the user is already a standard user, the step is done for that
user: it stays done after a relaunch and never starts by itself again, also
when the user becomes an administrator later. With Privileges, for example,
a user who is demoted by the guide can still get temporary administrator
rights while the guide is open. A failed demotion is tried again. To run the
step again, use `onboardd reset --user <name>`.

## Number ranges

Numbers are kept within these limits. A value outside them is set to the
nearest limit, and `onboard.log` and `onboardd validate-config` show a
warning that names the key, the value and the limit used, for example
`network.timeoutSeconds is 0; using the minimum 1 (allowed 1–300)`. The
profile still loads. A negative number, or a value that is not a number, is
a profile error.

| Key | Range |
|---|---|
| `network.timeoutSeconds` | 1–300 |
| `logging.maxFileSizeMB` | 1–1024 |
| `logging.keepArchives` | 0–100 |
| `timeout` (items) | 1–86400 |
| `wait` `seconds` | 1–3600 (0 is a profile error) |
| `dock` `waitForItemsTimeout` | 0–3600 |
| `existingMacs.setupOlderThanHours` | 1–8760 (outside it: a profile error) |

## Exit codes

Exit codes of the provisioning run. `validate-config` exits `0` when the file
loads, also with warnings, and `1` when it doesn't.

| Code | Meaning |
|---|---|
| `0` | Completed |
| `10` | Not running as root |
| `12` | Not ADE-enrolled while `requireADE` is set |
| `13` | A required URL is unreachable |
| `30` | Completed with errors, no configuration within ten minutes, or an unreadable `device.json` |

## Validating

`validate-config --path` only reads a root-owned file that is not group- or
world-writable:

```sh
ONBOARDD="/Applications/Utilities/Intune Onboard.app/Contents/MacOS/onboardd"
sudo install -o root -g wheel -m 644 my-settings.plist /var/root/check.plist
sudo "$ONBOARDD" validate-config --path /var/root/check.plist
```

Use root's own folder, `/var/root`, rather than `/tmp`: in `/tmp`, another
account on the Mac could have placed a link at that name first.

Validate the settings `.plist`, not a whole `.mobileconfig`. To check a
`.mobileconfig`, extract its `be.jordythery.intuneonboard` payload first
(`PayloadContent.0` when it is the first payload):

```sh
plutil -extract PayloadContent.0 xml1 -o my-settings.plist my-profile.mobileconfig
```

A file with no provisioning and no onboarding items loads, but prints
`warning: nothing is configured`; a whole `.mobileconfig` adds a warning to
extract the payload. Both are warnings: the file loads
([exit codes](#exit-codes)). For upload, the file must not start with a BOM
or whitespace, and XML comments must not contain `--`.
