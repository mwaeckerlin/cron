# Shell-free cron

**Schedule container jobs without installing a shell.**

[mwaeckerlin/cron](https://hub.docker.com/r/mwaeckerlin/cron) is a runtime base that executes scheduled programs directly. A derived image adds its commands and a crontab. Add the tools each job needs, such as `rsync`, `pg_dump`, `curl` or an application binary; the base image contains only the cron program and its configuration.

Earlier builds of the base image were below 1MB. A derived image's size also depends on the programs and libraries its jobs require.

- no shell, no busybox, no interpreter: jobs run their program directly
- runs, and runs its jobs, as the unprivileged user `somebody`
- standard crontab syntax, plus ten periodic directories
- every job's output in the container log, failures always logged
- a broken crontab stops the start with file, line and cause

All features are listed in [FEATURES.md](FEATURES.md), all tests in [TESTS.md](TESTS.md), the architecture is described in [ARCHITECTURE.md](ARCHITECTURE.md); `npm run build:doc` renders its diagrams with PlantUML.

The image is a runtime base image: it is the `FROM` of the final stage of your image. It is built via the build-only [mwaeckerlin/very-base](https://github.com/mwaeckerlin/very-base) and ships on the runtime base [mwaeckerlin/scratch](https://github.com/mwaeckerlin/scratch).

## Operators

### Derived image

Install the programs in a build stage from [mwaeckerlin/very-base](https://github.com/mwaeckerlin/very-base), collect them with their libraries in `/root/`, and copy that tree onto the cron image:

```Dockerfile
FROM mwaeckerlin/very-base AS build
RUN $PKG_INSTALL rsync
RUN tar cph $(which rsync) $(ldd $(which rsync) | sed -n 's,.* => \([^ ]*\) .*,\1,p') | tar xpC /root/

FROM mwaeckerlin/cron
COPY --from=build /root/ /
COPY backup /etc/cron.d/backup
```

With the crontab file `backup`:

```crontab
# min hour day month weekday command
30    2    *   *     *       rsync -a /data/ /backup/
```

The directory [demo/](demo/) holds a complete example, which `npm start` builds and runs.

### Schedules

#### Crontab files

Every file in `/etc/cron.d` is a crontab. A file name may only contain letters, digits, `_` and `-`; any other file is ignored, and the log says so.

A line has five time fields and the command:

| Field | Values |
| --- | --- |
| minute | `0`–`59` |
| hour | `0`–`23` |
| day of month | `1`–`31` |
| month | `1`–`12` or `jan`–`dec` |
| day of week | `0`–`7` or `sun`–`sat`, `0` and `7` are Sunday |

A field takes `*`, a value, a range `1-5`, a list `1,15`, a step `*/10` or `5-30/5`. When both day fields are restricted, a job runs when either one matches, as in every standard cron.

Instead of the five fields a line may start with `@reboot` (once at container start), `@yearly` or `@annually`, `@monthly`, `@weekly`, `@daily` or `@midnight`, or `@hourly`.

A line `NAME=value` sets an environment variable for the jobs below it in the same file. Every job also gets the environment of the container.

#### Environment expansion

Before a line is read, every `${NAME}` in it is replaced by that variable of the container environment, in the time fields as in the command. A derived image sets defaults with `ENV`, and a deployment overrides them:

```Dockerfile
ENV RSYNC_SCHEDULE="0 * * * *"
ENV RSYNC_OPTIONS="-avP --delete"
```

```crontab
${RSYNC_SCHEDULE} rsync ${RSYNC_OPTIONS} /source/ /target/
```

The value is split into arguments like the rest of the line; `-avP --delete` becomes two arguments, `"${RSYNC_OPTIONS}"` in quotes one. It reaches no shell. A variable that is not set stops the start with file, line and name, and `--check` shows the lines with the values filled in.

#### Command arguments

The command is split into arguments and executed directly; the program is found by its path or in `PATH`. `"double"` and `'single'` quotes and backslash escapes work as in a shell. Everything else a shell would do is refused at start with a message: pipes, redirections, `;`, `&`, `$` other than the `${NAME}` above, command substitution. Quoted, these characters are passed on as text.

A job that needs a pipeline or a script belongs in a program of its own; a script runs when the derived image brings its interpreter along.

#### Periodic directories

Every executable file in one of these directories runs at its interval, one after the other in name order:

| Directory | Runs |
| --- | --- |
| `/etc/periodic/min` | every minute |
| `/etc/periodic/5min` | every 5 minutes |
| `/etc/periodic/10min` | every 10 minutes |
| `/etc/periodic/15min` | every 15 minutes |
| `/etc/periodic/30min` | every 30 minutes |
| `/etc/periodic/hourly` | at minute 0 of every hour |
| `/etc/periodic/daily` | at 02:00, `CRON_DAILY` |
| `/etc/periodic/weekly` | on Saturday at 03:00, `CRON_WEEKLY` |
| `/etc/periodic/monthly` | on the 1st at 05:00, `CRON_MONTHLY` |
| `/etc/periodic/yearly` | on 1 January at 01:00, `CRON_YEARLY` |

The schedule for these directories is the crontab `/etc/cron.d/periodic`. The times of the daily, weekly, monthly and yearly directories come from the variables in [Configuration](#configuration), so a deployment moves them without a new image; a derived image may still replace the whole crontab.

### Configuration

| Variable | Default | Effect |
| --- | --- | --- |
| `CRON_DEBUG` | `0` | `0` logs failed jobs; `1` or higher also logs every start and end |
| `TZ` | UTC | time zone of the schedules, as a POSIX string, for Central Europe `CET-1CEST,M3.5.0,M10.5.0/3` |
| `CRON_DAILY` | `0 2 * * *` | schedule of `/etc/periodic/daily` |
| `CRON_WEEKLY` | `0 3 * * 6` | schedule of `/etc/periodic/weekly` |
| `CRON_MONTHLY` | `0 5 1 * *` | schedule of `/etc/periodic/monthly` |
| `CRON_YEARLY` | `0 1 1 1 *` | schedule of `/etc/periodic/yearly` |

A schedule variable takes the five time fields of a crontab line or one of `@reboot`, `@yearly`, `@annually`, `@monthly`, `@weekly`, `@daily`, `@midnight`, `@hourly`. Any other value, a command appended to the fields included, stops the start with the name of the variable; `--check` shows the resulting times:

```sh
docker run --rm -e "CRON_DAILY=30 4 * * *" mwaeckerlin/cron --check /etc/cron.d/periodic
```

### Logs

Everything goes to the container log. The output and error output of a job stand below a header with its file, line and command, here from the demo:

```text
====================================================================================================
/etc/cron.d/demo:2 /bin/echo "RUNNING CRONJOB every minute"
----------------------------------------------------------------------------------------------------
RUNNING CRONJOB every minute
```

A job that fails is logged with its exit status and duration:

```text
**** cron: FAILED /etc/cron.d/e2e:8: exit status 1 after 0.0s: false
```

On stop the container ends at once with status 0; a job that is still running ends with it.

### Crontab validation

At start every crontab is checked. A wrong field, shell syntax, an unclosed quote, a variable that is not set, a missing or not executable program, or a date that never occurs (`0 0 30 2 *`) stops the start, and every error is named with file and line.

The same check runs without starting, and prints each job's next run:

```sh
docker run --rm my-cron-image --check
docker run --rm my-cron-image --check --at 2026-12-31T23:59
```

`--at` takes a local time, or UTC with a trailing `Z`. A file name after `--check` checks that file instead of `/etc/cron.d`.

## Development

```sh
npm run build   # builds mwaeckerlin/cron and the demo image
npm start       # runs both in the foreground, stop with Ctrl+C
npm test        # docs contract, image contract, end to end suite
npm run deploy  # pushes both images to Docker Hub
```

`npm test` checks that every feature in [FEATURES.md](FEATURES.md) has a test in [TESTS.md](TESTS.md), that both images contain no shell, no busybox and no perl, and runs the end to end suite in `tests/e2e/`: an image derived as shown above runs real jobs every minute, so the suite takes about two minutes. The image contract does not build the images; it checks the images of the last `npm run build`.

The cron program is [cron.cpp](cron.cpp), compiled statically in the build stage of the [Dockerfile](Dockerfile).

The reusable workflow called by [.github/workflows/docker.yml](.github/workflows/docker.yml) builds both images for amd64 and arm64, runs `npm test` on each architecture and publishes them on Docker Hub. Pushes build immediately; the hourly check also rebuilds when a source changes or the published image is a week old. A failed test stops publication.

## Internals

`cron.cpp` reads crontab syntax, splits each command into arguments and starts the program with `execv`. Earlier versions through 1.4.0 used Alpine's `crond`, which invokes `/bin/sh` for every job and therefore required busybox in the runtime.

`cron` is PID 1 of the container. It collects every ended process, also the ones a job left behind. On `SIGTERM` or `SIGINT` it exits with status 0, and the kernel then ends every process left in the container.

A clock that jumps forward by up to five minutes runs the jobs of the minutes in between; a larger jump runs only the current minute. After a jump backwards, no job runs until the clock passes the newest minute that already ran, so no minute runs twice; the jobs of the minutes after it run on schedule again.
