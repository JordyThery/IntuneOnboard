# Onboarding behavior

How each onboarding step is evaluated and applied. Keys are in
[`Configuration.md`](Configuration.md).

## Where steps run

Onboarding runs in the app as the signed-in user. Two operations require root
and are performed by the daemon over XPC:

| Operation | Runs in |
|---|---|
| Downloading a wallpaper to `/Library/Application Support/IntuneOnboard/wallpaper` | Daemon |
| Removing the user from the admin group | Daemon |
| desktoppr, dockutil, utiluti, opening apps and URLs | App |

The app sends only an item id (and a source index); the daemon looks up the
URL, hash and exclusion list itself. It takes the user from the XPC
connection: the user whose guide asked.

## Status

At every launch, `wallpaper`, `defaultApps` and `open` with `validatePath`
are measured on the Mac again, so a change the user reverts makes the step
incomplete again. `message`, `dock` and a `manual` `open` step stay done once
done. `demoteUser` runs once per user ([details](Configuration.md#demoteuser)).

| Step | Complete when |
|---|---|
| `message` | It has been viewed. |
| `wallpaper` | The current wallpaper is one of the configured sources. |
| `dock` | It has been applied or skipped. |
| `defaultApps` | Every target is set to one of its candidates, or the user kept the current handler. |
| `open` | `manual`: the user opened it. `validatePath`: the path exists. |
| `demoteUser` | It has demoted the user, the user was already a standard user, or is excluded. Otherwise, the user is not in the admin group. |

A step that is already complete without having run is recorded as skipped.
The user's completion marker is written once the user has gone through every
step, and every required step has succeeded or was already complete. A step
is gone through when it is done, kept as it is, not needed, or skipped: the
user moved on to another step without finishing it. A required step cannot
be skipped. Until the marker is written, the guide opens again at the next
login, and finished steps do not run again. A step that was running when the
app quit is offered again.

**Continue.** On a finished step, Continue moves to the next step that is not
done and not skipped. On an unfinished optional step, it skips the step and
moves on. On an unfinished required step, it stays and says that the step is
required. Continue never starts a step. Once the marker is written, Continue
becomes Done, which closes the window; skipped steps can still be opened until
then.

## Actions

**`wallpaper`.** A local source that does not exist is skipped. A URL source
is downloaded by the daemon, verified against `sha256` if set, and stored
root-owned with mode 0644; a failed download fails the step. The file is then
applied with desktoppr.

**`dock`.** Waits up to `waitForItemsTimeout` for listed apps to be installed.
It shows the apps it waits for and the time left. **Don't Wait**, or
Continue, ends the wait, and the Dock is set up with the apps that are
installed. On the Dock's card, Continue also moves on to the next step.

While a step runs, the other unfinished steps say which step they wait for.
While the Dock waits, they also offer **Don't Wait**. Pressing Don't Wait or
Continue on one of them ends the Dock's wait, and the user stays on that
step. An automatic demotion opened this way starts once the Dock is set up.
A step that is already done shows neither.

`replace` removes all items first. Each item is added with dockutil; items not
on the Mac, or already in the Dock, are skipped. The Dock restarts once, at
the end. The step fails if any add fails, but all items are attempted.

**`defaultApps`.** Targets whose candidates are all missing are skipped. Each
remaining target is set with `utiluti url set <scheme> <bundle-id>` (the
browser uses `http`) or `utiluti type set <uti> <bundle-id>`. If the user
declines macOS's confirmation, the step can be retried.

**`open`.** Launches the target as the user. With `windowPosition: focus`, the
launched app is shown above the backdrop.

**`demoteUser`.** Run by the daemon. Excluded accounts and accounts that are
not admins are skipped; otherwise the user is removed with
`dseditgroup -o edit -d <user> -t user admin`. Place this step last. It starts
as set by `mode`. After a failure it shows **Try again**, and it runs by
itself again at the next launch. If the background service does not answer,
the app checks again: an account that is no longer an administrator counts as
demoted. A standard user is stored as not needed as soon as the guide
measures it, before the step opens. When the step stays done:
[`demoteUser`](Configuration.md#demoteuser).
