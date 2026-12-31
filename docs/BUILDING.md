# Build Trackside

You need macOS 26 and Xcode 26 or later.

```sh
git clone https://github.com/ChrisCarde/trackside.git
cd trackside
scripts/build-app.sh            # makes build/Trackside.app
scripts/build-app.sh --install  # also copies it to /Applications
```

An app you build yourself has no updater, so nothing replaces your build.

## Develop

```sh
swift test
TRACKSIDE_DEMO=tour swift run Trackside
```

`Sources/RunnerCore` holds the logic, and `Sources/Trackside` the interface.

**Without `TRACKSIDE_DEMO`, the app controls the real GitLab Runner on your Mac.** Demo mode plays invented jobs and never touches the real runner, Docker, GitLab or your settings. The scenes are `tour`, `off`, `idle`, `running`, `busy` (20 jobs), `passed`, `failed`, `finishing`, `docker`, `dockerslow`, `sleep`, `problem`, `quit`, `settings`, `setup` and `alwayson` (GitLab Runner already starts at login).

| Variable | |
|---|---|
| `TRACKSIDE_DEMO_REDUCE_MOTION=1` | Shows a demo as with Reduce Motion |
| `TRACKSIDE_CONFIG` | Uses another `config.toml` |
| `TRACKSIDE_SERVICE` | Controls the launchd service with this plist instead of GitLab Runner |
| `TRACKSIDE_DOCKER_SOCKET` | Uses another Docker socket; a dead one shows what happens when Docker is down |
| `TRACKSIDE_SIMULATE_SLEEP=1` | Behaves as if the Mac wanted to sleep |
