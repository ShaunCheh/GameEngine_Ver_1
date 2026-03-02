import Foundation

protocol AssetLocator {
    func urlForBundleResource(name: String, ext: String) -> URL?
}

protocol AssetIO {
    func readData(url: URL) throws -> Data
    func readText(url: URL, encoding: String.Encoding) throws -> String
}

struct BundleAssetLocator: AssetLocator {
    func urlForBundleResource(name: String, ext: String) -> URL? {
        // Try bundle root first, then try the "GameEngine_Ver_1" subdirectory (Xcode may preserve folder structure).
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "GameEngine_Ver_1")
    }
}

struct DefaultAssetIO: AssetIO {
    func readData(url: URL) throws -> Data { try Data(contentsOf: url) }
    func readText(url: URL, encoding: String.Encoding = .utf8) throws -> String { try String(contentsOf: url, encoding: encoding) }
}

