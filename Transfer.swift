import AVFoundation
import Foundation

struct DownloadFailure: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
struct Playlist {
  let parts: [URL]
  let seconds: Double
  init(_ text: String, base: URL) throws {
    let rows = text.components(separatedBy: .newlines).map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }.filter { !$0.isEmpty }
    guard rows.first == "#EXTM3U", rows.contains("#EXT-X-ENDLIST"),
      !rows.contains(where: {
        $0.hasPrefix("#EXT-X-KEY") || $0.hasPrefix("#EXT-X-MAP") || $0.hasPrefix("#EXT-X-BYTERANGE")
          || $0.hasPrefix("#EXT-X-STREAM-INF")
      })
    else { throw DownloadFailure("Этот формат потока не поддерживает загрузку.") }
    let durations = rows.filter { $0.hasPrefix("#EXTINF:") }.compactMap {
      Double($0.dropFirst(8).prefix { $0 != "," })
    }
    parts = try rows.filter { !$0.hasPrefix("#") }.map {
      guard let url = URL(string: $0, relativeTo: base)?.absoluteURL, url.scheme == "https",
        url.host != nil
      else { throw URLError(.badURL) }
      return url
    }
    seconds = durations.reduce(0, +)
    guard parts.count == durations.count, !parts.isEmpty, seconds.isFinite, seconds > 0 else {
      throw URLError(.cannotParseResponse)
    }
  }
}
struct TransferProgress: Sendable {
  let fraction: Double
  let bytes: Int64
  let status: String
}

enum Transfer {
  static let home = URL.moviesDirectory.appending(path: "AniLibrix")
  static func folder(_ id: UUID) -> URL { home.appending(path: id.uuidString) }
  static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpMaximumConnectionsPerHost = 1
    config.timeoutIntervalForRequest = 30
    return URLSession(configuration: config)
  }()
  static func get(_ url: URL, waiting: @Sendable (Int) async -> Void) async throws -> (Data, URL) {
    for attempt in 0...3 {
      try Task.checkCancellation()
      let (data, response) = try await session.data(from: url)
      guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
      if http.statusCode == 200 && !data.isEmpty { return (data, response.url ?? url) }
      if [429, 503, 502, 504].contains(http.statusCode), attempt < 3 {
        let header = http.value(forHTTPHeaderField: "Retry-After") ?? ""
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let delay = max(
          10 << attempt,
          Int(header) ?? Int((fmt.date(from: header)?.timeIntervalSinceNow ?? 0).rounded(.up)))
        await waiting(delay)
        try await Task.sleep(for: .seconds(delay))
      } else {
        throw DownloadFailure("Сервер вернул HTTP \(http.statusCode). Повторите позже.")
      }
    }
    throw URLError(.badServerResponse)
  }
  static func fetch(
    _ job: OfflineJob, source: URL, update: @Sendable (TransferProgress) async -> Void
  ) async throws -> URL {
    let fm = FileManager.default
    let folder = folder(job.id)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let name = "AniLibrix-\(job.series)-E\(job.episode)-\(job.quality)p.mp4"
    let output = folder.appending(path: name)
    if fm.fileExists(atPath: output.path) { return output }
    let candidates = [
      "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg",
      "/Applications/Downie 4.app/Contents/Resources/ffmpeg",
    ]
    guard let ffmpeg = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
      throw DownloadFailure("Для сохранения MP4 требуется FFmpeg.")
    }
    let (manifest, base) = try await get(source) { delay in
      await update(.init(fraction: 0, bytes: 0, status: "Пауза сервера · " + String(delay) + " с"))
    }
    let list = try Playlist(String(decoding: manifest, as: UTF8.self), base: base)
    let checkpoint = folder.appending(path: "progress.json")
    let raw = folder.appending(path: "video.ts")
    let temp = folder.appending(path: "partial.mp4")
    if !fm.fileExists(atPath: raw.path) { fm.createFile(atPath: raw.path, contents: nil) }
    let file = try FileHandle(forWritingTo: raw)
    defer { try? file.close() }
    var offset: Int64 = 0
    var first = 0
    if let data = try? Data(contentsOf: checkpoint),
      let saved = try? JSONDecoder().decode([Int64].self, from: data),
      saved.count == 4, saved[0] == list.parts.count, saved[1] == Int64(list.seconds * 1000),
      saved[2] >= 0, saved[2] <= list.parts.count,
      saved[3] >= 0, try file.seekToEnd() >= UInt64(saved[3])
    {
      first = Int(saved[2])
      offset = saved[3]
    }
    try file.truncate(atOffset: UInt64(offset))
    try file.seek(toOffset: UInt64(offset))
    for i in first..<list.parts.count {
      let fraction = Double(i) / Double(list.parts.count)
      let size = offset
      await update(.init(fraction: fraction, bytes: size, status: ""))
      try await Task.sleep(for: .milliseconds(500))
      let (part, _) = try await get(list.parts[i]) { delay in
        await update(
          .init(fraction: fraction, bytes: size, status: "Пауза сервера · " + String(delay) + " с"))
      }
      try Task.checkCancellation()
      guard part.count >= 188, part.first == 0x47 else {
        throw DownloadFailure("Неподдерживаемый фрагмент видео.")
      }
      try file.write(contentsOf: part)
      offset += Int64(part.count)
      try JSONEncoder().encode([
        Int64(list.parts.count), Int64(list.seconds * 1000), Int64(i + 1), offset,
      ]).write(to: checkpoint, options: .atomic)
    }
    try file.synchronize()
    try Task.checkCancellation()
    await update(.init(fraction: 1, bytes: offset, status: "Сохранение MP4"))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: ffmpeg)
    process.arguments = [
      "-nostdin", "-loglevel", "error", "-y", "-protocol_whitelist", "file", "-f", "mpegts", "-i",
      raw.path, "-map", "0:v:0", "-map", "0:a:0?", "-c", "copy", "-movflags", "+faststart",
      temp.path,
    ]
    process.standardError = FileHandle.nullDevice
    try process.run()
    while process.isRunning {
      if Task.isCancelled {
        process.terminate()
        throw CancellationError()
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    guard process.terminationStatus == 0 else { throw DownloadFailure("Не удалось сохранить MP4.") }
    let asset = AVURLAsset(url: temp)
    guard try await asset.load(.isPlayable),
      try await asset.load(.duration).seconds >= list.seconds - 3
    else { throw DownloadFailure("Проверка MP4 не пройдена.") }
    try Task.checkCancellation()
    try fm.moveItem(at: temp, to: output)
    try? fm.removeItem(at: raw)
    try? fm.removeItem(at: checkpoint)
    return output
  }
}
