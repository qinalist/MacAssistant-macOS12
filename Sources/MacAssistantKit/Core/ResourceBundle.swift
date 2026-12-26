import Foundation

/// 资源 bundle 解析器。
///
/// 为什么不用 `Bundle.module`：SwiftPM 生成的那个访问器在找不到
/// `<Package>_<Target>.bundle` 时会直接 `fatalError`（崩溃报告里就是
/// `closure #1 in variable initialization expression of static NSBundle.module`
/// → `_assertionFailure`）。而这个 App 的形态很特殊——`build_app.sh` 手工拼 .app，
/// 资源 bundle 被改写成 macOS 的 `X.bundle/Contents/Resources` 布局，
/// 且用户很可能把 App 放在「下载」里、被 App Translocation 复制过一次；
/// 任何一步丢了 bundle 目录，`Bundle.module` 就是必崩的开机崩溃。
///
/// 这里改成「到处找，找不到退回 `Bundle.main`，永远不崩」：
///   * 依次尝试 .app/Contents/Resources、.app/Contents、.app、可执行文件同级及上级；
///   * 精确名找不到，就扫所有 `*.bundle` 里名字以 `_<Target>.bundle` 结尾的；
///   * 再找不到，最多向下挖 4 层找同名 bundle；
///   * 最终退回 `Bundle.main`（此时 `.lproj` 仍在 Contents/Resources 里，界面文字正常，
///     只是图标类资源可能缺失——比直接崩溃好得多）。
public final class MAResourceBundle {
    public static let shared = MAResourceBundle()

    private let lock = NSLock()
    private var cache: [String: Bundle] = [:]

    private init() {}

    /// 解析某个 target 的资源 bundle（`bundleName` 形如 `MacAssistant_MacAssistantKit`）。
    public func resolve(bundleName: String) -> Bundle {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[bundleName] { return cached }
        let resolved = Self.find(bundleName: bundleName) ?? Bundle.main
        cache[bundleName] = resolved
        return resolved
    }

    // MARK: - 查找

    private static func find(bundleName: String) -> Bundle? {
        for root in searchRoots() {
            let candidate = root.appendingPathComponent(bundleName + ".bundle")
            if let bundle = Bundle(url: candidate), bundle.bundleURL.path.hasSuffix(".bundle") {
                return bundle
            }
        }

        // 精确名落空：按「_<Target>.bundle」后缀模糊匹配（防止包名/前缀被改过）
        let suffix = "_" + (bundleName.split(separator: "_").last.map(String.init) ?? bundleName) + ".bundle"
        for root in searchRoots() {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for item in items where item.pathExtension == "bundle" && item.lastPathComponent.hasSuffix(suffix) {
                if let bundle = Bundle(url: item) { return bundle }
            }
        }

        // 再落空：向下浅挖（解压工具把 .app 结构拆平的情况）
        for root in searchRoots() where FileManager.default.fileExists(atPath: root.path) {
            if let found = deepFind(bundleName: bundleName, in: root, depth: 0) { return found }
        }
        return nil
    }

    private static func deepFind(bundleName: String, in directory: URL, depth: Int) -> Bundle? {
        guard depth <= 4 else { return nil }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }

        for item in items {
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDirectory else { continue }
            if item.lastPathComponent == bundleName + ".bundle" || item.pathExtension == "bundle" {
                if item.lastPathComponent == bundleName + ".bundle", let bundle = Bundle(url: item) {
                    return bundle
                }
                continue
            }
            if let found = deepFind(bundleName: bundleName, in: item, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func searchRoots() -> [URL] {
        var roots: [URL] = []
        let main = Bundle.main
        func add(_ url: URL?) {
            guard let url else { return }
            let standardized = url.standardizedFileURL
            if !roots.contains(standardized) { roots.append(standardized) }
        }

        add(main.resourceURL)
        add(main.bundleURL)
        add(main.bundleURL.appendingPathComponent("Contents"))
        add(main.bundleURL.appendingPathComponent("Contents/Resources"))
        add(main.bundleURL.appendingPathComponent("Contents/MacOS"))

        // 「裸 SwiftPM 运行产物」形态：可执行文件旁边就是 .bundle
        if let executable = Bundle.main.executableURL {
            let directory = executable.deletingLastPathComponent()
            add(directory)
            add(directory.appendingPathComponent(".."))
            add(directory.appendingPathComponent("../Resources"))
            add(directory.appendingPathComponent("../../Resources"))
        }

        add(Bundle(for: MAResourceBundleToken.self).resourceURL)
        add(Bundle(for: MAResourceBundleToken.self).bundleURL)
        return roots
    }
}

private final class MAResourceBundleToken {}

public extension Bundle {
    /// App target（`MacAssistant`）的资源 bundle，等价于 `Bundle.module` 但不会崩。
    static var maAppResources: Bundle {
        MAResourceBundle.shared.resolve(bundleName: "MacAssistant_MacAssistant")
    }

    /// Kit target（`MacAssistantKit`）的资源 bundle，等价于 `Bundle.module` 但不会崩。
    static var maKitResources: Bundle {
        MAResourceBundle.shared.resolve(bundleName: "MacAssistant_MacAssistantKit")
    }
}
