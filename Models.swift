import Foundation

struct Segment: Codable, Hashable {
  let start: Double
  let stop: Double
  init?(_ raw: Any?) {
    guard let object = raw as? [String: Any],
      let start = object["start"] as? Double,
      let stop = (object["stop"] ?? object["end"]) as? Double,
      start.isFinite, stop.isFinite, start >= 0, stop > start
    else { return nil }
    self.start = start
    self.stop = stop
  }
  func contains(_ time: Double) -> Bool { time >= start && time < stop }
  var rangeText: String {
    [start, stop].map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) }.joined(
      separator: " – ")
  }
}
struct Episode: Codable, Identifiable, Hashable {
  let number: Double
  let name: String
  let streams: [String: URL]
  var opening: Segment?
  var ending: Segment?
  var preview: URL?
  func skip(at time: Double) -> (label: String, target: Double)? {
    if let opening, opening.contains(time) { return ("Пропустить опенинг", opening.stop) }
    if let ending, ending.contains(time) { return ("Пропустить эндинг", ending.stop) }
    return nil
  }
  var id: String { String(number) }
  var title: String { "Серия " + number.formatted() }
  func stream(_ quality: String) -> URL? {
    streams[quality] ?? streams["1080"] ?? streams["720"] ?? streams["480"]
  }
}

struct Release: Codable, Identifiable {
  let id: Int
  let title: String
  let english: String
  let summary: String
  let poster: URL?
  let year: String
  let genres: [String]
  let count: Int
  var episodes: [Episode]
  var subtitle: String {
    ([year] + [genres.first ?? "", count > 0 ? "\(count) эп." : ""]).filter { !$0.isEmpty }.joined(
      separator: "  ·  ")
  }
  func matches(_ text: String) -> Bool {
    text.isEmpty || (title + " " + english).localizedCaseInsensitiveContains(text)
  }
}

enum Service {
  static let hosts = ["aniliberty.top", "anilibria.top", "api.anilibria.app"]
  static func url(_ value: Any?, _ host: String) -> URL? {
    guard var path = value as? String, !path.isEmpty else { return nil }
    if path.hasPrefix("//") { path = "https:" + path }
    if path.hasPrefix("/") { path = "https://" + host + path }
    guard let link = URL(string: path), link.scheme == "https", link.host != nil else { return nil }
    return link
  }
  typealias Object = [String: Any]
  static func decode(_ data: Data, host: String) throws -> [Release] {
    let json = try JSONSerialization.jsonObject(with: data)
    let root = json as? Object
    let payload = root?["data"] ?? json
    let rows = payload as? [Object] ?? [payload as? Object ?? [:]]
    var ids = Set<Int>()
    let result = rows.compactMap { row -> Release? in
      guard let id = row["id"] as? Int, let names = row["name"] as? Object,
        let title = names["main"] as? String, ids.insert(id).inserted
      else { return nil }
      let image = row["poster"] as? Object
      var episodes = [Episode]()
      for item in row["episodes"] as? [Object] ?? [] {
        guard let number = item["ordinal"] as? Double else { continue }
        var streams = [String: URL]()
        for q in ["480", "720", "1080"] { streams[q] = url(item["hls_" + q], host) }
        episodes.append(
          Episode(
            number: number, name: item["name"] as? String ?? "", streams: streams,
            opening: Segment(item["opening"]), ending: Segment(item["ending"]),
            preview: url((item["preview"] as? Object)?["src"], host)))
      }
      episodes.sort { $0.number < $1.number }
      return Release(
        id: id, title: title, english: names["english"] as? String ?? "",
        summary: row["description"] as? String ?? "",
        poster: url(image?["preview"] ?? image?["src"], host),
        year: (row["year"] as? Int)?.description ?? "",
        genres: (row["genres"] as? [Object] ?? []).compactMap { $0["name"] as? String },
        count: row["episodes_total"] as? Int ?? episodes.count, episodes: episodes)
    }
    if !rows.isEmpty && result.isEmpty { throw URLError(.cannotParseResponse) }
    return result
  }
  static func fetch(_ route: String, query: [String: String] = [:]) async throws -> [Release] {
    var failure: Error = URLError(.cannotConnectToHost)
    for host in hosts {
      try Task.checkCancellation()
      var parts = URLComponents(string: "https://" + host + "/api/v1/" + route)!
      if !query.isEmpty {
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
      }
      do {
        let (data, response) = try await URLSession.shared.data(
          for: URLRequest(url: parts.url!, timeoutInterval: 10))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
          throw URLError(.badServerResponse)
        }
        return try decode(data, host: host)
      } catch { failure = error }
    }
    throw failure
  }
}

