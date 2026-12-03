import Foundation

/// A reference to a versioned Typst package, e.g. `@preview/cetz:0.3.1`.
public struct TypstPackageSpec: Sendable, Hashable {
    public var namespace: String
    public var name: String
    public var version: String

    public init(namespace: String, name: String, version: String) {
        self.namespace = namespace
        self.name = name
        self.version = version
    }

    /// Parses a spec of the form `@preview/cetz:0.3.1` or `preview/cetz:0.3.1`.
    public init?(_ string: String) {
        var rest = string
        if rest.hasPrefix("@") { rest.removeFirst() }
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let namespace = String(rest[rest.startIndex..<slash])
        let tail = rest[rest.index(after: slash)...]
        guard let colon = tail.lastIndex(of: ":") else { return nil }
        let name = String(tail[tail.startIndex..<colon])
        let version = String(tail[tail.index(after: colon)...])
        guard !namespace.isEmpty, !name.isEmpty, !version.isEmpty else { return nil }
        self.init(namespace: namespace, name: name, version: version)
    }

    /// Directory layout inside the cache: `<namespace>/<name>/<version>`.
    public var relativePath: String { "\(namespace)/\(name)/\(version)" }

    var archiveURL: URL? {
        URL(string: "https://packages.typst.org/\(namespace)/\(name)-\(version).tar.gz")
    }
}

/// Controls how `@preview/...` package imports are resolved.
public enum PackageResolution: Sendable {
    /// No package resolution: imports fail. Fully offline.
    case disabled
    /// Download missing packages from the official registry into a cache
    /// directory, then reuse them offline (FR-13).
    case downloadOnDemand(cache: PackageCache)
    /// Resolve only from a pre-populated directory the host ships or
    /// manages (FR-14). No network.
    case prebundled(at: URL)
    /// Full host control (FR-15): a custom provider materializes missing
    /// packages — private registries, `@local` packages, test fixtures.
    /// The root directory is both where the provider writes and where the
    /// compiler looks packages up.
    case custom(provider: PackageProvider, root: URL)
}

/// Host-implemented package resolver (FR-15).
///
/// The compiler calls ``materialize(spec:into:)`` when compilation hits a
/// missing package. Implementations must place the package contents at
/// `<into>/<namespace>/<name>/<version>/` (the compiler's lookup layout)
/// and return. Throwing surfaces the original compile diagnostics.
///
/// Implementations must be thread-safe; calls may overlap for distinct
/// packages.
public protocol PackageProvider: Sendable {
    /// Materializes the package contents for `spec` under the given root
    /// directory. The root is the compiler's package lookup root; create
    /// `<root>/<namespace>/<name>/<version>/` with the package files.
    func materialize(spec: TypstPackageSpec, into root: URL) async throws
}

/// A package cache location (FR-17).
public struct PackageCache: Sendable {
    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The default cache: `Application Support/TypstKit/Packages`, falling
    /// back to the Caches directory.
    public static var automatic: PackageCache {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return PackageCache(directory: base.appendingPathComponent("TypstKit/Packages", isDirectory: true))
    }

    /// Lists cached packages by scanning the layout directories.
    public func cachedPackages() -> [TypstPackageSpec] {
        let fm = FileManager.default
        var result: [TypstPackageSpec] = []
        guard let namespaces = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        for namespace in namespaces where !namespace.hasPrefix(".") {
            let nsURL = directory.appendingPathComponent(namespace, isDirectory: true)
            guard let names = try? fm.contentsOfDirectory(atPath: nsURL.path) else { continue }
            for name in names where !name.hasPrefix(".") {
                let nameURL = nsURL.appendingPathComponent(name, isDirectory: true)
                guard let versions = try? fm.contentsOfDirectory(atPath: nameURL.path) else { continue }
                for version in versions where !version.hasPrefix(".") {
                    result.append(TypstPackageSpec(namespace: namespace, name: name, version: version))
                }
            }
        }
        return result.sorted { $0.relativePath < $1.relativePath }
    }

    /// Removes all cached packages.
    public func clear() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            try fm.removeItem(at: directory)
        }
    }

    /// Whether the given package is already fully cached.
    func contains(_ spec: TypstPackageSpec) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(spec.relativePath, isDirectory: true).path,
            isDirectory: &isDir
        ) && isDir.boolValue
    }
}

/// Errors from package resolution.
public enum PackageError: Error, Sendable {
    case downloadFailed(TypstPackageSpec, String)
    case invalidArchive(TypstPackageSpec, String)
    case checksumMismatch(TypstPackageSpec)
    case storageError(String)
}
