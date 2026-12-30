# Runner

A small Mac app that shows what GitLab Runner is doing on this computer, and turns it on and off.

- **Window:** a running track that shows what is happening now. Each job is a runner, and the busier its CPU, the faster it runs. Below the track, each job has its CPU, memory, elapsed time and, if the app has seen it pass before, roughly how long is left. Click a job to open it in GitLab.
- **Results:** a job that passes crosses the finish line with some confetti; one that fails trips. If several jobs ran together and all passed, there's more confetti.
- **History:** the button at the top right (⌘Y) lists the last 50 jobs the app saw finish, and counts the failures you haven't seen yet.
- **Dock icon:** shows the number of running jobs, or `!` if something needs attention. Its runner does laps while jobs run, except on battery. It turns grey when the runner is off. Right-click it to turn the runner on or off.
- **Turning off** takes no new jobs, finishes the current ones, then stops. "Stop Now" aborts them instead. The runner stays off, even after a restart, until you turn it on.
- **Docker guard:** jobs picked up while Docker is down fail at once. So while the runner is on, the app checks Docker every few seconds. If Docker stops answering, it holds the runner back from taking jobs, starts Docker Desktop, and lets the runner take jobs again once Docker is ready. The window shows "Waiting for Docker…" meanwhile.
- **Sleep guard:** while jobs run, the Mac doesn't idle-sleep (the display can still turn off). On power, closing the lid doesn't sleep it either. When the Mac wants to sleep, because the idle time has passed your sleep setting or the lid is closed without an external display, the runner finishes its jobs, takes no new ones, and lets the Mac sleep. It starts again when you're back. On battery, macOS sleeps when the lid closes unless an app such as Amphetamine prevents it, so:
- **With Amphetamine installed:** while jobs run, Runner asks Amphetamine to keep the Mac awake with the lid closed. If no Amphetamine session is running, Runner starts an open-ended one and ends it when the jobs finish. If you have a session running, Runner turns on its closed-display mode and turns it back off afterwards. Below 20% battery, Runner lets the Mac sleep instead. The first time, macOS asks whether Runner may control Amphetamine.
- **Without Amphetamine:** the window warns you while jobs run that closing the lid will pause them.
- **Settings:** open at login, an optional menu bar icon, and optional sounds.

With Reduce Motion on, the runners stand still and there is no confetti. The track stops moving whenever the window can't be seen, so it doesn't take time from your jobs.

## Install

```sh
scripts/build-app.sh --install
```

This builds the app and copies it to `/Applications`. It needs Xcode.

## Requirements

- macOS 26 or later.
- GitLab Runner installed with Homebrew and started with `brew services start gitlab-runner`.
- `glab`, logged in to your GitLab server. It supplies job names and results; without it, jobs appear as "Job 123".
- The runner's local job list, turned on by this line at the top of `~/.gitlab-runner/config.toml`, followed by a runner restart:

  ```toml
  listen_address = "127.0.0.1:9252"
  ```

  Without it, the app finds Docker jobs through their containers, but can't see shell jobs.

GitLab requests go through `glab`, which holds the login. The app skips the tokens in `config.toml` and never stores them.

## Development

`swift test` runs the tests. `Sources/RunnerCore` holds the logic, and `Sources/RunnerApp` the interface.

`RUNNER_DEMO` plays invented jobs, and never touches the real runner, Docker, GitLab, your job history or your settings. Use it for any work on the interface:

```sh
RUNNER_DEMO=tour swift run RunnerApp
```

The scenes are `tour`, `off`, `idle`, `running`, `busy` (20 jobs), `passed`, `failed`, `finishing`, `docker`, `dockerslow`, `sleep` and `problem`. Add `RUNNER_DEMO_REDUCE_MOTION=1` to see them with Reduce Motion.

To try the app with the real runner, these environment variables help. The on/off switch controls the real runner.

- `RUNNER_CONFIG`: another `config.toml`.
- `RUNNER_DOCKER_SOCKET`: another Docker socket. Point it at a dead one to simulate Docker being down.
- `RUNNER_SIMULATE_SLEEP=1`: behave as if the Mac wanted to sleep.
