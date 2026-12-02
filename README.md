# FlClash + patches

Service branch of the fork: CI only, the `hwid-release` and `dev-check` workflows.

# Release build

Every 6 hours `hwid-release` takes the latest stable release of https://github.com/chen08209/FlClash, applies the
patch branches listed in `PATCHES` and publishes the build under the same `vX.Y.Z` tag, with a
`FlClash-X.Y.Z-SHA256SUMS` file.

* `required` - no release is built without the patch
* `optional` - if the patch does not apply to a new tag, the build goes on without it and the release notes say so
* Conflicts only in generated files do not count: the code is regenerated after the patches are applied
* Conflicts in `arb/*.arb` are merged key by key, since patches append their strings to the end of those files
* Platforms - Windows (setup.exe, zip), Linux (AppImage, deb, rpm), Arch (`flclash-hwid-*.pkg.tar.zst`), Android (apk)

Manual run: Actions → hwid-release → Run workflow. An upstream tag can be given, `force` rebuilds an existing release.

## Patches

* `patch/profile-request-headers` - custom request headers for subscriptions, required
* `patch/fork-updates` - check for and download updates from the fork's releases, required
* `patch/device-identity` - HWID and device limit messages
* `patch/ru-services` - Gosuslugi, Sber, VK, Yandex and Kinopoisk in the service check; Russian services in the default
  bypass domains; filter presets for the countries of Russian subscriptions
* `patch/service-status-count` - how many services the dashboard shows
* `patch/custom-services` - user-defined service checks with URL, SSL toggle, and optional JS parser
* `patch/ru-apps` - smart selection of Russian apps on Android; they bypass the VPN by default
* `patch/ru-dns` - Cloudflare and Quad9 DoH for profiles without DNS, `.ru`/`.su`/`.рф` through Yandex; DNS hijacking
  on by default (built on top of `patch/ru-apps`)
* `patch/global-rules-import` - added rules as text (quick edit) and import from the `rules:` of a config by URL
* `patch/default-rules` - a new install starts with proxy loopback blocked and LAN and BitTorrent direct, and
  sorts proxies by delay
* `patch/custom-import` - importing a config into a custom profile keeps the subscriptions' `header` and
  `override-expr` (built on top of `patch/profile-request-headers`)
* `patch/group-stats` - url-test and fallback groups show how many proxies are up and down instead of the pick
* `patch/group-emoji-icon` - use a leading group emoji as its icon monogram and strip it from the title
* `patch/proxies-tree` - adaptive tree display mode for nested proxy groups (built on top of `patch/group-emoji-icon`)
* `patch/current-node-widget` - dashboard card showing the resolved active proxy node, group path, delay, and stats
* `patch/windows-resize-border` - widen the invisible resize hit-test zone along all window edges on Windows
* `patch/proxy-card-quality` - show IP quality dot with tooltip on proxy cards and add on-demand check action
* `patch/custom-profile-update` - allow custom profiles imported from a URL to sync updates from that URL
* `patch/proxies-delay-test-all` - add global delay test button in list/tree view and recurse into nested subgroups when testing a group
* `patch/proxy-service-check` - check enabled services across all nodes in a group and show failed service icons on proxy cards

Branches start from the upstream tag, one linear history per patch. Patches add new database columns when the database
opens (`_addColumnIfMissing` in `beforeOpen`), not with a migration of their own: `schemaVersion` stays the upstream
one.

> [!note]
> `dev-check`, run manually, regenerates the code in a patch branch, pushes the result and runs analyze and the tests.

## Android

* With the `KEYSTORE`, `KEY_ALIAS`, `STORE_PASSWORD`, `KEY_PASSWORD` secrets - signed with the fork's key, package
  `com.follow.clash`
* Without them - debug key, package `com.follow.clash.dev`
