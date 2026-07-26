import Foundation
import UIKit

/// CAMetalLayer subclass used by mpv's MoltenVK output.
/// Guards against a MoltenVK workaround that momentarily sets drawableSize to 1x1,
/// which otherwise causes flicker. https://github.com/mpv-player/mpv/pull/13651
final class MetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }
}
