// Game file import on the device: shown by main.cpp (m2_ios_import_game) when Documents/game has no pc/mafia2.exe.
// The user picks the game folder in the Files app (pc/, edit/, physx/ - apple/assemble-game.sh prepares it on a Mac
// from a Steam Classic or GOG install); it is copied into the app, checked, and its build is identified from
// re/builds.txt. The Steam Classic build is imported like any other, but it does not start natively: its entry point
// needs the Steam client for Windows (Steam's DRM), which the port does not emulate or bypass.
import CryptoKit
import UIKit
import UniformTypeIdentifiers

/// Known builds of pc/mafia2.exe (re/builds.txt).
private let knownBuilds: [String: (name: String, runs: Bool)] = [
    "31139a089d4bb61f4e777302c38dc7907dccbed3df4b8ca48b1ca93495cd542a": ("GOG (DRM-free)", true),
    "16c79a3be483e582719e43d7b451e887e89414be81ca7ecfc0536dd8185e6c2f": ("GOG (Galaxy release, DRM-free)", true),
    "3d8b5c505f81e7daebcc8726bfbe00e5c26649bd54ee78ef164c5f26d02d2abd": ("Steam Classic", false),
]

/// Files the host opens before the game's own loading starts (kernel32.cpp PhysxDir: game/physx on iOS).
private let requiredFiles = ["pc/mafia2.exe", "pc/sds", "edit", "physx/PhysXCore_283.dll", "physx/NxCooking_283.dll",
                             "physx/APEX_release.dll", "physx/APEX_Clothing.dll", "physx/APEX_Destructible.dll",
                             "physx/APEX_Emitter.dll", "physx/APEX_IOFX.dll", "physx/APEX_Particles.dll"]

