import Foundation

protocol AssetLocator {
    func urlForBundleResource(name: String, ext: String) -> URL?
}

protocol AssetIO {
    func readData(url: URL) throws -> Data
    func readText(url: URL, encoding: String.Encoding) throws -> String
}

struct BundleAssetLocator: AssetLocator {
    /// Candidate subdirectories inside app bundle Resources.
    ///
    /// Note:
    /// - When using `PBXFileSystemSynchronizedRootGroup`, Xcode may preserve part (or all) of the source folder structure
    ///   under the app bundle Resources directory.
    /// - We keep this list small and deterministic; callers pass logical `name` (no path), and locator resolves the URL.
    private let subdirectories: [String]

    init(subdirectories: [String] = BundleAssetLocator.defaultSubdirectories) {
        self.subdirectories = subdirectories
    }

    func urlForBundleResource(name: String, ext: String) -> URL? {
        // Fast path: bundle root.
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }

        // Fallback: try known subdirectories (folder-structure-preserving resource copies).
        for dir in subdirectories {
            if let u = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: dir) { return u }
        }
        return nil
    }

    private static let defaultSubdirectories: [String] = [
        // Legacy fallback: project root folder name.
        "GameEngine_Ver_1",

        // SharedHost raw model assets (Scheme A).
        "SharedHost/Assets/Models/Raw",
        "GameEngine_Ver_1/SharedHost/Assets/Models/Raw",
    ]
}

struct DefaultAssetIO: AssetIO {
    func readData(url: URL) throws -> Data { try Data(contentsOf: url) }
    func readText(url: URL, encoding: String.Encoding = .utf8) throws -> String { try String(contentsOf: url, encoding: encoding) }
}

