# How Trackside works

## The window

- **The track** shows what is happening now. Each job is a runner; the busier its CPU, the faster it runs. A job that passes crosses the finish line, and one that fails trips.
- **Below it**, each job has its CPU, memory, elapsed time and, if Trackside has seen it pass before, roughly how long is left. Click a job to open it in GitLab.
- **History** (⌘Y) lists the last 50 jobs Trackside saw finish, and counts the failures you haven't seen yet.
- **The Dock icon** shows the number of running jobs, or `!` if something needs attention. Right-click it to turn GitLab Runner on or off.

With Reduce Motion on, the runners stand still.

## On, off and quitting

- **Turning off** takes no new jobs, finishes the current ones, then stops. "Stop Now" aborts them.
- **Quitting** does the same, unless you chose to keep GitLab Runner always on. If jobs are running, Trackside asks first. It sees shell jobs only with the local job list turned on.
- **After a crash or Force Quit**, a small helper lets the jobs finish, then turns GitLab Runner off.

To have GitLab Runner back after a restart, turn on "Open at login" in Settings, or keep it always on.

## When Docker is down

Docker jobs would fail at once. So Trackside holds GitLab Runner back, starts Docker Desktop, and lets jobs through again once Docker is ready.

## When the Mac wants to sleep

While jobs run, the Mac stays awake, though the display can turn off. When it wants to sleep, because it has been idle long enough or you closed the lid, GitLab Runner finishes its jobs, takes no new ones, and lets it. It starts again when you're back.

Closing the lid **on battery** is different: macOS then sleeps at once and pauses the jobs. Trackside can't prevent that by itself.

## Builds on the go

Say a coding agent is sending merge requests to CI while your MacBook is in your backpack. For that, I recommend [Amphetamine](https://apps.apple.com/app/amphetamine/id937984704), free on the Mac App Store. It's optional, and I'm not affiliated with it, I just like the app.

If it's installed, Trackside asks it to keep the Mac awake with the lid closed while jobs run:

- If no Amphetamine session is running, Trackside starts one and ends it when the jobs are done.
- If you have a session running, Trackside never ends it. It allows the closed lid during the jobs and then sets that back. If the session would run out during a job, Trackside extends it, so the Mac may stay awake for up to 30 minutes after the last job.
- Below 20% battery, Trackside stops doing this, and the Mac sleeps when you close the lid.

macOS asks once whether Trackside may control Amphetamine. A closed MacBook that is working hard in a bag gets hot, so give it some air.

## Settings

The starting grid has a lane for each runner and a figure for each job it may run at once. Drag a gate to change the limit. "CPU" and "Memory" show what a full house of Docker jobs could use, compared with what Docker has.

The tabs below change GitLab Runner's own `config.toml`. It picks up changes within seconds, and jobs already running keep their settings. ⌘Z undoes a change.

Trackside changes only the values you change, and has `gitlab-runner lint` check them before saving, which needs GitLab Runner 19.4 or later. Comments, tokens and everything else stay as they are. Before its very first change, it copies the file to `config.toml.bak-trackside`, and leaves that copy alone afterwards. **The copy also holds your runners' tokens.**
