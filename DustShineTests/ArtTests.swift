import UIKit
import XCTest
@testable import DustShine

final class ArtTests: XCTestCase {
    func testEveryArtImageLoadsFromAppBundle() {
        func load(_ name: String) -> CGImage? {
            let image = UIImage(named: name, in: Bundle.main, compatibleWith: nil)?.cgImage
            XCTAssertNotNil(image, "Missing or unreadable asset: \(name)")
            return image
        }

        for template in RoomTemplate.all {
            for prefix in ["Room-", "Dirty-", "Thumb-", "ThumbDirty-"] {
                let name = prefix + template.id
                guard let image = load(name) else { continue }
                let thumbnail = prefix.hasPrefix("Thumb")
                XCTAssertEqual(image.width, thumbnail ? 480 : 1600, name)
                XCTAssertEqual(image.height, thumbnail ? 270 : 900, name)
            }
        }
        for name in ["Linen", "Oak", "Cloth", "Broom", "Plant", "Tulips", "Cat", "Rainbow",
                     "EmptyHouse", "SleepingDust", "PhotoDust", "ThumbDust"] {
            _ = load(name)
        }
        if let broom = load("BroomSmall") {
            XCTAssertLessThanOrEqual(max(broom.width, broom.height), 60)
        }
    }
}
