import Foundation

extension Bundle {
    static var module: Bundle {
        if let resources = NGBundleResources() {
            return resources
        }
        if let tabResources = Bundle.I27TBresourceBundle {
            return tabResources
        }
        preconditionFailure("TheseusSwitch resource bundle is missing")
    }
}

/// Shared Metal and CADisplayLink engine reused by both SwitchFeature and TabBarFeature
/// inside iOS2627Anims.dylib (identical TheseusShaders.metal), avoiding duplicate
/// MTLCommandQueue, MTLLibrary, pipeline states, event listeners, and CADisplayLink instances.
enum I27SharedTheseusEngine {
    typealias SharedContext = MetalContext
    static var metalContext: SharedContext? { MetalContext.shared }
    static var displayLinkDriver: DisplayLinkDriver { DisplayLinkDriver.shared }
}
