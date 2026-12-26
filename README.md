# Unofficial LineageOS for the Galaxy S20 5G (x1s, SM-G981B)

A complete ROM, compiled from source for every new official LineageOS build, with a few fixes that are not in LineageOS yet. As in other LineageOS builds, Samsung's driver files are finished files, and so are the five microG and F-Droid apps, which come from their projects. The same fixes are sent to LineageOS. When one is accepted there, it disappears here by itself.

**Not made or supported by LineageOS.** Do not report problems with this ROM to them.
**Emergency calls were never tested and cannot be tested by us. We cannot say whether they work. Do not rely on this phone alone.**

What differs from the official build: the patches in `patches.txt` marked `on`, microG and OpenEUICC (eSIM manager) as system apps, and the Updater app asks our list. Everything else is the official source, at exactly the revisions of the official build.

## Install

1. Back up everything. Whether data survives the change from the official build to this one was not tested, so expect a wipe.
2. Download the ZIP of the newest release that is not marked "Pre-release", and check it with `SHA256SUMS`.
3. Start the recovery, choose "Apply update", "Apply from ADB", and run `adb sideload FILE.zip`. The official recovery says that the signature is unknown, because our key is not theirs. That is expected the first time.
4. In Settings, System, Updater, leave "Update recovery" on. The app then offers each new release. It looks once a week.

**Back to official:** sideload the official ZIP the same way. Expect a wipe here too.

## How it works

`rom.yml` runs every 3 hours on GitHub's free machines:

1. **check**: is there an official build without a release of ours? Then every patch is tried on the exact official revisions, and it looks whether the microG apps, the source of our additions and the signing tools are where they should be. If something does not fit, no server is started and an issue is opened.
2. **build**: one rented Hetzner server compiles everything from source, always with an empty output folder. Only the cache of the compiler and the linker comes from an earlier build, out of a release here. The server has no password, token or key of ours.
3. **delete**: a separate job that runs after success, error and time-out.

The result now waits in a draft release, and `finish.yml` starts. It costs nothing:

4. **sign** and **compare**: signing with fixed tools and without network. The files are compared one by one with the official build. Everything unexpected is listed in `differences.txt`. On 25 December 2026 an unchanged build was the same as the official one in all but five of about 109,700 entries, and those five are explained in `expected.txt`. A build with our patches and apps had nothing unexpected among 115,826 entries. Of the kernel only the source version, the compiler and all settings are compared, because its code holds dates and addresses. So a stranger's change would show up nearly everywhere, but not in the kernel's code and not in the few files that our own patches and apps change.
5. **publish**: as a test release. It reaches phones only after somebody starts "Release or withdraw".

A build without the cache works too, it only takes longer.

**State (25 December 2026): `build.sh` has built the whole ROM on a rented server, and signing (with throw-away keys) and comparing worked. The way through GitHub was only tested with stand-ins, and no ROM of ours has been installed or published yet.** Nobody has started an APEX module with our key on a phone yet, either. So the first ROM is a test in every respect.

## What limits the cost

| Brake | Where |
|---|---|
| Never two servers. No start if the list of servers cannot be read | `server.sh up` |
| At most 2 servers for one official build and 7 a month. Each start is written down before the server exists | `plan.py`, `release.sh` |
| The same limits are asked again right before a server is created, so "Re-run failed jobs" cannot get past them. The monthly limit holds even with `force` | `server.sh up` |
| No server as long as signing is not set up | `plan.py prepare` |
| A compile error is not tried again until something here changes | `release.sh failed` |
| The build is stopped if it takes longer than 5.5 h, dies, or does not answer for 10 minutes | `server.sh run` |
| Deleting is repeated until Hetzner's list shows that the server is gone | `server.sh down` |
| A second job deletes the server if the first one is lost | `rom.yml` |
| Every hour, build servers older than 6 h are deleted | `sweep.yml`, and `home-brake.sh` on a home PC |

Hetzner bills started hours until a server is deleted. Its usage mail is only a warning, not a limit.

One started hour of the server costs about 0.23 EUR with VAT in Helsinki and 0.27 EUR in Nuremberg or Falkenstein (December 2026. On an account in US dollars `hcloud` shows 0.248 and 0.292: those are dollars). At worst seven servers run for seven hours each in a month (the limit of 6 h, plus up to an hour until the next sweep): about 13.50 EUR. That holds only as long as at least one of GitHub, the sweeper and the home PC can still delete a server.

Two things decide whether a build needs two or three started hours:

- **The saved compiler cache.** It is saved again after a build without one, when fewer than 90 % of the files were found in it, when it is two weeks old and time is left, or after four weeks. A build without any cache takes about four hours.
- **`FAST_SWITCHES=yes`** in `config.sh` uses compressed memory, faster settings for the build tools and the linker's cache. The ROM stays the same.

