import Foundation

// Stacky: layers cut from one reference sheet and animated with transforms.
// The art is baked into PNG parts and a manifest under assets/skins/<id>; the
// Christmas costume is the same sheet baked with the costume on.
struct StackySkin: Skin {
    static let plainID = "stacky"
    static let christmasID = "stacky-christmas"

    let id: String
    let displayName: String

    init(id: String = plainID, displayName: String = "Stacky") {
        self.id = id
        self.displayName = displayName
    }
}

extension StackySkin: LayeredSkin {
    @MainActor func makeRig(size: CGSize, backing: CGFloat) -> SkinRig {
        StackyRig(size: size, backing: backing, assets: BakedRig.bundled(id), name: id)
    }
}

// The bake records each group's CSS keyframes as samples, so the rig adds no
// motion code of its own.
@MainActor
final class StackyRig: BakedRig {
    init(size: CGSize, backing: CGFloat, assets: URL, name: String) {
        super.init(size: size, backing: backing, assets: assets, name: name, fallbackBox: [0, 0, 860, 922])
    }
}
