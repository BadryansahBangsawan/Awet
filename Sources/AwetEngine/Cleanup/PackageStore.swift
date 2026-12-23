import AwetCore
import Foundation

/// Folders below the home folder that package tools fill with downloads. The scanner offers exactly these and the
/// cleaner removes nothing else of them, so the settings and installed tools beside them are never in reach.
struct PackageStore: Sendable {
    let name: String
    /// Below the home folder. `*` stands for one folder of any name.
    let place: String
    /// Commands that use it; it waits while one of them runs.
    var tools: [String] = []
    /// Only what the tool fetches again by itself, without being asked.
    var isTicked = true
    var note: String?
    var kind = JunkKind.developer
    /// Not worth a tile while it holds next to nothing.
    var isMinor = false

    var method: RemovalMethod { isTicked ? .permanent : .trash }

    static var all: [PackageStore] {
        let needsBuild = t("Bisa dipakai build lokal, jadi nggak dicentang otomatis.")
        let isModel = t("Model AI yang kamu download. Kalau dibuang, harus download lagi dari awal.")
        let isBrowser = t("Browser buat tes. Harus dipasang lagi sendiri kalau masih dipakai.")
        return [
            PackageStore(name: "Gradle", place: ".gradle/caches", tools: ["gradle"]),
            PackageStore(name: "Cargo", place: ".cargo/registry", tools: ["cargo"]),
            PackageStore(name: "Maven", place: ".m2/repository", tools: ["mvn"], isTicked: false, note: needsBuild),
            PackageStore(name: "Bun", place: ".bun/install/cache", tools: ["bun"]),
            PackageStore(name: "uv", place: ".cache/uv", tools: ["uv"]),
            PackageStore(name: "Go", place: "go/pkg/mod", tools: ["go"]),
            PackageStore(name: "Go", place: ".cache/go-build", tools: ["go"]),
            PackageStore(name: "NuGet", place: ".local/share/NuGet/http-cache", tools: ["dotnet"]),
            PackageStore(name: "NuGet", place: ".nuget/packages", tools: ["dotnet"], isTicked: false, note: needsBuild),
            PackageStore(name: "Pub", place: ".pub-cache/hosted", tools: ["dart"], isTicked: false, note: needsBuild),
            PackageStore(name: "Composer", place: ".composer/cache", tools: ["composer"]),
            PackageStore(name: "Composer", place: ".cache/composer", tools: ["composer"]),
            PackageStore(name: "RubyGems", place: ".gem/specs", tools: ["gem"]),
            PackageStore(name: "RubyGems", place: ".gem/ruby/*/cache", tools: ["gem"]),
            PackageStore(name: "RubyGems", place: ".local/share/gem/specs", tools: ["gem"]),
            PackageStore(name: "Bundler", place: ".bundle/cache", tools: ["gem"]),
            PackageStore(name: "Corepack", place: ".cache/node/corepack", tools: ["pnpm", "yarn"]),
            PackageStore(name: "pre-commit", place: ".cache/pre-commit", tools: ["pre-commit"]),
            PackageStore(name: "Deno", place: ".cache/deno", tools: ["deno"]),
            PackageStore(name: "GitHub CLI", place: ".cache/gh", tools: ["gh"], isMinor: true),
            PackageStore(name: "ripgrep VS Code", place: ".cache/vscode-ripgrep", isMinor: true),
            PackageStore(name: "Mesa", place: ".cache/mesa_shader_cache", isMinor: true),
            PackageStore(name: "Puppeteer", place: ".cache/puppeteer", isTicked: false, note: isBrowser),
            // Its folder also holds the login, so only the downloads.
            PackageStore(name: "Hugging Face", place: ".cache/huggingface/hub", isTicked: false, note: isModel, kind: .aiTools),
            PackageStore(name: "Whisper", place: ".cache/whisper", isTicked: false, note: isModel, kind: .aiTools),
            PackageStore(name: "PyTorch Hub", place: ".cache/torch/hub", isTicked: false, note: isModel, kind: .aiTools),
            PackageStore(name: "Ollama", place: ".ollama/models", tools: ["ollama"], isTicked: false, note: isModel, kind: .aiTools),
            PackageStore(name: "LM Studio", place: ".lmstudio/models", isTicked: false, note: isModel, kind: .aiTools),
        ]
    }

    /// The store at exactly this path; what is inside one does not count.
    static func at(_ path: String, home: String) -> PackageStore? {
        guard path.hasPrefix(home + "/") else { return nil }
        let parts = path.dropFirst(home.count + 1).split(separator: "/", omittingEmptySubsequences: false)
        return all.first { store in
            let wanted = store.place.split(separator: "/")
            return wanted.count == parts.count && zip(wanted, parts).allSatisfy { $0 == $1 || ($0 == "*" && !$1.isEmpty && $1 != "..") }
        }
    }

    /// Real folders only: a store moved to another disk is a link here.
    func folders(home: URL) -> [URL] {
        var found = [home]
        for part in place.split(separator: "/").map(String.init) {
            found = found.flatMap { folder in
                let names = part == "*" ? ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() : [part]
                return names.map { folder.appendingPathComponent($0, isDirectory: true) }.filter(Self.isRealFolder)
            }
        }
        return found
    }

    private static func isRealFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
