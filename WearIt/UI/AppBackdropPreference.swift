//
//  AppBackdropPreference.swift
//  WearIt
//
//  User-selectable app backdrop + blur amount so liquid glass can float over it.
//

import SwiftUI
import UIKit
import CoreImage

enum AppBackdropPreset: String, CaseIterable, Identifiable {
    case system
    case softSky
    case warmSand
    case mistForest
    case duskRose
    case slate
    case photo

    var id: String { rawValue }

    var titleKey: LocalizedStringResource {
        switch self {
        case .system: return "backdrop_system"
        case .softSky: return "backdrop_soft_sky"
        case .warmSand: return "backdrop_warm_sand"
        case .mistForest: return "backdrop_mist_forest"
        case .duskRose: return "backdrop_dusk_rose"
        case .slate: return "backdrop_slate"
        case .photo: return "backdrop_photo"
        }
    }

    /// A neutral system canvas or a restrained tint, with separate dark palettes.
    /// Wallpaper selection never overrides the device's appearance preference.
    func colors(for colorScheme: ColorScheme) -> [Color] {
        let dark = colorScheme == .dark
        switch self {
        case .system, .photo:
            return [DS.Surface.canvas, DS.Surface.canvas]
        case .softSky:
            if dark {
                return [Color(red: 0.05, green: 0.07, blue: 0.10), Color(red: 0.08, green: 0.10, blue: 0.13)]
            }
            return [Color(red: 0.92, green: 0.95, blue: 0.98), Color(red: 0.97, green: 0.97, blue: 0.98)]
        case .warmSand:
            if dark {
                return [Color(red: 0.09, green: 0.08, blue: 0.07), Color(red: 0.12, green: 0.10, blue: 0.08)]
            }
            return [Color(red: 0.98, green: 0.96, blue: 0.93), Color(red: 0.96, green: 0.94, blue: 0.90)]
        case .mistForest:
            if dark {
                return [Color(red: 0.05, green: 0.08, blue: 0.07), Color(red: 0.08, green: 0.11, blue: 0.09)]
            }
            return [Color(red: 0.92, green: 0.96, blue: 0.93), Color(red: 0.96, green: 0.97, blue: 0.94)]
        case .duskRose:
            if dark {
                return [Color(red: 0.09, green: 0.06, blue: 0.08), Color(red: 0.12, green: 0.08, blue: 0.10)]
            }
            return [Color(red: 0.98, green: 0.94, blue: 0.95), Color(red: 0.97, green: 0.95, blue: 0.94)]
        case .slate:
            if dark {
                return [Color(red: 0.06, green: 0.07, blue: 0.08), Color(red: 0.10, green: 0.11, blue: 0.13)]
            }
            return [Color(red: 0.92, green: 0.94, blue: 0.96), Color(red: 0.96, green: 0.97, blue: 0.98)]
        }
    }

    var ambientHues: [CGFloat] {
        switch self {
        case .system: return [210 / 360, 215 / 360, 220 / 360, 210 / 360]
        case .softSky: return [208 / 360, 200 / 360, 45 / 360, 220 / 360]
        case .warmSand: return [35 / 360, 28 / 360, 18 / 360, 42 / 360]
        case .mistForest: return [130 / 360, 145 / 360, 95 / 360, 160 / 360]
        case .duskRose: return [340 / 360, 15 / 360, 300 / 360, 20 / 360]
        case .slate: return [210 / 360, 220 / 360, 200 / 360, 230 / 360]
        case .photo: return [208 / 360, 315 / 360, 45 / 360, 280 / 360]
        }
    }
}

enum AppBackdropKeys {
    static let preset = "appBackdropPreset"
    static let customImagePath = "appBackdropCustomImagePath"
    /// 0...1 — mapped to blur radius in `LiquidGlassBackdrop`.
    static let blurAmount = "appBackdropBlurAmount"
    /// Legacy wallpaper metadata; it no longer selects the app's appearance.
    static let customImageIsDark = "appBackdropCustomImageIsDark"
}

enum AppBackdropBlur {
    /// Default: light blur so the image stays readable under glass.
    static let defaultAmount: Double = 0.35
    static let minRadius: CGFloat = 0
    static let maxRadius: CGFloat = 24

    static func radius(for amount: Double) -> CGFloat {
        let t = min(max(amount, 0), 1)
        return minRadius + CGFloat(t) * (maxRadius - minRadius)
    }

    static func scale(for amount: Double) -> CGFloat {
        let t = min(max(amount, 0), 1)
        return 1.0 + CGFloat(t) * 0.10
    }

    static func veilOpacity(for amount: Double) -> Double {
        0.03 + min(max(amount, 0), 1) * 0.08
    }