struct ProgressRecord: Codable {
  var position = 0.0
  var completed = false
}

struct Library: Codable {
  var favorites = Set<Int>()
  var history = [Int]()
  var titles = [Int: Release]()
  var progress = [String: ProgressRecord]()
  var latest = [Release]()
  var catalog = [Release]()
  func record(_ release: Release, _ episode: Episode) -> ProgressRecord {
    progress["\(release.id):\(episode.id)"] ?? ProgressRecord()
  }
  mutating func save(_ release: Release, _ episode: Episode, _ record: ProgressRecord) {
    progress["\(release.id):\(episode.id)"] = record
    history.removeAll { $0 == release.id }
    history.insert(release.id, at: 0)
    titles[release.id] = release
  }
  mutating func favorite(_ release: Release) {
    if favorites.remove(release.id) == nil {
      favorites.insert(release.id)
      titles[release.id] = release
    } else if !history.contains(release.id) {
      titles.removeValue(forKey: release.id)
    }
  }
}

let cacheFolder = URL.cachesDirectory.appending(path: "local.AniLibrix.Native")
let libraryFile = URL.applicationSupportDirectory.appending(
  path: "local.AniLibrix.Native/library.json")
func readLibrary() -> Library {
  if let data = try? Data(contentsOf: libraryFile),
    let stored = try? JSONDecoder().decode(Library.self, from: data)
  {
    return stored
  }
  var library = Library()
  if let data = try? Data(contentsOf: cacheFolder.appending(path: "legacy.json")) {
    library.latest = (try? Service.decode(data, host: Service.hosts[0])) ?? []
  }
  return library
}
extension Library {
  mutating func removeHistory(_ id: Int) {
    history.removeAll { $0 == id }
    progress = progress.filter { !$0.key.hasPrefix("\(id):") }
    if !favorites.contains(id) { titles.removeValue(forKey: id) }
  }
}

extension Release {
  func adjacent(to current: Episode, forward: Bool) -> Episode? {
    guard let index = episodes.firstIndex(where: { $0.id == current.id }) else { return nil }
    if forward {
      return episodes.dropFirst(index + 1).first { !$0.streams.isEmpty }
    }
    return episodes.prefix(index).last { !$0.streams.isEmpty }
  }
}

func boundedTime(_ time: Double, duration: Double) -> Double {
  guard time.isFinite else { return 0 }
  return max(0, duration.isFinite && duration > 0 ? min(time, duration) : time)
}

struct OfflineJob: Codable, Identifiable {
  let id: UUID
  let series: Int
  let episode: String
  let quality: String
  var location: URL?
  var error: String?
  var done = false
  var paused = false
}
struct OfflineIndex: Codable {
  var titles = [Int: Release]()
  var jobs = [OfflineJob]()
  mutating func enqueue(_ release: Release, _ episodes: [Episode], quality: String) {
    for ep in episodes {
      guard !jobs.contains(where: { $0.series == release.id && $0.episode == ep.id }),
        let url = ep.stream(quality),
        let resolution = ep.streams.first(where: { $0.value == url })?.key
      else { continue }
      titles[release.id] = release
      jobs.append(OfflineJob(id: UUID(), series: release.id, episode: ep.id, quality: resolution))
    }
  }
  func episode(_ job: OfflineJob) -> Episode? {
    titles[job.series]?.episodes.first { $0.id == job.episode }
  }
  func job(_ release: Release, _ ep: Episode) -> OfflineJob? {
    jobs.first { $0.series == release.id && $0.episode == ep.id }
  }
}
