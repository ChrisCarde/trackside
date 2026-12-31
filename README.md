# Runner

A small Mac app that runs GitLab Runner on this computer, shows what it is doing, and changes its settings.

- **Window:** a running track that shows what is happening now. Each job is a runner, and the busier its CPU, the faster it runs. Below the track, each job has its CPU, memory, elapsed time and, if the app has seen it pass before, roughly how long is left. Click a job to open it in GitLab.
- **Results:** a job that passes crosses the finish line with some confetti; one that fails trips. If several jobs ran together and all passed, there's more confetti.
- **History:** the button at the top right (⌘Y) lists the last 50 jobs the app saw finish, and counts the failures you haven't seen yet.
- **Dock icon:** shows the number of running jobs, or `!` if something needs attention. Its runner does laps while jobs run, except on battery. It turns grey when the runner is off. Right-click it to turn the runner on or off.
- **Opening and quitting:** opening the app starts GitLab Runner, and quitting stops it. If jobs are running, you choose between finishing them first and aborting them. After a crash or Force Quit, a small helper lets the jobs finish, then stops GitLab Runner. GitLab Runner no longer starts by itself when you log in; turn on "Open at login" in Settings for that.
- **Turning off** takes no new jobs, finishes the current ones, then stops. "Stop Now" aborts them instead. The runner stays off until you turn it on or open the app again.
- **Docker guard:** jobs picked up while Docker is down fail at once. So while the runner is on, the app checks Docker every few seconds. If Docker stops answering, it holds the runner back from taking jobs, starts Docker Desktop, and lets the runner take jobs again once Docker is ready. The window shows "Waiting for Docker…" meanwhile.
- **Sleep guard:** while jobs run, the Mac doesn't idle-sleep (the display can still turn off). On power, closing the lid doesn't sleep it either. When the Mac wants to sleep, because the idle time has passed your sleep setting or the lid is closed without an external display, the runner finishes its jobs, takes no new ones, and lets the Mac sleep. It starts again when you're back. On battery, macOS sleeps when the lid closes unless an app such as Amphetamine prevents it, so:
- **With Amphetamine installed:** while jobs run, Runner asks Amphetamine to keep the Mac awake with the lid closed. If no Amphetamine session is running, Runner starts an open-ended one and ends it when the jobs finish. If you have a session running, Runner turns on its closed-display mode, turns it back off afterwards, and never ends the session. If your session has a time limit and would run out during a job, Runner extends it. Amphetamine can only do that by starting a new session, so Runner starts one of 30 minutes, as often as needed; the Mac may stay awake for up to 30 minutes after the last job. Below 20% battery, Runner lets the Mac sleep instead. The first time, macOS asks whether Runner may control Amphetamine.
- **Without Amphetamine:** the window warns you while jobs run that closing the lid will pause them.
- **Settings** (⌘, or the gear at the top right): see below.

With Reduce Motion on, the runners stand still and there is no confetti. The track stops moving whenever the window can't be seen, so it doesn't take time from your jobs.

## Settings

The starting grid shows a lane for each runner and a figure for each job it may run at once. Drag a gate to change the limit. Below it, "CPU" and "Memory" show what a full house of Docker jobs could use, compared with what Docker has.

| Tab | Settings |
|---|---|
| Each runner | Environment variables, largest job log, how many jobs to ask GitLab for at the same time |
| Docker runners, also | CPU and memory per job, default image, when to download images, privileged mode |
| App | Open at login, menu bar icon, sounds, how often to ask GitLab for jobs |

These change GitLab Runner's own `config.toml`. It picks up changes within seconds, without a restart; jobs that are already running keep their settings. ⌘Z undoes a change.

The app changes only the values you change, and keeps comments, tokens and everything else as they are. It has `gitlab-runner lint` check each change before saving it. Before the first change after you open Settings, it copies the file to `config.toml.bak-runner-app`. That copy also holds your runners' tokens.

## Install

```sh
scripts/build-app.sh --install
```

This builds the app and copies it to `/Applications`. It needs Xcode.

## Requirements

- macOS 26 or later.
- GitLab Runner installed with Homebrew and started once with `brew services start gitlab-runner`. From then on, the app starts and stops it.
- `glab`, logged in to your GitLab server. It supplies job names and results; without it, jobs appear as "Job 123".
- The runner's local job list, turned on by this line at the top of `~/.gitlab-runner/config.toml`, followed by a runner restart:

  ```toml
  listen_address = "127.0.0.1:9252"
  ```

  Without it, the app finds Docker jobs through their containers, but can't see shell jobs.

GitLab requests go through `glab`, which holds the login. The app never shows the tokens in `config.toml` or sends them anywhere. Environment variables that look like secrets stay hidden until you click the eye next to them.

## Development

`swift test` runs the tests. `Sources/RunnerCore` holds the logic, and `Sources/RunnerApp` the interface.

`RUNNER_DEMO` plays invented jobs, and never touches the real runner, Docker, GitLab, your job history or your settings. Use it for any work on the interface:

```sh
RUNNER_DEMO=tour swift run RunnerApp
```

The scenes are `tour`, `off`, `idle`, `running`, `busy` (20 jobs), `passed`, `failed`, `finishing`, `docker`, `dockerslow`, `sleep`, `problem`, `quit` and `settings`. Settings then changes an invented `config.toml` in the temporary folder. Add `RUNNER_DEMO_REDUCE_MOTION=1` to see them with Reduce Motion.

To try the app with the real runner, these environment variables help. Opening and quitting the app, and its on/off switch, control the real runner unless you set `RUNNER_SERVICE`.

- `RUNNER_CONFIG`: another `config.toml`.
- `RUNNER_SERVICE`: the plist of another launchd service to start and stop instead of GitLab Runner.
- `RUNNER_DOCKER_SOCKET`: another Docker socket. Point it at a dead one to simulate Docker being down.
- `RUNNER_SIMULATE_SLEEP=1`: behave as if the Mac wanted to sleep.
