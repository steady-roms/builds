<img src=".github/logo.svg" width="96" alt="Steady ROMs logo: a tilted phone, the liquid in it stays level">

# Unofficial LineageOS for the Galaxy S20 5G (x1s, SM-G981B)

A complete ROM, compiled from source for every new official LineageOS build, with a few fixes that are not in LineageOS yet. As in other LineageOS builds, Samsung's driver files are finished files, and so are the five microG and F-Droid apps, which come from their projects. Fixes with a number in `patches.txt` are also proposed to LineageOS. When one is accepted there, it disappears here by itself.

**Not made or supported by LineageOS.** Do not report problems with this ROM to them.
**Emergency calls were never tested and cannot be tested by us. We cannot say whether they work. Do not rely on this phone alone.**

What differs from the official build: the patches in `patches.txt` marked `on` (each release lists the ones it contains), microG, F-Droid and OpenEUICC (eSIM manager) as system apps, and the Updater app asks our list. Add-ons such as Google apps are not carried over by our updates, unlike with the official build. Everything else is the official source, at exactly the revisions of the official build.

## Install

**Plan to lose everything on the phone, also when you go back.** This ROM is signed with our keys, not with LineageOS's. We have not tried to keep apps and data across that change, so these steps erase the phone. Later updates from us keep your data.

We put our first ROM on the phone with a script, not with these steps. The steps follow LineageOS's guide and the source of its recovery. The only step seen on a phone is the update from one of our ROMs to the next. That was one model, the SM-G981B. The installer also accepts the SM-G980F; we have not tried that.

