# FlClash + patches

Service branch of the fork: CI only, the `release` and `dev-check` workflows.

# Release build

Every 6 hours `release` takes the latest stable release of https://github.com/concord-net/FlClash, applies the
appropriate patch branches for its Core and publishes the build under the same `vX.Y.Z` tag, with a
`FlClash-X.Y.Z-SHA256SUMS` file.

* `required` - no release is built without the patch
* `optional` - if the patch does not apply to a new tag, the build goes on without it and the release notes say so
* Conflicts only in generated files do not count: the code is regenerated after the patches are applied
* Conflicts in `arb/*.arb` are merged key by key, since patches append their strings to the end of those files
* Platforms - Windows (setup.exe, zip), Linux (AppImage, deb, rpm), Arch (`flclash-hwid-*.pkg.tar.zst`), Android (apk)

Manual run: Actions → release → Run workflow. An upstream tag can be given, `force` rebuilds an existing release.

## Concord migration

The release workflow checks for the upstream `concord` submodule. Tags with it use
`CONCORD_PATCHES`, starting from v0.9.7. Earlier Go builds keep the `PATCHES` list
below. The fork follows the Core revision pinned by upstream.

Pull requests changing the release workflow and manual runs on a branch other
than `release` build validation artifacts without release signing, publishing
or notifications. A merge to `release` triggers the
normal release pipeline. Keep this migration in draft while the gaps below remain.

### Concord patches in application order

The branches share the prefix `patch/c1-097-`. Each builds on the previous branch.
All are required so that a conflict stops the build before a dependent patch lands.

| Branch suffix | Change |
| --- | --- |
| `headers` | Subscription request headers and database compatibility |
| `updates` | Update checks against fork releases |
| `identity` | Device headers and device limit messages |
| `ru-apps` | Russian app selection on Android |
| `ru-dns` | DNS defaults for profiles without their own resolver settings |
| `rules` | Added rules, text and URL import, defaults for new installs |
| `custom-import` | Keep provider headers during profile import |
| `tree` | Group tree, group icons and selected node card |
| `quality` | IP quality indicators based on available reports |
| `delay` | Recursive group delay tests |
| `profile-sync` | Refresh custom profiles by URL |
| `service-count` | Configurable service count and adaptive dashboard rows |
| `service-probes` | Queue checks per service and discard work for obsolete routes |
| `quick-routes` | Select a main route or a service route, including provider nodes |
| `ru-presets` | Russian bypass domains and filter presets |
| `win-grip` | Windows resize borders in the native plugin |

### Open migration checks

* Concord can empty providers using `override-expr`. Validate provider compatibility
  before using existing subscriptions with this build.
* When a selected node disappears, Concord can fall back to another exit. The
  picker warns about this. Strict pinning and scoped connection resets are pending.
* The app can probe built-in services. Additional regional probes and user-defined
  URL and JavaScript checks still need a migration path.

## Go patches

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