Measured on 26 December 2026, the first real run through GitHub, with a fresh cache (99 % found): from creating the server to deleting it 1 h 50 min. The source took 12 minutes, with the 15 GB cache from GitHub in under 3 of them, the build 1 h 32 min, sending the result 3 minutes. The ROM was at GitHub 2 minutes after that. So a normal build is billed as **two started hours, 0.46 EUR**, about 24 EUR a year with one build a week. **Only 10 minutes of the second hour were left.** A slower week, or a cache that fits less well, means a third hour (0.70 EUR). Not measured yet: how much of the cache and of the linker's cache still fits after a normal week.

**Maybe cheaper still, not tried yet:** Blacksmith gives every GitHub organisation 3,000 free minutes a month (counted for 2 cores). `try-free-machine.yml` finds out whether one of their larger machines can compile the whole ROM inside that. It is started by hand, gets no key, and nothing it makes reaches a phone. On paper the free minutes are enough if a build takes no more than 125 minutes there. Before the first try, set a spend limit of 0 USD with "Block new work". Install Blacksmith's app only on a separate public copy of this repository without any secret: it may change files and workflows of every repository it is installed on.

## Set up (once)

1. Create a public repository from this folder. **Its name and owner can never change**, because the address of the update list is built into every ROM. In Settings, Pages, choose "Deploy from a branch", `main`, folder `/docs`.
2. Create the environments `server` and `signing` (Settings, Environments). Allow only the branch `main`. Do not add reviewers to `server`: the job that deletes the server would wait for them.
3. At Hetzner, create a project only for this. Make a "Read & Write" token and store it as secret `HCLOUD_TOKEN` in the environment `server`. Set a usage mail.
4. Run `./make-keys.sh NEW_FOLDER` on your own PC and follow what it prints. Without the spare key it makes, no build starts.
5. Upload the signing tools once: `gh release create tools-1 otatools.zip --prerelease --notes "Signing tools"`. The file comes from an earlier build of your own (`m otatools-package` in a LineageOS source tree makes it, somewhere below `out/`), never from the rented server of the ROM that it signs. Its SHA-256 must be the one in `config.sh`. The check compares both before a server is paid for.
6. On a home PC, make a hcloud context named `rom` for the project of step 3. Run `REPO=owner/name ./home-brake.sh test`: a notice has to appear on the screen. Then add this line with `crontab -e`: `7 * * * * REPO=owner/name /full/path/home-brake.sh`. An hour later, `tail ~/.local/state/rom-home-brake.log` must show a new line that ends with `OK`. If the PC is off, this brake is off.
7. `test/one-server.sh` creates the cheapest server, logs in and deletes it, for about one cent. Then start "ROM" by hand. Test the first ROM on a phone.
8. Look through its `differences.txt` and add what is right to `expected.txt`. Only then set `AUTO_RELEASE=yes` in `config.sh`: from then on a ROM with unchanged patches and only expected differences goes out by itself, marked as not tested.

## Every day

- **A patch does not fit:** an issue is opened (GitHub mails it). Correct the file in `patches/` and push. The next check goes on by itself.
- **A patch is new or tested:** set it to `on` in `patches.txt`.
- **"Finish" failed** (signing, comparing or publishing): the compiled result is safe in the draft release, and no new server is needed. If GitHub only had a hiccup, use "Re-run failed jobs" there. That repeats the old state of this repository, so if something had to be corrected here, start "Finish" by hand with the tag of the draft instead. An issue reminds you of a draft that waits for more than six hours. Do not wait longer than two weeks: LineageOS keeps only the last few official builds, and comparing needs the one of the same day.
- **The build job failed:** do nothing, or correct what the issue says. The next check starts again by itself, as long as the limits allow it.
- **The notes of a test release name additions with newer source** (microG, OpenEUICC): move their commit in `extras.xml`. Nothing does that by itself.
- **A released ROM is bad:** start "Release or withdraw" with `pull`, correct it, then start "ROM" with `force`. Phones forget a bad ROM only when a newer good one is in the list.
- **GitHub's machines do not work, but its releases do:** first switch the workflow "ROM" off (Actions, ROM, Disable), or its delete job removes your server when GitHub is back. Then the same scripts run on a PC with `gh`: `plan.py prepare`, `server.sh up`, `run`, `down`, then `sign.sh`. Nobody has tried that yet.

`test/test.sh` tests everything that can be tested without money, `test/test.sh live` also against the real LineageOS servers.

## Sources and licences

Each release contains the exact source list (`build-manifest.xml`) and everything of ours (`plan.tar.gz`). The Linux kernel is GPL-2.0, OpenEUICC GPL-3.0, microG Apache-2.0. The Samsung driver files come from [TheMuppets](https://github.com/TheMuppets), as in other LineageOS builds.
