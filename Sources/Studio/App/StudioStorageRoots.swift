import Foundation

enum StudioStorageRoots {
    static var applicationSupport: URL {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let argumentPath = arguments.first(where: { $0.hasPrefix("--studio-isolated-data-root=") })
            .map { String($0.dropFirst("--studio-isolated-data-root=".count)) }
        if let isolated = ProcessInfo.processInfo.environment["STUDIO_ISOLATED_DATA_ROOT"] ?? argumentPath,
           isolated.hasPrefix("/"),
           URL(fileURLWithPath: isolated).standardizedFileURL.path == isolated {
            return URL(fileURLWithPath: isolated, isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }
}
