#if canImport(UIKit)
  import ImageIO
  import UIKit

  public enum ShareIcon {
    public static let pixelSide = 120
    public static let fileSizeLimit = 512 * 1024

    @concurrent
    public static func cached(forHost host: String, store: SystemStore? = .shared) async -> UIImage? {
      guard let store else { return nil }
      let file = store.faviconURL(named: SystemStore.faviconName(forHost: host))
      guard SystemStore.size(of: file).map({ $0 <= fileSizeLimit }) == true,
        let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
      else { return nil }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: pixelSide,
      ]
      guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
      return UIImage(cgImage: image)
    }
  }
#endif
