# Installer and version QA — Player v0.2.2 — 2026-11-28

## Run record
- Fix commit: 2b1579f7fe5433c92acb1e0fd19860153e02e0fc on `mikeo/inspiring-darwin-xpndz1`, based on origin/main ffcee2c3bbe6ce6cda38250dca53e646afe036da.
- Released inputs: player-v0.1.0 and player-v0.2.2 from GitHub Releases. `SHA256SUMS`, `kinosail-release.json`, and `kinosail-player-install.tar.gz` verified with Cosign 3.1.3 against `release.yml@refs/tags/player-vX.Y.Z`. The `player-channel` `channel.json` (latest v0.2.2) verified against the repository workflow identity.
- Candidate: `scripts/package-linux.sh v0.2.3 amd64` with nfpm 2.49.0. `Kinosail-Linux-x64.deb` 9425c015c1dfacfdaeeff3cd3dba9097cc0c37ad6b905e5ab0e5053eec1fc56f, `Kinosail-Linux-x64.rpm` 0fd8df9f2f2b862b32b244224ddcecd1bfa90f7ed25bf8a502259a1db15d712f.
- Hosts: disposable systemd containers on a Linux cloud VM (cgroup v1): Debian 13 for .deb, AlmaLinux 9.9 for .rpm. Fedora 43 could not boot systemd on cgroup v1. Docker 29.9.3 with Compose 5.7.1 for the container installer.
- Test data: one generated H.264/AAC file, `/srv/media/Movies/QA Movie (2020)/QA Movie (2020).mkv`, item ID `7feabf70e3cd0b31`. Owner `qaowner` with TOTP MFA.

## Defects found and fixed in 2b1579f
1. **Linux upgrade from 0.1 scans the whole disk.** 0.2 changed `KINOSAIL_MEDIA_DIR` from `/srv/media` to `/`. The saved 0.1 library `"."` became `/`, so v0.2.2 scanned the disk (`Library scan skipped unreadable entries`, 76 folders) and item IDs changed. Fix: the new `preinstall.sh` writes `/etc/kinosail/media.env` (`KINOSAIL_MEDIA_DIR=/srv/media`) when the old package used `/srv/media`. The unit reads it before `kinosail.env`. The Server ignores a saved `"."` under a filesystem-root media dir, so hosts already on v0.2.2 stop scanning the disk and choose folders again.
2. **`curl -fsSL https://kinosail.com/install.sh | sh` fails after an Owner edits `kinosail.env`.** dpkg prompted about the conffile, read end of file, apt exited 100, and the package stayed `install ok unpacked` with the old process running. Fix: apt keeps the Owner's file (`--force-confdef --force-confold`, stdin `/dev/null`). The fixed script also repaired a host stuck in that state.
3. **Container installer crash loop on Linux Docker or Podman.** `secrets/backup_key` belonged to the installing user with mode 600; the container runs as 10001 and could not read it. Fix: after verifying the image, the installer runs it once as root with no network and only `CAP_CHOWN` to give 10001 ownership. The key stays mode 600.

## Results
| Journey | Result |
| --- | --- |
| Public `install.sh`, fresh Debian 13 | pass: 0.2.2-1, binary v0.2.2, service enabled, loopback only |
| Public `install.sh`, fresh AlmaLinux 9 | pass: kinosail-0.2.2-1, no Library scan before folders are chosen |
| Public `install.sh`, Debian v0.1.0 to v0.2.2 | upgrade pass, Owner kept; defect 1 reproduced |
| Public `install.sh`, v0.1.0 with edited `kinosail.env` | defect 2 reproduced (exit 100) |
| Fixed `install.sh` on that stuck host | pass: installed, edit kept, `.dpkg-dist` written |
| Upgrade journey deb and rpm, v0.1.0 to candidate | pass: media dir `/srv/media`, item ID and watched state kept, no disk scan, repair install keeps layout |
| Upgrade journey deb and rpm, v0.1.0 to v0.2.2 to candidate | pass: v0.2.2 shows the disk scan; candidate has no scan and no folders until chosen; adding `srv/media` works |
| v0.1.0 with edited `kinosail.env` to candidate, installer apt options | pass: no prompt, edit kept, `/srv/media` kept |
| `scripts/test-linux-package.sh` on candidate .deb and .rpm | pass: all steps on Debian 13 and AlmaLinux 9 |
| Update check (`updatecontrol.NewGitHubChecker` against live GitHub) | pass: v0.1.0 and v0.2.1 `available` v0.2.2; v0.2.2 `current` |
| Container installer `KINOSAIL_VERSION=0.1.0`, then `0.2.2`, then `latest` | pass after key ownership: verified digests 6c20778c, 46e856a5, 69b91bcb (main `sha-bcf6ee0`); recovery backup before each update; Owner kept |
| Container installer `0.2.0` (never published) and `v0.2.2` (bad format) | pass: rejected, v0.2.2 kept running |
| Released v0.2.2 container installer as a non-root docker user | defect 3 reproduced |
| Fixed container installer, fresh and over the broken install | pass: key 10001:10001 mode 600, v0.2.2 healthy |
| MSI and DMG metadata | `ProductVersion` 0.2.2 with major-upgrade rule; `CFBundleShortVersionString` 0.2.2, macOS 13 minimum |
| Release run 45286291655 (player-v0.2.2) | all 8 jobs green, including hosted Mac and Windows installer journeys |
| `make max-loc`, `make verify-changed` (player) | pass |

