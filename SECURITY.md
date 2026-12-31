# Security

## Report a problem

Please report it privately with [**Report a vulnerability**](https://github.com/ChrisCarde/trackside/security/advisories/new), not in a public issue. Only the latest version gets fixes.

## What Trackside can do on your Mac

- It isn't sandboxed. It runs `launchctl`, `gitlab-runner`, `docker`, `glab`, `brew` and a few of macOS's own tools as you, and never asks for an administrator password. It can also open Docker Desktop, and a small helper process outlives it to turn GitLab Runner off after a crash.
- It reads and changes `~/.gitlab-runner/config.toml`, which holds your runners' tokens. It never shows the tokens or sends them anywhere. Before its first change, it saves a copy in the same folder that only you can read.
- It talks to GitLab through `glab`, only to the servers in `config.toml`. `glab` keeps the login.
- If you turn on the local job list, GitLab Runner opens a status page on `127.0.0.1`. Any program or user on this Mac can read there which projects have jobs running.
- It contacts GitHub to look for updates, if you allow that. Updates must be signed with a key that isn't stored on GitHub.
- If you have Amphetamine, macOS asks whether Trackside may control it.
- There are no analytics.

## What CI jobs can do on your Mac

This comes from GitLab Runner, with or without Trackside:

- **Shell jobs run as you.** They can read and change your files.
- **Privileged Docker jobs** come close to the same.

So only connect runners to projects whose contributors you trust. GitLab has [more about runner security](https://docs.gitlab.com/runner/security/).