func missingGameFiles(in dir: URL) -> [String] {
    requiredFiles.filter { !FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
}

func sha256(of url: URL) -> String? {
    guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? h.close() }
    var hasher = SHA256()
    while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

final class GameImportController: UIViewController, UIDocumentPickerDelegate {
    let gameDir: URL
    var finished = false
    private let text = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let button = UIButton(type: .system)

    init(gameDir: URL) {
        self.gameDir = gameDir
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        text.numberOfLines = 0
        text.textColor = .white
        text.font = .systemFont(ofSize: 15)
        text.textAlignment = .center
        button.titleLabel?.font = .boldSystemFont(ofSize: 17)
        button.addTarget(self, action: #selector(choose), for: .touchUpInside)
        progress.isHidden = true
        let stack = UIStackView(arrangedSubviews: [text, progress, button])
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        showIntro()
    }

    private func showIntro() {
        let missing = missingGameFiles(in: gameDir)
        text.text = """
            Mafia II — game files

            Choose the folder with your own copy of the game: pc, edit and physx \
            (on a Mac, apple/assemble-game.sh prepares it from a Steam Classic or GOG install).

            Missing now: \(missing.joined(separator: ", "))
            """
        button.setTitle("Choose game folder…", for: .normal)
    }

    @objc private func choose() {
        if button.title(for: .normal) == "Continue" {
            finished = true
            return
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let src = urls.first else { return }
        button.isEnabled = false
        progress.isHidden = false
        progress.progress = 0
        text.text = "Copying \(src.lastPathComponent)…"
        let dst = gameDir
        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            let result = Self.copyTree(from: src, to: dst) { done in
                DispatchQueue.main.async { self.progress.progress = Float(done) }
            }
            DispatchQueue.main.async { self.finishCopy(error: result) }
        }
    }

    /// Copies the folder's contents (pc/, edit/, physx/...) into the game folder, file by file, with progress.
    /// Picking the app's own game folder (it shows in the Files app) copies nothing: the files are already there. A file
    /// already present is replaced only after its new copy is complete, so a failed copy never loses the old one.
    private static func copyTree(from src: URL, to dst: URL, progress: @escaping (Double) -> Void) -> String? {
        let fm = FileManager.default
        let srcPath = src.resolvingSymlinksInPath().standardizedFileURL.path
        let dstPath = dst.resolvingSymlinksInPath().standardizedFileURL.path
        if srcPath == dstPath || srcPath.hasPrefix(dstPath + "/") || dstPath.hasPrefix(srcPath + "/") {
            progress(1)
            return nil
        }
        // Files from a file provider (iCloud Drive, a USB drive) are made available through a coordinated read.
        var coordinated: String?
        var failure: String?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: nil) { url in
            coordinated = url.path
            failure = copyFiles(from: url, to: dst, progress: progress)
        }
        return coordinated == nil ? "cannot read \(src.lastPathComponent)" : failure
    }

    private static func copyFiles(from src: URL, to dst: URL, progress: @escaping (Double) -> Void) -> String? {
        let fm = FileManager.default
        guard let walk = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else {
            return "cannot read \(src.path)"
        }
        var files: [(URL, Int)] = []
        for case let url as URL in walk {
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if v?.isDirectory != true { files.append((url, v?.fileSize ?? 0)) }
        }
        let total = max(1, files.reduce(0) { $0 + $1.1 })
        var done = 0
        let base = src.standardizedFileURL.path
        for (url, size) in files {
            let rel = String(url.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: ["/"])
            let to = dst.appendingPathComponent(rel)
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: to.path) {
                    let tmp = to.deletingLastPathComponent().appendingPathComponent(".import-" + to.lastPathComponent)
                    try? fm.removeItem(at: tmp)
                    try fm.copyItem(at: url, to: tmp)
                    _ = try fm.replaceItemAt(to, withItemAt: tmp)
                } else {
                    try fm.copyItem(at: url, to: to)
                }
            } catch {
                return "\(rel): \(error.localizedDescription)"
            }
            done += size
            progress(Double(done) / Double(total))
        }
        return nil
    }

    private func finishCopy(error: String?) {
        button.isEnabled = true
        progress.isHidden = true
        if let error {
            text.text = "Copy failed: \(error)"
            button.setTitle("Choose game folder…", for: .normal)
            return
        }
        let missing = missingGameFiles(in: gameDir)
        if !missing.isEmpty {
            text.text = "The folder is incomplete. Missing: \(missing.joined(separator: ", "))"
            button.setTitle("Choose game folder…", for: .normal)
            return
        }
        let hash = sha256(of: gameDir.appendingPathComponent("pc/mafia2.exe")) ?? "?"
        if let build = knownBuilds[hash] {
            text.text = build.runs
                ? "Imported: \(build.name). Ready to start."
                : "Imported: \(build.name).\n\nThis build cannot start natively: its mafia2.exe first runs Steam's DRM " +
                  "check, which needs the Steam client for Windows. The port does not bypass it. Add the DRM-free " +
                  "GOG mafia2.exe to start the game; the Steam data files are used as they are."
        } else {
            text.text = "Imported, but this mafia2.exe is an unknown build (sha256 \(hash.prefix(16))…)."
        }
        button.setTitle("Continue", for: .normal)
    }
}

/// Called by main.cpp before the game starts when pc/mafia2.exe is missing. Shows the import screen on its own window
/// (SDL has not created one yet) and runs the main run loop until the user continues. Returns 1 if files were imported.
@_cdecl("m2_ios_import_game")
public func m2IosImportGame(_ path: UnsafePointer<CChar>) -> Int32 {
    let dir = URL(fileURLWithPath: String(cString: path))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var scene: UIWindowScene?
    for _ in 0..<500 where scene == nil {
        scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if scene == nil { CFRunLoopRunInMode(.defaultMode, 0.01, true) }
    }
    guard let scene else { return 0 }
    let window = UIWindow(windowScene: scene)
    let controller = GameImportController(gameDir: dir)
    window.rootViewController = controller
    window.makeKeyAndVisible()
    while !controller.finished { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
    window.isHidden = true
    return missingGameFiles(in: dir).isEmpty ? 1 : 0
}
