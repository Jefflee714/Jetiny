import Foundation

struct CompressionSettings: Sendable {
    // Image settings
    var outputImageFormat: OutputImageFormat = .jpeg
    var quality: Double = 80.0  // 0-100
    var maxWidth: Int? = nil    // nil = keep original
    var stripEXIF: Bool = false
    var svgWidth: Int = 1_024   // an SVG has no size in pixels of its own
    var iconSizes: Set<Int> = [16, 32, 48]

    // Animation settings — videos and animated images share these
    var outputVideoFormat: OutputVideoFormat = .animatedWebP
    var animationQuality: Double = 75.0  // 0-100, animated WebP only
    var frameRate: Double = 10.0  // frames per second, videos only
    var videoMaxWidth: Int? = nil

    // Watermark
    var watermark: WatermarkSettings = WatermarkSettings()

    // Performance
    var maxMemoryMB: Int = 0        // 0 = auto (system RAM * 5%)
    var maxConcurrency: Int = 0     // 0 = auto (smart detection by image size)

    // General preferences live in `CompressionPreferences` — they are persisted,
    // which does not belong in a `Sendable` value type.

    // Output
    var outputDirectoryURL: URL? = nil  // nil = same directory as source
    var addsNameSuffix: Bool = true     // false = keep the source's own name; persisted as a preference

    /// Effective memory budget in MB (auto-detect if 0)
    var effectiveMemoryMB: Int {
        if maxMemoryMB > 0 { return maxMemoryMB }
        let systemRAM = ProcessInfo.processInfo.physicalMemory
        return max(200, Int(systemRAM / (1024 * 1024)) / 20)  // 5% of system RAM, min 200MB
    }

    /// What an SVG has to be drawn at to produce these outputs. Drawing it at the
    /// final size is what keeps it sharp; nothing is scaled afterwards.
    var svgTargets: [SVGRenderer.Target] {
        if outputImageFormat == .ico {
            return IconEncoder.sizes.filter(iconSizes.contains).map { .box($0) }
        }
        guard let maxWidth, maxWidth > 0 else { return [.width(svgWidth)] }
        return [.width(min(svgWidth, maxWidth))]
    }

    /// Quality as 0.0-1.0 for Core Graphics APIs
    var qualityNormalized: CGFloat {
        CGFloat(quality / 100.0)
    }
}
