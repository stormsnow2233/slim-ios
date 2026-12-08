import Foundation

enum OTAResourceResolver {
    static var resourcesDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("OTA/resources", isDirectory: true)
    }

    static func url(forResource name: String, withExtension ext: String) -> URL? {
        let fileName = ext.isEmpty ? name : "\(name).\(ext)"
        let overrideURL = resourcesDirectory.appendingPathComponent(fileName)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: overrideURL.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > 0 {
            return overrideURL
        }
        return Bundle.main.url(forResource: name, withExtension: ext)
    }
}
