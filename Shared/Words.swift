import UIKit

extension UIFont {
    /// The app's Garamond, for places `Font.book` can't reach. Sizes are given as they look, as they are there.
    static func garamond(_ size: CGFloat) -> UIFont {
        let axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: size < 17 ? 440 : 420)]
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: "EB Garamond", .face: "Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes]), size: size * 1.19)
    }
}

nonisolated extension String {
    /// Who wrote something, in few enough words for one line.
    var writers: String {
        let people = split(separator: /\s*(?:[,;&]| and )\s*/).map(String.init).filter { !["Jr.", "Jr", "Sr.", "PhD", "MD"].contains($0) }
        return people.count > 2 ? "\(people[0]) and others" : people.joined(separator: " and ")
    }
}
