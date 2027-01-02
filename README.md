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
2. Download the package from the [releases](https://github.com/plengauer/github-cron/releases) and install it:
   ```bash
   sudo apt-get install ./github-cron_*_all.deb
   ```

The installation asks for the ID of the app and its private key (a file path or a secret name, see below). The installation fails if the ID or the key is missing or invalid. A key file is copied to `/etc/github-cron/private-key.pem`, readable only by root, so delete the original afterwards.

For unattended installations, set the answers first:
```bash
sudo debconf-set-selections <<< "github-cron github-cron/github_app_id string 123456
github-cron github-cron/github_app_private_key string /path/to/key.pem"
```

To change the configuration or rotate the key, run `sudo dpkg-reconfigure github-cron`. The files in `/etc/github-cron` are generated, so do not edit them.

### Keep the key in Google Cloud Secret Manager
On a Compute Engine VM, answer the private key question with the name of a secret instead of a path:
```
projects/<project>/secrets/<secret>
```
The key is then fetched on every run (the latest version, unless the name ends in `/versions/<number>`) and never written to disk, so rotating it only needs a new secret version. This requires that
- the Secret Manager API is enabled,
- the VM has a service account with the access scope `cloud-platform`, and
- that service account has the role `Secret Manager Secret Accessor` on the secret.

Any process on the VM can act as its service account, so use a dedicated account with no other permissions and do not run untrusted software on the VM. If the secret cannot be read, dispatches are stored and retried in the next run.

## Telemetry
If [OpenTelemetry for shell](https://github.com/plengauer/Thoth) is installed, the script is instrumented with it under the service name `GitHub Cron`, without spans for builtins and internal commands. The package does not configure where to export to, so the defaults apply, which export to a collector on `localhost`.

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
