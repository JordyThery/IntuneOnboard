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
URL, hash, exclusion list and console user itself.

## Status

Each step's status is evaluated from the system at every launch, so a change
the user reverts makes the step incomplete again.

| Step | Complete when |
|---|---|
| `message` | It has been viewed. |
| `wallpaper` | The current wallpaper is one of the configured sources. |
| `dock` | It has been applied or skipped. |
| `defaultApps` | Every target is set to one of its candidates, or the user kept the current handler. |
| `open` | `manual`: the user opened it. `validatePath`: the path exists. |
| `demoteUser` | It has demoted the user, the user was already a standard user, or is excluded. Without such a result, the user is not in the admin group. |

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

**`dock`.** Waits up to `waitForItemsTimeout` for listed apps to be installed,
showing the apps it waits for and the time left. **Don't Wait**, or Continue,
ends the wait: the Dock is set up with the apps that are installed. Continue
on the Dock's card then moves on. While a step runs, the other steps say
which step they are waiting for; while the Dock waits, they offer **Don't
Wait** too. Don't Wait or Continue there ends the wait and keeps that step
open, and an automatic demotion then starts once the Dock is set up.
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
`dseditgroup -o edit -d <user> -t user admin`. Place this step last. In
`automatic` mode it runs when the step opens, also when the user arrives
there with Continue: no further click is needed. Use `interactive` mode for a
button. After a failure it shows **Try again**, and it runs by itself again
at the next launch. If the background service does not answer, the app asks
it again: an account that is no longer an administrator counts as demoted.
Whenever the account is no longer an administrator, the step counts as done,
also after a failure. A demotion runs once: once it has demoted the user, or
the guide has found a standard user (stored as not needed as soon as it is
measured, before the step opens), it stays done for that user, also after a
relaunch and when the user becomes an administrator again, for example with
Privileges. Only `reset --user` makes it run again. In
`interactive` mode the user starts it with a button. A demoted account loses
Remote Login (SSH) when Remote Login is limited to administrators.
