/// Namespace for package-level metadata.
///
/// The PRD exposes the bundled upstream Typst version as
/// `TypstKit.typstVersion` (§10). Note the type shadows the module name,
/// so consumers needing module-qualified references to other types should
/// use type aliases.
public enum TypstKit {
    /// The version of the upstream Typst compiler embedded in the
    /// XCFramework binary target.
    public static var typstVersion: String { "0.15.1" }
}
