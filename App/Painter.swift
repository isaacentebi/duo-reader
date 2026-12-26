import ImagePlayground
import SwiftUI

/// The iPhone's own picture maker, opened with a scene from the book already described. A ChatGPT plan can't make pictures inside
/// another app, but the iPhone can hand the scene to your ChatGPT, or draw it itself.
final class Painter: NSObject, ImagePlaygroundViewController.Delegate {
    static let shared = Painter()
    static var able: Bool { ImagePlaygroundViewController.isAvailable || sample != nil }
    #if DEBUG
    /// The simulator can't make pictures. -paints "path to an image" stands in for one that was made.
    private static var sample: URL? { UserDefaults.standard.string(forKey: "paints").map { URL(filePath: $0) } }
    #else
    private static let sample: URL? = nil
    #endif
    private var done: (URL) -> Void = { _ in }

    func paint(_ scene: String, done: @escaping (URL) -> Void) {
        self.done = done
        if let sample = Self.sample { return done(sample) }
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
