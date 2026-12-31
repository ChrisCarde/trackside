# Install Trackside

You need a Mac with Apple silicon and macOS 26 or later.

1. Download **Trackside.dmg** from the [latest release](https://github.com/ChrisCarde/trackside/releases/latest).
2. Open it and drag Trackside to Applications.
3. Open Trackside.

The first time, it checks what's there and helps with what's missing:

| | |
|---|---|
| **GitLab Runner** | Trackside can install it with [Homebrew](https://brew.sh). |
| **A GitLab server** | You [create a runner](https://docs.gitlab.com/runner/register/) in GitLab and connect it with one command in Terminal. |
| **The local job list** | Shows Trackside which jobs are running. One click turns it on. |
| **`glab`** (optional) | Supplies job names and results. Without it, jobs appear as "Job 123". |

## If you already use GitLab Runner

Trackside works with GitLab Runner from Homebrew or from GitLab's own download, and keeps your settings. If it starts at login today, Trackside asks what you prefer:

- **Only while Trackside is open:** quitting Trackside turns GitLab Runner off, once its jobs are done.
- **Keep it always on:** GitLab Runner carries on without Trackside, as before.

You can change this later in Settings, under App.

## Update

Trackside offers new versions by itself if you allow it, or choose **Trackside > Check for Updates…**. If jobs are running, they can finish first.

## Uninstall

1. If GitLab Runner should keep working without Trackside, set **Run GitLab Runner** to **Always on** in Settings, under App.
2. Quit Trackside and move it to the Trash.
3. To remove its data as well:

   ```sh
   rm -rf ~/Library/Application\ Support/Trackside ~/Library/Caches/com.carde.trackside
   defaults delete com.carde.trackside
   rm -f ~/.gitlab-runner/config.toml.bak-trackside
   ```

GitLab Runner and its `config.toml` stay.
