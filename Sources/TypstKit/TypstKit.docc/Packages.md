# Packages

Resolve `@preview` package imports from the official Typst package registry — or keep everything offline.

## Download on demand (default)

Documents importing `@preview/name:version` trigger a download from the
official registry on first use. Archives are verified (content MD5),
safely unpacked (path-traversal, gzip-bomb and entry-count hardened) and
cached in Application Support, so later compiles work fully offline:

```swift
configuration.packages = .downloadOnDemand(cache: .automatic)
```

Progress and failures are observable through ``PackageDownloader`` events,
and the network can be disabled entirely with ``PackageResolution/disabled``.

## Pre-bundled packages

Ship a curated set of packages inside your app bundle and resolve without
any network:

```swift
configuration.packages = .prebundled(at: bundlePackagesURL)
```

To pre-populate the directory, mirror the registry layout:
`<root>/<namespace>/<name>/<version>/…` — the simplest way is compiling a
document once with download-on-demand and copying the cache contents into
your bundle. Bundled packages carry their own licenses — surface them in
your app's acknowledgements.

## Custom resolution

Implement ``PackageProvider`` for full control — private registries,
`@local` packages, test fixtures:

```swift
struct FixtureProvider: PackageProvider {
    func materialize(spec: TypstPackageSpec, into root: URL) async throws {
        // Create <root>/<namespace>/<name>/<version>/ and write the
        // package files there — e.g. from test fixtures or a private
        // registry. Throwing surfaces as a package error.
    }
}
configuration.packages = .custom(provider: FixtureProvider(), root: cacheDirectory)
```

## Managing the cache

``PackageDownloader`` lists cached packages and clears the cache — useful
for storage management UI:

```swift
let cached = await downloader.cachedPackages()
try await downloader.clearCache()
```
