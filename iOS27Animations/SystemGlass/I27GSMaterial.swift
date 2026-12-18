import UIKit

@_cdecl("I27GSCreatePlatter")
@MainActor
public func I27GSCreatePlatter() -> UnsafeMutableRawPointer {
    let glass = I27GSGlassPlatterView(frame: .zero)
    glass.accessibilityElementsHidden = true
    return Unmanaged.passRetained(glass).toOpaque()
}

@_cdecl("I27GSCreateNavBarPlatter")
@MainActor
public func I27GSCreateNavBarPlatter() -> UnsafeMutableRawPointer {
    let glass = I27GSGlassPlatterView(frame: .zero)
    glass.useScrubbedBlur = true
    glass.accessibilityElementsHidden = true
    return Unmanaged.passRetained(glass).toOpaque()
}

@_cdecl("I27GSConfigurePlatter")
@MainActor
public func I27GSConfigurePlatter(_ pointer: UnsafeMutableRawPointer, _ radius: Double, _ transparency: Double, _ glow: Double, _ shade: Double, _ shadow: Double) {
    let glass = Unmanaged<I27GSGlassPlatterView>.fromOpaque(pointer).takeUnretainedValue()
    glass.cornerRadius = CGFloat(radius)
    glass.strengths(glow, shade, shadow)
    glass.transparency = CGFloat(transparency)
}
