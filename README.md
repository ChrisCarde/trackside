# Trackside

**Track and manage your GitLab Runner on your MacBook.**

<img src="docs/screenshot.png" width="600" alt="The Trackside window: three CI jobs as figures on a running track, with their CPU, memory and time left below">

- See which CI jobs your Mac is running, how hard they work and roughly how long they still need.
- Turn GitLab Runner on and off without losing jobs.
- Change how many jobs run at once, and their CPU and memory.
- Jobs wait while Docker is down, and the Mac stays awake until they're done.

## Get started

- **[Install Trackside](docs/INSTALL.md)**
- [How it works](docs/GUIDE.md)
- [Build it yourself](docs/BUILDING.md)
- [Contribute](CONTRIBUTING.md)
- [Security](SECURITY.md)

## What you need

- A Mac with Apple silicon and macOS 26 or later.
- [GitLab Runner](https://docs.gitlab.com/runner/), connected to your GitLab server. Trackside helps you set it up.
- Optional: [`glab`](https://docs.gitlab.com/cli/) for job names and results.
- Optional: [Amphetamine](https://apps.apple.com/app/amphetamine/id937984704) for [builds on the go](docs/GUIDE.md#builds-on-the-go) with the lid closed. It's free on the Mac App Store. I'm not affiliated with it, I just like the app.

## Licence

[MIT](LICENSE). Trackside is not affiliated with, endorsed or sponsored by GitLab Inc. GITLAB is a trademark of GitLab Inc.