1. Save everything you need, also photos and files.
2. From the [newest release](https://github.com/steady-roms/builds/releases/latest) take the ZIP, `recovery.img` and `SHA256SUMS`, and compare the checksums.
3. **Coming from Samsung's firmware:** follow [LineageOS's guide for this phone](https://wiki.lineageos.org/devices/x1s/install/) up to the end of "Installing Lineage Recovery", but use our `recovery.img`. The guide says which Samsung firmware must be on the phone first and how to unlock the bootloader. **Coming from official LineageOS:** skip this step.
4. Start the recovery: with the cable to the PC plugged in, restart and at once hold Volume up and Power. Choose "Factory reset", "Format data/factory reset", "Format data".
5. Go back, choose "Apply update", "Apply from ADB", and run `adb -d sideload FILE.zip` on the PC. LineageOS's recovery says "Signature verification failed", because our key is not theirs: choose "Yes". Ours does not ask. Then "Reboot system now".
6. In the setup leave "Update Lineage Recovery" switched on. Without our recovery, later updates are refused.
7. For push messages open microG Settings and switch on "Google device registration" and "Cloud Messaging".

The phone looks for a new release once a week (Settings, System, System updates). If a download stops, tap "Resume".

**Back to official LineageOS:** follow LineageOS's guide with their files, including "Format data". Our recovery knows their key. We have not tried it from this ROM. **Back to Samsung's firmware:** not tried. The recovery refuses a ZIP whose security patch level is older than the one on the phone.

**Problems:** open an issue here, not at LineageOS. Nobody promises how long these builds continue. If they stop, the phone gets no more updates, and the way back to official is the one above.

## How it works

`rom.yml` runs every 3 hours on GitHub's free machines. In its first day GitHub's own clock did not start it once, so `home-brake.sh` on a home PC starts it when that clock is silent:

1. **check**: is there an official build without a release of ours? Then every patch is tried on the exact official revisions, and it looks whether the microG apps, the source of our additions and the signing tools are where they should be. If something does not fit, no server is started and an issue is opened.
2. **build**: one rented Hetzner server compiles everything from source, always with an empty output folder. Only the cache of the compiler and the linker comes from an earlier build, out of a release here. The server has no password, token or key of ours.
3. **delete**: a separate job that runs after success, error and time-out.

The result now waits in a draft release, and `finish.yml` starts. It costs nothing:

4. **sign** and **compare**: signing with fixed tools and without network. The files are compared one by one with the official build. Everything unexpected is listed in `differences.txt`. On 25 December 2026 an unchanged build was the same as the official one in all but five of about 109,700 entries, and those five are explained in `expected.txt`. A build with our patches and apps had nothing unexpected among 115,826 entries. Of the kernel only the source version, the compiler and all settings are compared, because its code holds dates and addresses. So a stranger's change would show up nearly everywhere, but not in the kernel's code and not in the few files that our own patches and apps change. The call patches change the framework, and with it the precompiled form of every app (`.odex`, `.vdex`, `.art`, `.oat`). While they are on, a change in those files would not be noticed either; the normal code of the same apps (DEX) is still compared.
5. **publish**: as a test release, which phones do not see. With `AUTO_RELEASE=yes` in `config.sh` it goes to the phones by itself after `WAIT_DAYS` days, but only if nothing in it is new from us, LineageOS did not touch the two projects in which our call and warning patches are (`WATCH`), every difference was expected, LineageOS still offers its own build, and nobody withdrew it. In every other case it waits until a person starts "Release or withdraw", and an issue says why.

A build without the cache works too, it only takes longer.

**State (26 December 2026):** `x1s-24.0-20261225-r2` is on one SM-G981B, installed with `adb sideload` as an update over r1, without erasing anything. `AUTO_RELEASE` is `yes` since then. Our script passed 38 checks after three restarts, none failed, one could not be read (whether the recovery was renewed). What was tried with this build:

- **Calls**, to a free number: one each over 2G, LTE and Wi-Fi. A call whose set-up over LTE was made to fail was repeated once over 2G and connected; on r1 the same test ended without a repeat. Hanging up during the repeat ends the call for good. Nobody listened.
- **Updater:** the first ROM after an update is announced once, with a sound. A download went on for three minutes with the screen off, and after a pause of more than a minute "Resume" in the notification continued it. The download was not finished, and no update was installed through the menu with this build; with an earlier build of ours that worked.
- **Official warnings (Cell Broadcast):** the fix is active on the phone. The file from this ROM passed 17 made-up warnings correctly in an emulator on a PC. No real warning was received.

Not tried with this build: an incoming call, texts, the fingerprint reader, installing by the steps above, going back. Emergency calls were never tested. We cannot say whether they work. One phone and one day say little about daily use.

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
6. On a home PC, make a hcloud context named `rom` for the project of step 3. Run `REPO=owner/name ./home-brake.sh test`: a notice has to appear on the screen. It also starts the check at GitHub when the clock there is silent; for that `gh` has to be logged in. Then add this line with `crontab -e`: `7 * * * * REPO=owner/name /full/path/home-brake.sh`. An hour later, `tail ~/.local/state/rom-home-brake.log` must show a new line that ends with `OK`. If the PC is off, this brake is off.
7. `test/one-server.sh` creates the cheapest server, logs in and deletes it, for about one cent. Then start "ROM" by hand. Test the first ROM on a phone.
8. Look through its `differences.txt` and add what is right to `expected.txt`. Only then set `AUTO_RELEASE=yes` in `config.sh`: from then on a ROM with nothing new from you and only expected differences goes out by itself after the waiting days, marked as not tested.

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

Each release contains the exact source list (`build-manifest.xml`: every line has a project and its commit) and our own patches, scripts and settings (`plan.tar.gz`). `LineageOS/...` projects are at https://github.com/, `platform/...` projects at https://android.googlesource.com/. The Linux kernel is GPL-2.0, OpenEUICC and F-Droid are GPL-3.0, microG and the F-Droid extension Apache-2.0. The ROM contains more GPL programs, for example bash, nano, htop, iptables and e2fsprogs; their source is at the same two addresses, at the commit named in the list.

The driver files belong to Samsung and its suppliers and are not open source. They come from [TheMuppets](https://github.com/TheMuppets), where LineageOS for microG gets them too. LineageOS is a name of the LineageOS project; this is an unofficial build and not connected with it.
