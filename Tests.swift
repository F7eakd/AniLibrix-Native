import Foundation

@main struct Tests {
  static func main() throws {
    let fixture =
      #"{"id":42,"name":{"main":"Тест","english":"Test"},"poster":{"preview":"/image.jpg"},"episodes":[{"ordinal":2,"hls_480":"https://example.org/a.m3u8"},{"ordinal":1,"opening":{"start":0,"stop":90},"ending":{"start":1200,"stop":1290},"hls_720":"//example.org/b.m3u8","hls_1080":"file:///bad"}]}"#
    func parse(_ text: String) throws -> [Release] {
      try Service.decode(Data(text.utf8), host: "example.org")
    }
    let r = try parse(fixture)[0]
    precondition(r.poster?.absoluteString == "https://example.org/image.jpg")
    precondition(r.matches("тЕс") && r.matches("TEST") && !r.matches("other"))
    let arr = try parse("[\(fixture),\(fixture)]")
    precondition(arr.count == 1)
    let paged = try parse("{\"data\":[\(fixture)]}")
    precondition(paged.first?.id == 42)
    precondition((try? parse("{}")) == nil)
    let empty = try parse("[]")
    precondition(empty.isEmpty)
    precondition(r.episodes.map(\.number) == [1, 2])
    let ep = r.episodes[0]
    precondition(ep.stream("1080")?.absoluteString == "https://example.org/b.m3u8")
    precondition(ep.streams.count == 1)
    precondition(ep.skip(at: -1) == nil && ep.skip(at: 0)?.target == 90)
    precondition(ep.skip(at: 89.99)?.target == 90 && ep.skip(at: 90) == nil)
    precondition(ep.skip(at: 1199) == nil && ep.skip(at: 1200)?.target == 1290)
    precondition(ep.skip(at: 1289.9)?.target == 1290 && ep.skip(at: 1290) == nil)
    precondition(r.episodes[1].skip(at: 50) == nil)
    precondition(Segment(["start": -2.0, "stop": 5.0]) == nil)
    precondition(Segment(["start": 5.0, "stop": 5.0]) == nil)
    precondition(Segment(["start": 5.0, "stop": 3.0]) == nil)
    precondition(Segment(["start": 5.0]) == nil)
    let previous = try JSONDecoder().decode(
      Episode.self, from: Data(#"{"number":1,"name":"","streams":{}}"#.utf8))
    precondition(previous.opening == nil && previous.ending == nil)
    let last = r.episodes[1]
    precondition(r.adjacent(to: ep, forward: false) == nil)
    precondition(r.adjacent(to: ep, forward: true) == last)
    precondition(r.adjacent(to: last, forward: false) == ep)
    precondition(r.adjacent(to: last, forward: true) == nil)
    var gap = r
    gap.episodes.insert(Episode(number: 1.5, name: "", streams: [:]), at: 1)
    precondition(
      gap.adjacent(to: ep, forward: true) == last && gap.adjacent(to: last, forward: false) == ep)
    precondition(boundedTime(-8, duration: 42) == 0 && boundedTime(52, duration: 42) == 42)
    precondition(boundedTime(30, duration: .nan) == 30)
    var queue = OfflineIndex()
    queue.enqueue(r, [ep], quality: "1080")
    queue.enqueue(r, r.episodes, quality: "480")
    precondition(queue.jobs.count == 2)
    precondition(queue.jobs.map(\.quality) == ["720", "480"])
    queue.jobs[0].paused = true
    let restored = try JSONDecoder().decode(OfflineIndex.self, from: JSONEncoder().encode(queue))
    precondition(restored.jobs[0].paused && restored.episode(restored.jobs[1]) == last)
    let manifest = "#EXTM3U\n#EXTINF:5.5,\na.ts\n#EXTINF:3.0,\n/b.ts\n#EXT-X-ENDLIST"
    let base = URL(string: "https://example.org/media/playlist.m3u8")!
    let testList = try Playlist(manifest, base: base)
    precondition(testList.parts.map(\.path) == ["/media/a.ts", "/b.ts"] && testList.seconds == 8.5)
    for invalid in [
      manifest.replacingOccurrences(of: "a.ts", with: "file:///a.ts"),
      manifest.replacingOccurrences(of: "#EXT-X-ENDLIST", with: ""),
      manifest + "\n#EXT-X-KEY:METHOD=AES-128", manifest + "\nother.ts",
    ] {
      precondition((try? Playlist(invalid, base: base)) == nil)
    }
    var lib = Library()
    lib.favorite(r)
    precondition(lib.favorites.contains(r.id))
    lib.save(r, ep, ProgressRecord(position: 32))
    let copy = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib))
    precondition(copy.record(r, ep).position == 32)
    lib.save(r, ep, ProgressRecord(completed: true))
    precondition(
      lib.history == [42] && lib.record(r, ep).completed && !lib.record(r, r.episodes[1]).completed)
    lib.favorite(r)
    precondition(lib.favorites.isEmpty && lib.titles.count == 1)
    for _ in 0..<5000 { autoreleasepool { _ = try? parse(fixture) } }
    print("Passed all model checks and 5000 decode iterations")
  }
}
