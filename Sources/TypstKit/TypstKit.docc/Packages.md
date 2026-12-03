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

Use the vendoring tool in the package repository to populate the
directory — it mirrors the registry layout, verifies archive checksums
and copies license files for your acknowledgements:

```sh
# explicit specs
scripts/vendor-packages.py --out ./VendorPackages cetz@0.3.1

# or scan your .typ files for @preview imports
scripts/vendor-packages.py --out ./VendorPackages --scan ./Documents
```

Then pass the output directory to ``PackageResolution/prebundled(at:)``
and ship it in your app bundle. Bundled packages carry their own
licenses — the tool collects them under `LICENSES/`; surface them in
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
