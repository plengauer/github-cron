# github-cron

GitHub runs scheduled workflows late or not at all when it is under load. This Debian package uses the cron daemon of your own machine instead, and triggers workflows via repository dispatches.

Every hour, it sends these events to all repositories that a GitHub App can access:

| Event          | Sent to every repository                                       |
|----------------|----------------------------------------------------------------|
| `cron.hourly`  | every hour                                                     |
| `cron.daily`   | once a day, in one of 24 hours                                 |
| `cron.weekly`  | once a week, in one of 7 * 24 hours                            |
| `cron.monthly` | once a month, in one of 28 * 24 hours (never on days 29 to 31) |
| `cron.yearly`  | once a year, in one of 365 * 24 hours                          |

A hash of the event and the repository name decides the hour, which spreads the load. The hour is always the same for a repository unless it is renamed. All times are UTC.

## Use it in a workflow
The workflow must be on the default branch.
```yaml
on:
  repository_dispatch:
    types: [cron.daily]
```

## Install
1. Create a GitHub App with the repository permission `Contents: write`, generate a private key, and install the app on all accounts and repositories that should be triggered.
2. Add the package repository of [OpenTelemetry for shell](https://github.com/plengauer/Thoth), which is a dependency:
   ```bash
   echo "deb [arch=all trusted=yes] https://plengauer.github.io/Thoth stable main" | sudo tee /etc/apt/sources.list.d/otel.list
   sudo apt-get update
   ```
3. Download the package from the [releases](https://github.com/plengauer/github-cron/releases) and install it:
   ```bash
   sudo apt-get install ./github-cron_*_all.deb
   ```

The installation asks for the ID of the app, the path to its private key, and optionally an OTLP endpoint and headers. It fails if the ID or the key is missing or invalid. The key is copied to `/etc/github-cron/private-key.pem`, readable only by root, so delete the original afterwards.

For unattended installations, set the answers first:
```bash
sudo debconf-set-selections <<< "github-cron github-cron/github_app_id string 123456
github-cron github-cron/github_app_private_key string /path/to/key.pem"
```

To change the configuration or rotate the key, run `sudo dpkg-reconfigure github-cron`. The files in `/etc/github-cron` are generated, so do not edit them.

## Failed and missed dispatches
Dispatches that fail, and those missed because the machine was off, are stored in `/var/lib/github-cron/queue` and sent first in the next run. Every event is stored at most once per repository, so nothing is sent twice in a row after an outage. Stored dispatches are dropped once the app can no longer see the repository or the repository is archived.

Errors are written to the system log:
```bash
journalctl -t github-cron
```

## Limitations
- A successful dispatch means that GitHub accepted the event, not that a workflow ran.
- GitHub generally allows 500 content-generating requests per hour. If it rejects requests because of a rate limit, the remaining dispatches of that account wait for the next run.
- The app can be installed on up to 100 accounts.

## Develop
`tests/test.sh` installs and purges the package with a faked GitHub, so only run it on a disposable machine.
```bash
./build.sh && sudo tests/test.sh
```
A change of the version in `meta/debian/control` on `main` publishes a new release.
