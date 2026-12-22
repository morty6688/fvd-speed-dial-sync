# FVD Speed Dial Sync

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-orange.svg)](https://github.com/the-shop/mitnc)

[中文](README.md)

This Windows tool syncs dial snapshots for multiple Chrome profiles through a private GitHub repository. Git preserves the snapshot history.

## Getting started

Use Windows PowerShell 5.1, GitHub CLI and a recent Chrome version that supports loading temporary extensions through its local interface. Open FVD at least once in each Chrome profile.

1. Choose a private repository with an existing default branch, or create one with a README.
2. Run `Start-FvdSync.cmd`. Click **登录 GitHub** to sign in. Copy the one-time code from the CLI, press Enter and confirm the code on the [GitHub device page](https://github.com/login/device). Use **检查登录** to check an existing session.
3. Enter the repository and select a Chrome profile. The tool accepts `owner/repo`, GitHub web URLs with or without HTTPS, HTTPS clone URLs and both SSH formats (`git@github.com:owner/repo.git` and `ssh://git@github.com/owner/repo.git`). It normalizes the address to a repository URL and uses the default branch even for branch or file links.
4. Click **拨号推送** on the source computer, review the changes and click **确定**. On the other computer, click **拨号拉取**, review the changes, exit Chrome completely and confirm. **取消** clears the preview.

Sync is manual. A push checks the remote file SHA from the preview. Pulling replaces the selected profile's groups and dials, so review the changes carefully if both computers have edits.

## Profiles and migration

Move the old root-level `profiles/` directory to `fvd-speed-dial/profiles/` once per repository. Move any legacy `dials.json` to `fvd-speed-dial/dials.json`. The tool only accesses snapshots under `fvd-speed-dial/`. Other personal files can live in separate directories.

Choose matching profile directory names on both computers. Each profile has its own file, such as `fvd-speed-dial/profiles/Default.json` or `fvd-speed-dial/profiles/Profile 1.json`. **显示名称** sets a local label without changing the file name. If a snapshot is missing, the tool offers to preview any legacy file. Verify which profile it belongs to first. Push each profile separately to create individual files.

Snapshots include groups, dials, order and remote thumbnail settings. Cached images, blocking rules, FVD preferences and GitHub credentials stay local. Matching dials retain local click counts and reusable thumbnails.

## Recovery

Before a pull or restore, the tool backs up FVD IndexedDB under `FvdSpeedDialSync` in the selected Chrome profile. Open **恢复本机备份**, select a backup and click **预览恢复** to check additions, edits and deletions. Exit Chrome completely and confirm. If a database replacement was interrupted, exit Chrome and use **修复上次中断** in the same dialog to recover the previous database.

## License

The sync tool is available under the [MITNC-1.0](LICENSE).
