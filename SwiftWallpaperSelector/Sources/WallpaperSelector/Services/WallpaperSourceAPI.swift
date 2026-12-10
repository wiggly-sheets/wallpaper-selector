import Foundation

/// The requests and the parsing of the sources.
///
/// The functions are pure, so a test can feed a recorded payload.
enum WallpaperSourceAPI {
    static let userAgent =
        "WallpaperSelector/1.2 (macOS; https://github.com/wiggly-sheets/wallpaper-selector)"

    /// The media types that match the extensions the app can discover.
    static let supportedImageContentTypes: Set<String> = [
        "image/jpeg", "image/jpg", "image/png", "image/webp"
    ]

    static func requests(
        for source: WallpaperSource,
        count: Int,
        now: Date = Date()
    ) -> [WallpaperSourceRequest] {
        switch source {
        case .wallhaven:
            guard let url = wallhavenURL() else { return [] }
            return [WallpaperSourceRequest(
                request: request(url: url),
                parse: { try wallhavenWallpapers(from: $0) }
            )]
        case .bingDaily:
            guard let url = bingURL(count: count) else { return [] }
            return [WallpaperSourceRequest(
                request: request(url: url),
                parse: { try bingWallpapers(from: $0) }
            )]
        case .wikimedia:
            return wikimediaRequests(count: count, now: now)
        }
    }

    // MARK: - Wallhaven

    static func wallhavenURL() -> URL? {
        guard var components = URLComponents(string: "https://wallhaven.cc/api/v1/search") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "sorting", value: "random"),
            URLQueryItem(name: "atleast", value: "1920x1080"),
            URLQueryItem(name: "ratios", value: "16x9"),
            URLQueryItem(name: "categories", value: "100"),
            URLQueryItem(name: "purity", value: "100")
        ]
        return components.url
    }

    static func wallhavenWallpapers(from data: Data) throws -> [RemoteWallpaper] {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Thumbs: Decodable {
                    let large: String?
                }

                let id: String?
                let path: String?
                let fileType: String?
                let thumbs: Thumbs?

                enum CodingKeys: String, CodingKey {
                    case id, path, thumbs
                    case fileType = "file_type"
                }
            }

            let data: [Item]?
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw WallpaperDownloadError.invalidResponse(.wallhaven)
        }

        return (response.data ?? []).compactMap { item in
            guard let id = item.id, let url = item.path.flatMap(URL.init(string:)) else { return nil }
            guard let fileExtension = imageExtension(forFileType: item.fileType, fallbackURL: url) else {
                return nil
            }
            return RemoteWallpaper(
                source: .wallhaven,
                fileName: "wallhaven-\(id).\(fileExtension)",
                imageURL: url,
                thumbnailURL: item.thumbs?.large.flatMap(URL.init(string:))
            )
        }
    }

    // MARK: - Bing

    /// The archive holds eight days at most.
    private static let bingDayCount = 8

    static func bingURL(count: Int) -> URL? {
        guard var components = URLComponents(string: "https://www.bing.com/HPImageArchive.aspx") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "format", value: "js"),
            URLQueryItem(name: "n", value: String(min(max(count, 1), bingDayCount))),
            URLQueryItem(name: "mkt", value: "en-US")
        ]
        return components.url
    }

    static func bingWallpapers(from data: Data) throws -> [RemoteWallpaper] {
        struct Response: Decodable {
            struct Image: Decodable {
                let startdate: String?
                let urlbase: String?
            }

            let images: [Image]?
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw WallpaperDownloadError.invalidResponse(.bingDaily)
        }

        return (response.images ?? []).compactMap { image in
            guard let startdate = image.startdate, let urlbase = image.urlbase else { return nil }
            // The archive reports 1920x1080; the UHD variant is 3840x2160.
            guard let url = URL(string: "https://www.bing.com\(urlbase)_UHD.jpg") else { return nil }
            return RemoteWallpaper(
                source: .bingDaily,
                fileName: "bing-\(startdate).jpg",
                imageURL: url,
                thumbnailURL: URL(string: "https://www.bing.com\(urlbase)_400x240.jpg")
            )
        }
    }

    // MARK: - Wikimedia

    static func wikimediaRequests(count: Int, now: Date = Date()) -> [WallpaperSourceRequest] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current

        let pathFormatter = DateFormatter()
        pathFormatter.locale = Locale(identifier: "en_US_POSIX")
        pathFormatter.timeZone = calendar.timeZone
        pathFormatter.dateFormat = "yyyy/MM/dd"

        let labelFormatter = DateFormatter()
        labelFormatter.locale = Locale(identifier: "en_US_POSIX")
        labelFormatter.timeZone = calendar.timeZone
        labelFormatter.dateFormat = "yyyy-MM-dd"

        return (0..<max(count, 1)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  let url = URL(string: "https://api.wikimedia.org/feed/v1/wikipedia/en/featured/"
                                + pathFormatter.string(from: day))
            else { return nil }
            let dayLabel = labelFormatter.string(from: day)
            return WallpaperSourceRequest(
                request: request(url: url),
                parse: { try wikimediaWallpapers(from: $0, dayLabel: dayLabel) }
            )
        }
    }

    private static func wikimediaWallpapers(from data: Data, dayLabel: String) throws -> [RemoteWallpaper] {
        struct Response: Decodable {
            struct SizedSource: Decodable {
                let source: String?
                let width: Int?
                let height: Int?
            }

            struct Image: Decodable {
                let image: SizedSource?
                let thumbnail: SizedSource?
            }

            let image: Image?
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw WallpaperDownloadError.invalidResponse(.wikimedia)
        }

        guard let sized = response.image?.image,
              let source = sized.source,
              let url = URL(string: source),
              let fileExtension = imageExtension(fallbackURL: url)
        else { return [] }

        // A portrait image makes a poor desktop wallpaper.
        if let width = sized.width, let height = sized.height, width <= height { return [] }

        return [RemoteWallpaper(
            source: .wikimedia,
            fileName: "wikimedia-\(dayLabel).\(fileExtension)",
            imageURL: url,
            thumbnailURL: response.image?.thumbnail?.source.flatMap(URL.init(string:))
        )]
    }

    // MARK: - Shared

    static func request(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func imageExtension(forFileType fileType: String?, fallbackURL: URL) -> String? {
        if let fileType = fileType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !fileType.isEmpty {
            switch fileType {
            case "image/jpeg", "image/jpg":
                return "jpg"
            case "image/png":
                return "png"
            case "image/webp":
                return "webp"
            default:
                return nil
            }
        }
        return imageExtension(fallbackURL: fallbackURL)
    }

    private static func imageExtension(fallbackURL: URL) -> String? {
        let candidate = fallbackURL.pathExtension.lowercased()
        guard ImageDiscoveryService.imageExtensions.contains(candidate) else { return nil }
        return candidate
    }

}