## Evidence checksums (SHA-256)
- qa-deb-direct steps.log 937461e344b1166efde3d65d5f7da92690ec41f4868e26f832dad1bf05a5b1d3, service.log d097b64158e1ff4c89e75fecbecd16c97d48895653ab98288e2755d2bf8683c1
- qa-deb-via022 steps.log 630a4971f2a4d564742c586e95099b90ec1597f48ef3310953ecb5ea42eb1f96, service.log 49483dacb6a8054212a137d13f8095ea7729148954b447c3da4c997340ef5973
- qa-rpm-direct steps.log 6ca3cfbde4117848b12d8e730d3344454a63371a05d5a8b5a4c0d079f4d8fbf0, service.log 5092abec7191538b1076a5072585d07826b7246f5fd7ac3856e6430972ecc11a
- qa-rpm-via022 steps.log dac9df564d8ffaf0d41fd4b49bfe282c0507a02640f429abac16fd49f3740929, service.log 3255777a3bbb9a2e870e69928338efd8a41c3e4eaca3e826a5909268f4756dfa
- deb-conffile-upgrade.log d2b5fcf9a3ca673bf801eeb2a2c8d1b3de235d65eac1f64ab35a0e275c05b4c7, deb-conffile-recover.log 1cc3d8ee501d6111be3f9d26dd553614d2b832adb7e4f6985f4890e28ff1e2c6
- ctr-nonroot-released.log e15912e3974c249564a5f5a0c1373e489e61e85db9c4fcd99e90cb7cdea5c00b, ctr-nonroot-repair.log 0b297b0ac9e7af4ae27e393f1ba35ee8f7cc66bb7897321a9cb3a63ce637b39c, ctr-nonroot-fixed.log e9f147fa2ac3316866b1103a1c1f6dd667efc634f1235afa23f5ed96e4e284be
- deb-fresh-install.log d62dd7165be564a8a95109c8f63ac757a1feb44da023e13a04f8ac54b5e5be47, rpm-fresh-install.log 7d40245ad6df3ee635408295c845f8c6b547c914136cbaf26c148168c1d4d63a, verify-changed.log 1cb58879afb0609e667db363bcc0f909afe2f13dec538639666a6277349520a9

## Not run or not proven
- The in-app GitHub check through the running Server: its outbound client does not use a proxy, and this VM has no direct egress. The same checker code ran against live GitHub instead.
- arm64 packages, Ubuntu, openSUSE (zypper), rootless Podman, Docker Desktop on Mac, and NAS platforms.
- The upgrade journey is a local script, not a CI job. CI still has no test that upgrades from a published release.
- Windows install on a real PC, and the Mac DMG on a real Mac. Mac step handed to the Mac Remote Control session; results below when they arrive.

---

# App QA report — Player web, iOS, tvOS — 2026-10-16

## Run record
- Mode: change-agnostic smoke audit of main.
- Revision: bb385aa9565b86b9f3824ebb32469ffdc2310569 (origin/main, PR #643 merge). Binary built from this tree with `go build ./cmd/kinosail`; /healthz returned {"status":"ok"} and the log shows "Kinosail ready" (tls true).
- Environment: Linux cloud container, Chromium 141 (headless shell, Playwright 1.63.0), isolated data in /tmp/claude-0/qa-root, synthetic media from scripts/generate-test-media.sh (local ffmpeg).
- Deviation from README: Docker Hub returned 429 on the image build, so the compose test instance was not used. The server ran as a native process with the same env as compose.test.yaml; the TMDB fixture was served by python http.server on :8090. The owner was set up through the same /api/v1/setup, MFA and onboarding calls as test-instance.sh.
- Browser fixes (environment only): shimmed chromium_headless_shell-1243 to the installed 1194 build, trusted the instance CA in the NSS db, and set NODE_EXTRA_CA_CERTS. No repo files were changed.
- Command: pnpm --dir apps/player/e2e test <10 specs from test-instance.sh browser> --workers=1 --project=chromium --retries=0
- Log: /tmp/claude-0/qa-root/pw4.log; traces/videos/screenshots: /tmp/claude-0/qa-root/playwright-results

## Web result (Chromium only): 39 passed, 4 failed
Failed:
1. focus-audit (390px and 1440px) — video readyState stayed 0.
2. test-instance-production "saved video Compatibility ... music and audiobook" — audio has no supported source.
3. test-instance-production "real offline download plays and seeks" — video readyState stayed 0.

Cause: this Chromium build reports canPlayType('video/mp4; codecs="avc1.42E01E, mp4a.40.2"') = "" and AAC = "" (MP3 = probably). It has no H.264/AAC decoder, and the fixtures are H.264/AAC. These are environment limits, **not confirmed product defects**. They need re-running on Chrome or in GitHub Actions, which is the authority.

## Not run (web)
Firefox/WebKit, race/coverage, container image and publication gates, Viewer-role deep checks beyond the specs above, specs outside the 10 listed (player-*, playback-*, layout-audit-player, supporter-checkout, jellyfin-setup, session-timeouts, and others), manual exploratory and screen-reader testing, and real-GPU transcoding. No product bugs were found, but this is not proof the app is fully tested.

## Native iOS / tvOS
Cloud has no Xcode. The work was handed to the Mac Remote Control session (session_01LHYVKHBwovfpPPYoEDeoPX) with the commit, commands and report format. **No results yet. Nothing about iOS or tvOS is verified.** PRs #642/#644 (Apple TV speed pass) remain unverified on Swift tests and device timing.
