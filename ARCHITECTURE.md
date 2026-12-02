# cron Architecture

- **Subject:** the base image `mwaeckerlin/cron` with its program `cron.cpp`, and the example image `mwaeckerlin/cron-demo`, as the repository builds and publishes them
- **Audience:** developers who derive an image with scheduled jobs, operators who run such an image, developers who change `cron.cpp`
- **Basis:** `cron.cpp`, `Dockerfile`, `periodic`, `demo/`, `docker-compose.yml`, `tests/`, `.github/workflows/docker.yml`, [FEATURES.md](FEATURES.md), [README.md](README.md)
- **Date:** 2026-12-01

## 1. Introduction and Goals

`mwaeckerlin/cron` is a [headless](#headless) base image below 1MB for scheduled jobs. Its only program is `/usr/bin/cron`, a static C++ program that reads [crontabs](#crontab), starts each job's program directly with `execv` and writes every output to the container log. A derived image brings the programs its jobs call.

### 1.1 Requirements Overview

A derived image adds the programs its scheduled jobs need and their crontab entries. An operator validates the schedule, starts the container and reads job output and status in its log. [FEATURES.md](FEATURES.md) lists the supported behaviour.

![User story](cron-user-story.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-user-story
hide empty description
state "Image derived" as derived : build stage installs the programs,\nCOPY onto mwaeckerlin/cron
state "Crontab added" as tab : /etc/cron.d/<name>\nor /etc/periodic/<interval>/<program>
state "Crontab checked" as check : cron --check [--at T]\nnext run of every job
state "Start refused" as refused : every error with file, line, cause
state "Jobs run" as run : output below a header\nin the container log
state "Stopped" as stopped : status 0 at once
[*] --> derived
derived --> tab
tab --> check : docker run … --check
check --> tab : error found
tab --> run : docker run
tab --> refused : docker run, crontab with an error
refused --> tab : crontab corrected
run --> stopped : docker stop
stopped --> [*]
@enduml
```

</details>

| Feature | Requirement |
| --- | --- |
| F1 | An image derived from `mwaeckerlin/cron` brings its programs; `mwaeckerlin/cron-demo` is such an image. |
| F2 | Every file in `/etc/cron.d` is a [crontab](#crontab) in the standard syntax; a file name other than letters, digits, `_` and `-` is ignored and reported. |
| F3 | Every executable in a [periodic directory](#periodic-directory) runs at its interval, in name order. |
| F4 | Commands run without a shell; unquoted shell syntax is refused. |
| F5 | A job gets the container environment plus the `NAME=value` lines above it. |
| F6 | Output and error output go to the container log below a header with file, line and command. |
| F7 | A failed job is always logged; `CRON_DEBUG` at `1` or more logs every start and end. |
| F8 | Every error of a [crontab](#crontab) stops the start; `cron --check` runs the same check and prints the next runs. |
| F9 | Schedules follow `TZ`, by default UTC. |
| F10 | A stop ends the container at once with status 0. |
| F11 | Below 1MB, [headless](#headless), unprivileged; `/tmp` and `/var/tmp` writable. |
| F12 | `${NAME}` in a line is replaced by the container variable before the line is read. |
| F13 | `CRON_DAILY`, `CRON_WEEKLY`, `CRON_MONTHLY` and `CRON_YEARLY` set four of the periodic schedules. |

### 1.2 Quality Goals

| Priority | Goal | Measure |
| --- | --- | --- |
| 1 | Security | No shell, no busybox, no interpreter in the image; jobs run as `somebody`. |
| 2 | Early errors | A wrong [crontab](#crontab) never starts; every error names file, line and cause. |
| 3 | Traceable jobs | Every output and every failure stands in the container log with the job it belongs to. |
| 4 | Standard syntax | A [crontab](#crontab) of a standard cron runs unchanged as long as its commands need no shell. |

### 1.3 Stakeholders

| Role | Expectation |
| --- | --- |
| Developer of a derived image | Install the programs in a [build stage](#build-stage), copy them, add a [crontab](#crontab). |
| Operator | Schedules and options as environment variables, a check before the start, the log of every job. |
| Maintainer | One program, one build, one test run for both images and both architectures. |

## 2. Architecture Constraints

| Constraint | Source |
| --- | --- |
| The [build stages](#build-stage) build on `mwaeckerlin/very-base`, the [final stage](#final-stage) on `mwaeckerlin/scratch`. | `Dockerfile`, rules of the image family |
| The image has no shell, so no job line is handed to `/bin/sh`. | `cron.cpp`, README «Internals» |
| `cron.cpp` is compiled statically with C++20, because the [final stage](#final-stage) carries no C library. | `Dockerfile` |
| Builds and tests run through the npm scripts, which call `docker compose`. | `package.json` |
| The workflow runs on `master` only, with `npm test` on each architecture. | `.github/workflows/docker.yml` |

## 3. Context and Scope

### 3.1 Business Context

![Business context](cron-context.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-context
skinparam componentStyle rectangle
actor "Developer of a derived image" as dev
actor "Operator" as op
rectangle "mwaeckerlin" {
  component "mwaeckerlin/cron" as cron
  component "mwaeckerlin/cron-demo" as demo
}
component "[[#container-engine Container engine]]" as eng
component "[[#image-registry Image registry]]" as reg
dev --> reg : FROM mwaeckerlin/cron
cron --> reg : published
demo --> cron : FROM
op --> eng : docker run, environment
eng --> cron : starts /usr/bin/cron as PID 1
@enduml
```

</details>

| Partner | Exchange |
| --- | --- |
| Developer of a derived image | Copies programs, libraries and [crontabs](#crontab) onto the image. |
| Operator | Starts the derived image with `TZ`, `CRON_*` and the variables the [crontabs](#crontab) name; reads the container log. |
| [Container engine](#container-engine) | Starts `/usr/bin/cron` as process 1, collects its output, sends `SIGTERM` on stop. |
| [Image registry](#image-registry) | Receives `mwaeckerlin/cron` and `mwaeckerlin/cron-demo`. |

### 3.2 Technical Context

| Interface | Detail |
| --- | --- |
| [Crontabs](#crontab) | every regular file in `/etc/cron.d` with a valid name, including `/etc/cron.d/periodic` of the image |
| [Periodic directories](#periodic-directory) | `/etc/periodic/min`, `5min`, `10min`, `15min`, `30min`, `hourly`, `daily`, `weekly`, `monthly`, `yearly` |
| Environment | `CRON_DEBUG`, `TZ`, `CRON_DAILY`, `CRON_WEEKLY`, `CRON_MONTHLY`, `CRON_YEARLY`, `PATH`, `HOME`, and every `${NAME}` a [crontab](#crontab) names |
| Command line | none: the daemon; `--check [--at T] [FILE…]`; `--run-parts DIR`; `--help` |
| Output | standard output and standard error of process 1, the container log |
| Signals | `SIGTERM` and `SIGINT` stop, `SIGCHLD` wakes the main loop |

## 4. Solution Strategy

| Decision | Reason | Feature |
| --- | --- | --- |
| A dedicated program replaces the cron daemon of the [Linux distribution](#linux-distribution). | That daemon hands every line to `/bin/sh`, so the image would need busybox with a shell. | F4, F11 |
| The command is split into arguments with quotes and backslash escapes, and shell syntax is refused. | Nothing in the image would interpret it, and a silent misreading is worse than an error. | F4 |
| Every [crontab](#crontab) is read and checked completely before the first job. | An error appears at the start, with every other error, instead of at the hour the job is due. | F8 |
| `${NAME}` is filled in before a line is parsed. | Schedules and options become `ENV` defaults that a deployment overrides. | F12, F13 |
| The [periodic directories](#periodic-directory) run through `cron --run-parts`. | The same program runs them, with no `run-parts` tool in the image. | F3 |
| Static build with `-Os`, link-time optimisation and `strip` | The [final stage](#final-stage) has no C library, and the image stays below 1MB. | F11 |

## 5. Building Block View

### 5.1 Images

![Building blocks](cron-blocks.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-blocks
skinparam componentStyle rectangle
rectangle "mwaeckerlin" {
  rectangle "mwaeckerlin/very-base" as vb
  rectangle "mwaeckerlin/scratch" as sc
  rectangle "mwaeckerlin/cron" {
    component "stage cron\ncompiles cron.cpp" as compile
    component "stage build\ncollects /root/" as collect
    component "final stage" as final
  }
  rectangle "mwaeckerlin/cron-demo" as demo
}
vb --> compile : FROM
vb --> collect : FROM
compile --> collect : /usr/bin/cron
sc --> final : FROM
collect --> final : COPY /root/ /
final --> demo : FROM
@enduml
```

</details>

| Building block | Responsibility |
| --- | --- |
| Stage `cron` | Installs `g++` from the [Linux distribution](#linux-distribution) and compiles `cron.cpp` with `-static -Os -flto=auto -fno-rtti -ffunction-sections -fdata-sections -Wl,--gc-sections -Wl,-s -std=c++20`, then strips it. |
| Stage `build` | Creates `/root/usr/bin`, `/root/etc/cron.d`, the ten [periodic directories](#periodic-directory), `/root/tmp` and `/root/var/tmp` with mode 1777, and copies the program and the [crontab](#crontab) `periodic`. |
| [Final stage](#final-stage) | `mwaeckerlin/scratch` with that tree, `ENTRYPOINT ["/usr/bin/cron"]` and the defaults `CRON_DEBUG=0`, `CRON_DAILY=0 2 * * *`, `CRON_WEEKLY=0 3 * * 6`, `CRON_MONTHLY=0 5 1 * *`, `CRON_YEARLY=0 1 1 1 *`; the user `somebody` comes from the base. |
| `mwaeckerlin/cron-demo` | A [build stage](#build-stage) collects `date` and `echo` with their libraries, the image copies them, puts `date` into `/etc/periodic/min` and adds the [crontab](#crontab) `demo` with two `echo` jobs. The compose file builds it against the `mwaeckerlin/cron` of the same run through `additional_contexts`. |

### 5.2 Program cron.cpp

| Part | Responsibility |
| --- | --- |
| `main` | Chooses the mode from the arguments: daemon, `--check`, `--run-parts DIR`, `--help`; any exception ends with `**** cron: ERROR <text>` and status 1. |
| `load_directory`, `load_file` | Read every [crontab](#crontab), collect `NAME=value` lines, build one `Job` per line with file, line, command, schedule, arguments and environment, and collect every error with file and line. |
| `expand`, `check_schedule_variable` | Replace `${NAME}`; an unset variable, a bad name or an unclosed `${` is an error; the four `CRON_*` schedule variables must hold five time fields or one `@` schedule. |
| `parse_schedule`, `parse_field`, `MACROS` | The five fields with lists, ranges, steps and names; `@yearly` to `@hourly` as five fields, `@reboot` separately. |
| `split_command`, `resolve` | Split the command line, refuse unquoted pipe, `&`, `;`, `<`, `>`, `$`, backtick and parentheses, find the program by path or in `PATH` and require it to be executable. |
| `matches`, `next_run` | Day of month OR day of week when both are restricted; a schedule without a date within eight years is an error. |
| `Daemon` | The main loop, the start of jobs, the reading of their output and the collection of ended processes, see 6.2 and 6.3. |
| `check`, `run_parts` | The modes `--check` and `--run-parts`. |

## 6. Runtime View

### 6.1 Start

![Start](cron-start.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-start
participant "[[#container-engine Container engine]]" as eng
participant "cron (PID 1)" as cron
database "/etc/cron.d" as dir
eng -> cron : start as somebody
cron -> cron : check CRON_DEBUG
cron -> dir : read every file with a valid name
cron -> cron : per line: ${NAME}, NAME=value,\nschedule, command, program
alt one or more errors
  cron -> eng : ERROR <file>:<line>: <cause>\nnot started, <n> errors; status 1
else no error
  cron -> eng : started with <n> jobs from /etc/cron.d,\ntimes in <TZ or UTC>
  cron -> cron : start the @reboot jobs
end
@enduml
```

</details>

A file name with other characters than letters, digits, `_` and `-`, and an entry that is no regular file, are reported as ignored and do not stop the start.

### 6.2 Job Run

![Job run](cron-job.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-job
participant "cron (PID 1)" as cron
participant "job program" as job
participant "container log" as log
cron -> cron : wait with poll until the next minute\nor until output arrives
cron -> cron : every job whose schedule matches the minute
cron -> job : fork, environment of the file,\nchdir HOME, execv
job -> cron : output through a pipe
cron -> log : header with file, line, command,\nthen the output
job -> cron : exit
cron -> log : FAILED <file>:<line>: exit status <n> after <s>s\n(start and end with CRON_DEBUG>=1)
@enduml
```

</details>

A clock that jumps forward by up to five minutes runs the jobs of the minutes in between; a larger jump runs only the current minute. After a jump backwards, no job runs until the clock passes the newest minute that already ran, so no minute runs twice; the jobs of the minutes after it run on schedule again. An output line without a newline is passed on once it reaches 64KB. The header is repeated whenever the output of another job or a message of `cron` came in between.

### 6.3 Stop

On `SIGTERM` or `SIGINT` the loop ends, `cron` writes `stopped, <n> running jobs end with the container` and exits with status 0. Being process 1, its end makes the kernel end every process left in the container. Processes a job left behind are collected by the same `waitpid` loop while `cron` runs.

### 6.4 Check Without Start

`cron --check` loads `/etc/cron.d`, or the files named after it, prints `<file>:<line> next <time> <command>` for every job, after the time `--at` gives in local time or with a trailing `Z` in UTC, and every error on the error output; it ends with status 1 when an error exists.

## 7. Deployment View

### 7.1 Build and Publication

Architecture tags include the GitHub run ID: `latest-run<run-id>-amd64` and `latest-run<run-id>-arm64`. Other image variants use the same pattern. These staging tags remain in the registry after publication; the published runtime tags keep their existing names.

![Build and publication](cron-publish.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-publish
left to right direction
node "CI service" [[#ci-service]] {
  node "runner amd64" as amd
  node "runner arm64" as arm
  node "job deploy" as deploy
}
node "[[#image-registry Image registry]]" as reg
amd --> reg : push cron and cron-demo,\nlatest-run<run-id>-amd64
arm --> reg : push cron and cron-demo,\nlatest-run<run-id>-arm64
deploy --> reg : join into all tags
@enduml
```

</details>

`.github/workflows/docker.yml` calls the shared workflow `mwaeckerlin/scratch/.github/workflows/docker-image.yml@master` with `test: npm test` on pushes to `master`, every hour at minute 17 and on a manual start. The hourly run builds for changed sources, a missing version tag or an image at least seven days old. Each native architecture runner builds both images, runs the documentation, unit, image and end-to-end tests, then pushes the architecture tags. The `deploy` job joins both architectures under `latest`, `<YYYYMMDD>`, `<version>` and `<version>-<YYYYMMDD>`, with the version from `package.json`. A failed test stops publication, which uses the secret `DOCKERHUB_TOKEN`.

### 7.2 Operation

![Operation](cron-deploy.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml cron-deploy
node "Host" {
  node "[[#container-engine Container engine]]" {
    node "container of a derived image" as c {
      component "/usr/bin/cron (PID 1)" as cron
      component "programs of the jobs" as jobs
      folder "/etc/cron.d, /etc/periodic" as tabs
    }
    file "container log" as log
  }
}
cron --> tabs : reads at start
cron --> jobs : execv
cron --> log : output and status
@enduml
```

</details>

The image declares no volume and no port. A job that writes data writes it to a volume the derived image or the deployment mounts; `/tmp` and `/var/tmp` are writable for every job.

## 8. Cross-cutting Concepts

### 8.1 Security

The image is [headless](#headless) and runs as `somebody` of `mwaeckerlin/scratch`; every job inherits that user. A job starts its program with `execv`, so no value of a [crontab](#crontab) and no `${NAME}` reaches a shell. A derived image adds exactly the tools its jobs call.

### 8.2 Configuration

Defaults stand in the `Dockerfile` as `ENV`, and a deployment overrides them. `CRON_DEBUG` must be a number of up to four digits. A [crontab](#crontab) of a derived image takes its schedule and options from `${NAME}` variables with `ENV` defaults of that image.

### 8.3 Logging

Every line of `cron` itself starts with `**** cron:`. Job output stands below a line of 100 `=`, a line with `<file>:<line> <command>` and a line of 100 `-`.

### 8.4 Tests

`npm test` runs `tests/docs-contract.sh`, `tests/run-unit.sh`, `tests/e2e-ownership.sh`, `tests/image-contract.sh` over `mwaeckerlin/cron` and `mwaeckerlin/cron-demo`, and `tests/run-e2e.sh`. Each e2e run uses a compose project and image tags of its own, takes the lock of its checkout first and removes only a stack whose containers carry the owner label of the checkout. The end-to-end stack `tests/e2e/docker-compose.yml` builds `mwaeckerlin/cron` from the source as `base` and derives every other image from it through `additional_contexts`: an image with real programs and [crontabs](#crontab), the demo image, and an image with a broken [crontab](#crontab) that must not start. Real jobs run every minute, so the suite takes about two minutes.

## 9. Architecture Decisions

| Decision | Alternatives | Reason |
| --- | --- | --- |
| Own cron program | The cron daemon of the [Linux distribution](#linux-distribution), used up to version 1.4.0 | That daemon needs a shell for every job line. |
| Refuse shell syntax | Pass it on as text | A pipe written in a [crontab](#crontab) would run as an argument without a word. |
| Stop at the first start on any error | Skip the faulty line | A missing job would only show at the hour it is due. |
| Catch up at most five minutes | Run every missed minute | A suspended host or clock correction could otherwise start many delayed jobs at once. |
| Exit at once with status 0 on stop | Wait for running jobs | The stop takes no time and reports success; the kernel ends the jobs with process 1. |

## 10. Quality Requirements

### 10.1 Quality Scenarios

| Scenario | Expected result | Test |
| --- | --- | --- |
| A [crontab](#crontab) names a missing program. | The container does not start and names file, line and cause. | `tests/run-e2e.sh` › broken_crontab_refuses_start |
| A command contains an unquoted pipe. | Refused as shell syntax. | `tests/run-e2e.sh` › invalid_pipe |
| `false` runs as a job. | `FAILED` with exit status 1 and duration in the log. | `tests/run-e2e.sh` › failed_job_logged |
| `docker compose stop` while `sleep 600` runs. | The container ends within 10 seconds with status 0. | `tests/run-e2e.sh` › stop_is_immediate_and_clean |
| `CRON_DAILY=30 4 * * *` is set. | `cron --check` lists the daily line at 04:30. | `tests/run-e2e.sh` › periodic_schedule_override |
| A shell is started as entry point. | The start fails for `sh`, `bash`, `busybox` and `perl`. | `tests/image-contract.sh` |

[TESTS.md](TESTS.md) lists every test with its feature.

## 11. Risks and Technical Debt

| Risk | Consequence | State |
| --- | --- | --- |
| A job needs a pipeline or a script. | It does not run as a line; it needs a program of its own, or the derived image brings an interpreter. | Documented in the README. |
| A job still runs at the stop. | The kernel ends it with the container. | Documented in the README. |

## 12. Glossary

### 12.1 Terms

| Term | Definition |
| --- | --- |
| <a id="build-stage"></a>Build stage | A stage of a multi-stage `Dockerfile` that compiles or installs and is not shipped. |
| <a id="crontab"></a>Crontab | A file with one job per line: five time fields or an `@` schedule, then the command; or a line `NAME=value`. |
| <a id="final-stage"></a>Final stage | The last stage of a multi-stage `Dockerfile`, the one the image consists of. |
| <a id="headless"></a>Headless | Without a shell, busybox or scripting language in the image. |
| <a id="periodic-directory"></a>Periodic directory | A directory below `/etc/periodic` whose executables run at the interval of its name. |

### 12.2 Logical Designations

<table>
<tr><th>Logical designation</th><th>Description</th><th>Company in the UK</th><th>Company in Switzerland</th></tr>
<tr><td><a id="container-engine"></a>Container engine</td><td>Builds the images, starts the container and keeps its log; Docker Engine with Docker Compose</td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="image-registry"></a>Image registry</td><td>Receives the published images and serves them to <code>FROM</code>; Docker Hub</td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="ci-service"></a>CI service</td><td>Runs the workflow and the tests on native amd64 and arm64 runners; GitHub Actions</td><td colspan="2">GitHub, Inc.</td></tr>
<tr><td><a id="linux-distribution"></a>Linux distribution</td><td>The packages the build stages install through <code>mwaeckerlin/very-base</code>, <code>g++</code> and <code>coreutils</code>, and the cron daemon <code>crond</code> the image used up to version 1.4.0; Alpine Linux</td><td colspan="2">Alpine Linux project</td></tr>
</table>
