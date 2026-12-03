import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Downloads Typst packages from the official registry into a cache
/// directory (FR-13), verifying the MD5 the registry advertises, and lays
/// them out as `<cache>/<namespace>/<name>/<version>/` for the compiler.
///
/// All downloads are serialized per instance; already-cached packages are
/// reused offline without network access.
public actor PackageDownloader {
    private let cache: PackageCache
    private let session: URLSession
    private var inFlight: [TypstPackageSpec: Task<URL, Error>] = [:]

    /// Progress and lifecycle events for host UI (FR-16).
    public enum Event: Sendable {
        case started(TypstPackageSpec)
        case finished(TypstPackageSpec)
        case failed(TypstPackageSpec, String)
    }

    private let onEvent: (@Sendable (Event) -> Void)?

    public init(cache: PackageCache, onEvent: (@Sendable (Event) -> Void)? = nil) {
        self.cache = cache
        self.onEvent = onEvent
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: configuration)
    }

    /// The directory the compiler should use as its package root.
    public var packageRoot: URL { cache.directory }

    /// Ensures the package is present in the cache, downloading if needed.
    /// Returns the package directory. Concurrent calls for the same package
    /// share one download.
    @discardableResult
    public func ensure(_ spec: TypstPackageSpec) async throws -> URL {
        let destination = cache.directory.appendingPathComponent(spec.relativePath, isDirectory: true)
        if cache.contains(spec) { return destination }

        if let existing = inFlight[spec] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            try await downloadAndInstall(spec, into: destination)
        }
        inFlight[spec] = task
        defer { inFlight[spec] = nil }
        return try await task.value
    }

    /// Ensures every listed package is cached; failures for one package do
    /// not prevent others.
    public func ensureAll(_ specs: [TypstPackageSpec]) async -> [TypstPackageSpec: Error] {
        var failures: [TypstPackageSpec: Error] = [:]
        await withTaskGroup(of: (TypstPackageSpec, Error?).self) { group in
            for spec in specs {
                group.addTask {
                    do {
                        _ = try await self.ensure(spec)
                        return (spec, nil)
                    } catch {
                        return (spec, error)
                    }
                }
            }
            for await (spec, error) in group {
                if let error { failures[spec] = error }
            }
        }
        return failures
    }

    /// Lists cached packages (FR-17).
    public nonisolated func cachedPackages() -> [TypstPackageSpec] {
        cache.cachedPackages()
    }

    /// Clears the cache (FR-17).
    public nonisolated func clearCache() throws {
        try cache.clear()
    }

    // MARK: - Internals

    private func downloadAndInstall(_ spec: TypstPackageSpec, into destination: URL) async throws -> URL {
        guard let url = spec.archiveURL else {
            throw PackageError.downloadFailed(spec, "invalid registry URL")
        }
        onEvent?(.started(spec))
        do {
            // Network library appropriate for sandboxed apps; no shell-outs.
            var request = URLRequest(url: url)
            request.setValue("TypstKit", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw PackageError.downloadFailed(spec, "HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
            }

            // Verify integrity when the registry advertises an MD5 (it does).
            if let md5Header = http.value(forHTTPHeaderField: "Content-MD5"),
               let expected = Data(base64Encoded: md5Header) {
                let digest = Data(Insecure.MD5.hash(data: data).map { $0 })
                if digest != expected {
                    throw PackageError.checksumMismatch(spec)
                }
            }

            let tar: Data
            do {
                tar = try TarArchive.gunzip(data)
            } catch {
                throw PackageError.invalidArchive(spec, "not a gzip stream")
            }
            let entries = TarArchive.extract(tar)
            guard !entries.isEmpty else {
                throw PackageError.invalidArchive(spec, "empty archive")
            }

            let fm = FileManager.default
            // Stage into a temp sibling then atomically move into place, so
            // a crashed download never leaves a half-installed package
            // masquerading as cached (corrupted-download handling).
            let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            for entry in entries {
                // Sanitize: strip leading / and ../ segments. Registry
                // tarballs nest everything under one top-level directory;
                // preserve the structure relative to it.
                let safe = entry.name
                    .split(separator: "/")
                    .filter { $0 != ".." && $0 != "." && !$0.isEmpty }
                    .joined(separator: "/")
                guard !safe.isEmpty else { continue }
                let target = staging.appendingPathComponent(safe)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try entry.data.write(to: target, options: .atomic)
            }

            // Registry tarballs typically nest files under `<name>-<version>/`;
            // if the staging root contains exactly one directory, hoist it.
            let staged = try fm.contentsOfDirectory(atPath: staging.path)
            let rootToMove: URL
            if staged.count == 1,
               let only = staged.first,
               fm.fileExists(atPath: staging.appendingPathComponent(only).path, isDirectory: nil) {
                var isDir: ObjCBool = false
                let candidate = staging.appendingPathComponent(only)
                fm.fileExists(atPath: candidate.path, isDirectory: &isDir)
                rootToMove = isDir.boolValue ? candidate : staging
            } else {
                rootToMove = staging
            }

            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: rootToMove, to: destination)
            onEvent?(.finished(spec))
            return destination
        } catch let error as PackageError {
            onEvent?(.failed(spec, error.localizedDescription))
            throw error
        } catch {
            onEvent?(.failed(spec, error.localizedDescription))
            throw PackageError.downloadFailed(spec, error.localizedDescription)
        }
    }
}
