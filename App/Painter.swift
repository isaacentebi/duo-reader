import ImagePlayground
import SwiftUI

/// Draws a scene from the book. With an OpenAI key it's drawn here, by their picture model. A ChatGPT plan can't be used for
/// pictures inside another app, so without a key it's the iPhone's own picture maker that opens on the scene.
final class Painter: NSObject, ImagePlaygroundViewController.Delegate {
    static let shared = Painter()
    static var draws: Bool { Accounts.shared.openAIKey != nil || sample != nil }
    static var able: Bool { draws || ImagePlaygroundViewController.isAvailable }
    #if DEBUG
    /// -paints "path to an image" stands in for one that was drawn.
    private static var sample: URL? { UserDefaults.standard.string(forKey: "paints").map { URL(filePath: $0) } }
    #else
    private static let sample: URL? = nil
    #endif
    private var done: (URL) -> Void = { _ in }

    /// A picture of the scene, as a JPEG.
    static func draw(_ scene: String) async throws -> Data {
        if let sample { try await Task.sleep(for: .seconds(4)); return try Data(contentsOf: sample) }
        guard let key = Accounts.shared.openAIKey else { throw BrainError("Add an OpenAI key in Settings.") }
        let made = try await OpenAI.ask("images/generations", key, ["model": "gpt-image-2.6-flare", "prompt": scene, "size": "1536x1024", "quality": "high", "output_format": "jpeg"])
        guard let picture = ((made["data"] as? [JSON])?.first?["b64_json"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw BrainError("The picture didn’t come through.") }
        return picture
    }

    func open(_ scene: String, done: @escaping (URL) -> Void) {
        self.done = done
        let easel = ImagePlaygroundViewController()
        easel.concepts = [.text(scene)]
        easel.allowedGenerationStyles = [.externalProvider, .any, .illustration, .sketch, .animation]
        easel.selectedGenerationStyle = .externalProvider
        // It's a scene from a book, so nobody from your photos is in it.
        easel.options.personalization = .disabled
        easel.options.sizeSpecification = .closest(to: CGSize(width: 4, height: 3))
        easel.delegate = self
        UIApplication.shared.top?.present(easel, animated: true)
    }
    func imagePlaygroundViewController(_ easel: ImagePlaygroundViewController, didCreateImageAt url: URL) { done(url); easel.dismiss(animated: true) }
    func imagePlaygroundViewControllerDidCancel(_ easel: ImagePlaygroundViewController) { easel.dismiss(animated: true) }
}

extension UIApplication {
    /// Whatever is on top now. Only that can show something else.
    var top: UIViewController? {
        var top = connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