    static func ambientOpacity(for amount: Double) -> Double {
        0.18 + min(max(amount, 0), 1) * 0.40
    }
}

enum AppBackdropStore {
    /// Threshold below which a wallpaper is considered dark.
    static let darkLuminanceThreshold: Double = 0.5

    /// Average relative luminance in 0...1. Returns nil if analysis fails.
    static func averageLuminance(of image: UIImage) -> Double? {
        guard let cg = image.cgImage else { return nil }
        let ciImage = CIImage(cgImage: cg)
        let extent = ciImage.extent
        guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return nil }

        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        context.render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )
        let r = Double(pixel[0]) / 255.0
        let g = Double(pixel[1]) / 255.0
        let b = Double(pixel[2]) / 255.0
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func saveCustomImage(_ image: UIImage) -> String? {
        let prepared = image.resized(toMaxDimension: 1600)
        guard let data = prepared.jpegData(compressionQuality: 0.82) else { return nil }
        do {
            if let old = UserDefaults.standard.string(forKey: AppBackdropKeys.customImagePath) {
                ImageStore.delete(path: old)
            }
            let path = try ImageStore.save(data: data, preferredExt: "jpg")
            UserDefaults.standard.set(path, forKey: AppBackdropKeys.customImagePath)
            UserDefaults.standard.set(AppBackdropPreset.photo.rawValue, forKey: AppBackdropKeys.preset)
            let isDark = (averageLuminance(of: prepared) ?? 1.0) < darkLuminanceThreshold
            UserDefaults.standard.set(isDark, forKey: AppBackdropKeys.customImageIsDark)
            return path
        } catch {
            return nil
        }
    }

    static func clearCustomImage() {
        if let old = UserDefaults.standard.string(forKey: AppBackdropKeys.customImagePath) {
            ImageStore.delete(path: old)
        }
        UserDefaults.standard.removeObject(forKey: AppBackdropKeys.customImagePath)
        UserDefaults.standard.removeObject(forKey: AppBackdropKeys.customImageIsDark)
    }

    static func loadCustomImage() -> UIImage? {
        guard let path = UserDefaults.standard.string(forKey: AppBackdropKeys.customImagePath) else {
            return nil
        }
        return ImageStore.loadImage(path: path)
    }
}

// MARK: - Transparent UIKit hosts

private struct ClearHostingBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = ClearHostView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isOpaque = false
        // Clear once on attach — do not re-walk the hierarchy every SwiftUI update.
        DispatchQueue.main.async { Self.clear(from: view) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // Intentionally empty: repeated clears during scroll cause main-thread jank.
    }

    private static func clear(from view: UIView) {
        var node: UIView? = view
        while let current = node, !(current is UIWindow) {
            current.backgroundColor = .clear
            current.isOpaque = false
            node = current.superview
        }
        var responder: UIResponder? = view
        while let current = responder {
            if let vc = current as? UIViewController {
                vc.view.backgroundColor = .clear
                vc.view.isOpaque = false
                if let nav = vc.navigationController {
                    nav.view.backgroundColor = .clear
                    nav.view.isOpaque = false
                    nav.navigationBar.isTranslucent = true
                    nav.navigationBar.backgroundColor = .clear
                }
                if let tab = vc.tabBarController {
                    tab.view.backgroundColor = .clear
                    tab.view.isOpaque = false
                    tab.tabBar.isTranslucent = true
                    tab.tabBar.backgroundColor = .clear
                    tab.tabBar.barTintColor = .clear
                }
            }
            responder = current.next
        }
    }
}

/// Keeps the window solid. With everything up to and including the window clear, only the
/// wallpaper was drawn between the cards, and it lets touches through: a drag that started there
/// didn't scroll any screen. Black is what a clear window already looks like.
private final class ClearHostView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return }
        if window.backgroundColor != .black {
            window.backgroundColor = .black
            window.isOpaque = true
        }
        #if DEBUG
        TouchProbe.attach(to: window)
        #endif
    }
}

extension View {
    /// Full-bleed backdrop chrome: no opaque nav/tab material bars.
    func withLocalAppBackdrop() -> some View {
        background { ClearHostingBackground() }
            .scrollContentBackground(.hidden)
            // Keep title/buttons; hide the bar fill so wallpaper continues edge-to-edge.
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .tabBar)
    }

    /// Paints backdrop behind this screen without breaking safe-area layout.
    /// IMPORTANT: use `.background`, not a ZStack — a ZStack + ignoresSafeArea
    /// expands content under the status bar / home indicator.
    func withLocalAppBackdropPainted() -> some View {
        self
            .background {
                LiquidGlassBackdrop()
                    .clipped()
                    .ignoresSafeArea()
            }
            .withLocalAppBackdrop()
    }
}
