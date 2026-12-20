import AVKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

enum SectionID: String, CaseIterable, Identifiable {
  case latest = "Новинки"
  case catalog = "Каталог"
  case favorites = "Избранное"
  case history = "История"
  case downloads = "Загрузки"
  var id: Self { self }
  var icon: String {
    switch self {
    case .latest: "sparkles.tv"
    case .catalog: "square.grid.2x2"
    case .favorites: "heart"
    case .history: "clock.arrow.circlepath"
    case .downloads: "arrow.down.circle"
    }
  }
}

@MainActor final class Store: ObservableObject {
  @Published var library = readLibrary() {
    didSet {
      let snapshot = library
      writer.async {
        do {
          try FileManager.default.createDirectory(
            at: libraryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
          try JSONEncoder().encode(snapshot).write(to: libraryFile, options: .atomic)
        } catch { Task { @MainActor in self.writeFailed = true } }
      }
    }
  }
  private let writer = DispatchQueue(label: "library.writer", qos: .utility)
  func flush() { writer.sync {} }
  @Published var writeFailed = false
  @Published var section = SectionID.latest
  @Published var search = ""
  @Published var detail: Release?
  @Published var movie: Movie?
  @Published var results = [Release]()
  @Published var failed = false
  @Published var loading = false
  @Published var page = 1
  @Published var hasMore = true
  @Published var reload = 0
  var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
  var request: String { "\(section.rawValue)/\(term)/\(page)/\(reload)" }
  var items: [Release] {
    let local =
      section == .history
      ? library.history.compactMap { library.titles[$0] }
      : library.titles.values.filter { library.favorites.contains($0.id) }.sorted {
        $0.title < $1.title
      }
    if section == .favorites || section == .history { return local.filter { $0.matches(term) } }
    if !term.isEmpty {
      if !failed { return results }
      var seen = Set<Int>()
      return (library.latest + library.catalog + Array(library.titles.values)).filter {
        $0.matches(term) && seen.insert($0.id).inserted
      }
    }
    return section == .latest ? library.latest : library.catalog
  }
  func refresh() async {
    failed = false
    loading = false
    guard section == .latest || section == .catalog else { return }
    let key = request
    loading = true
    defer { if request == key { loading = false } }
    do {
      if !term.isEmpty {
        results = []
        try await Task.sleep(for: .milliseconds(320))
        let list = try await Service.fetch("app/search/releases", query: ["query": term])
        if request == key && !Task.isCancelled { results = list }
      } else if section == .latest {
        let list = try await Service.fetch("anime/releases/latest", query: ["limit": "36"])
        guard request == key, !Task.isCancelled, !list.isEmpty else { return }
        if UserDefaults.standard.bool(forKey: "notify"), let old = library.latest.first,
          old.id != list[0].id
        {
          let content = UNMutableNotificationContent()
          content.title = "Новинки AniLibrix"
          content.body = list[0].title
          try? await UNUserNotificationCenter.current().add(
            .init(identifier: "latest", content: content, trigger: nil))
        }
        library.latest = list
      } else {
        let list = try await Service.fetch(
          "anime/catalog/releases", query: ["limit": "36", "page": String(page)])
        guard request == key, !Task.isCancelled else { return }
        let prior = page == 1 ? [] : library.catalog
        let known = Set(prior.map(\.id))
        let additions = list.filter { !known.contains($0.id) }
        hasMore = !additions.isEmpty
        library.catalog = prior + additions
      }
    } catch { if request == key && !Task.isCancelled { failed = true } }
  }
  func localFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
    if panel.runModal() == .OK, let url = panel.url { movie = Movie(url: url) }
  }
}

@main struct AniLibrix: App {
  @StateObject private var store = Store()
  var body: some Scene {
    Window("AniLibrix", id: "main") {
      Root().environmentObject(store)
        .frame(minWidth: 850, minHeight: 580)
        .tint(accent)
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in store.flush() }
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 1170, height: 790)
      .commands {
        CommandGroup(after: .newItem) {
          Button("Открыть видео…") { store.localFile() }.keyboardShortcut("o").disabled(
            store.movie != nil)
          Button("Обновить") { store.reload += 1 }.keyboardShortcut("r")
        }
      }
    Settings { Preferences() }
  }
}
struct Preferences: View {
  @AppStorage("quality") var quality = "1080"
  @AppStorage("autoplay") var auto = true
  @AppStorage("notify") var notify = false
  var body: some View {
    Form {
      Picker("Качество видео", selection: $quality) {
        ForEach(["1080", "720", "480"], id: \.self) { Text($0 + "p") }
      }
      Toggle("Следующая серия автоматически", isOn: $auto)
      Toggle("Уведомления о новинках", isOn: $notify).onChange(of: notify) {
        if notify {
          Task {
            notify =
              (try? await UNUserNotificationCenter.current().requestAuthorization(options: [
                .alert, .sound,
              ])) ?? false
          }
        }
      }
    }.formStyle(.grouped).frame(width: 410, height: 190)
  }
}

struct Cover: View {
  let release: Release
  var body: some View {
    AsyncImage(url: release.poster) { phase in
      if let image = phase.image {
        image.resizable().scaledToFill()
      } else if let local = NSImage(contentsOf: cacheFolder.appending(path: "\(release.id).jpg")) {
        Image(nsImage: local).resizable().scaledToFill()
      } else {
        ZStack {
          Rectangle().fill(Color.indigo.gradient)
          Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.65))
        }
      }
    }.accessibilityHidden(true)
  }
}
struct Favorite: View {
  @EnvironmentObject var store: Store
  let release: Release
  var body: some View {
    let saved = store.library.favorites.contains(release.id)
    Button {
      store.library.favorite(release)
    } label: {
      Image(systemName: saved ? "heart.fill" : "heart")
    }
    .help(saved ? "Убрать из избранного" : "В избранное")
  }
}
let accent = Color(red: 1, green: 0.31, blue: 0.19)
let night = Color(red: 0.042, green: 0.044, blue: 0.061)

struct Spotlight: View {
  @EnvironmentObject var store: Store
  let releases: [Release]
  @ViewState private var index = 0
  @ViewState private var loaded: Release?
  @AppStorage("quality") var quality = "1080"
  var body: some View {
    let source = releases[index % releases.count]
    let r = loaded?.id == source.id ? loaded! : source
    let episode =
      r.episodes.first { !store.library.record(r, $0).completed && !$0.streams.isEmpty }
      ?? r.episodes.first
    return GeometryReader { geo in
      ZStack(alignment: .bottomLeading) {
        night.overlay(alignment: .trailing) {
          Color.clear.frame(width: geo.size.width * 0.76).overlay {
            AsyncImage(url: r.episodes.dropFirst().first?.preview ?? episode?.preview) { phase in
              if let img = phase.image { img.resizable().scaledToFill() } else { Cover(release: r) }
            }
          }.clipped()
        }
        LinearGradient(
          stops: [
            .init(color: night, location: 0.23), .init(color: night.opacity(0.85), location: 0.39),
            .init(color: night.opacity(0), location: 0.8),
          ], startPoint: .leading, endPoint: .trailing)
        LinearGradient(
          colors: [night, .clear], startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.46))
        VStack(alignment: .leading, spacing: 15) {
          HStack(spacing: 8) {
            Rectangle().fill(accent).frame(width: 24, height: 3)
            Text("В ЦЕНТРЕ ВНИМАНИЯ").font(.caption.bold()).tracking(2).foregroundStyle(accent)
          }
          Text(r.title).font(.system(size: 44, weight: .heavy)).lineLimit(2).minimumScaleFactor(
            0.55
          ).fixedSize(horizontal: false, vertical: true)
          Text(r.subtitle).font(.headline)
          Text(r.summary).font(.body).foregroundStyle(.white.opacity(0.76)).lineLimit(3)
            .lineSpacing(3)
          HStack(spacing: 10) {
            Button {
              if let episode, let url = Offline.shared.local(r, episode) ?? episode.stream(quality)
              {
                store.movie = Movie(url: url, release: r, episode: episode)
              } else {
                store.detail = r
              }
            } label: {
              Label(episode == nil ? "Серии" : "Смотреть", systemImage: "play.fill").font(.headline)
                .padding(.horizontal, 22).frame(height: 42).background(
                  accent, in: .rect(cornerRadius: 8))
            }
            Button {
              store.detail = r
            } label: {
              Label("Подробнее", systemImage: "info.circle").font(.headline).padding(
                .horizontal, 16
              ).frame(height: 42).background(.white.opacity(0.14), in: .rect(cornerRadius: 8))
            }
            Favorite(release: r).font(.title3).frame(width: 42, height: 42).background(
              .white.opacity(0.14), in: .circle)
          }.buttonStyle(.plain).padding(.top, 5)
        }.frame(width: min(520, geo.size.width * 0.48), alignment: .leading).padding(.leading, 36)
          .padding(.bottom, 34)
      }
      .overlay(alignment: .bottomTrailing) {
        HStack(spacing: 7) {
          ForEach(releases.indices, id: \.self) { i in
            Button {
              index = i
            } label: {
              Capsule().fill(i == index ? accent : .white.opacity(0.55)).frame(
                width: i == index ? 28 : 8, height: 7
              ).frame(height: 32).contentShape(Rectangle())
            }.help(releases[i].title)
          }
          Button {
            index = (index + 1) % releases.count
          } label: {
            Image(systemName: "chevron.right").frame(width: 34, height: 34).background(
              .black.opacity(0.5), in: .circle)
          }.help("Далее")
        }.buttonStyle(.plain).padding(32)
      }
    }.frame(height: 380)
      .task(id: source.id) {
        if let detail = try? await Service.fetch("anime/releases/\(source.id)").first,
          !Task.isCancelled
        {
          loaded = detail
        }
      }
  }
}

struct Tile: View {
  @EnvironmentObject var store: Store
  let release: Release
  @ViewState private var hovered = false
  var body: some View {
    Button {
      store.detail = release
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        Color.clear.aspectRatio(0.72, contentMode: .fit).overlay { Cover(release: release) }
          .overlay {
            if hovered {
              ZStack {
                Color.black.opacity(0.28)
                Image(systemName: "play.circle.fill").font(.system(size: 42))
              }
            }
          }
          .clipShape(.rect(cornerRadius: 9))
        Text(release.title).font(.headline).lineLimit(1)
        Text(release.subtitle).foregroundStyle(.secondary).font(.caption).lineLimit(1)
      }.contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hovered = $0 }
      .contextMenu {
        Favorite(release: release)
        if store.library.history.contains(release.id) {
          Button("Удалить из истории") { store.library.removeHistory(release.id) }
        }
      }
  }
}

struct Rail: View {
  let title: String
  let items: [Release]
  @ViewState private var first: Int?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(title).font(.title2.bold())
        Spacer()
        if items.count > 4 {
          ForEach([-1, 1], id: \.self) { step in
            Button {
              let i = items.firstIndex { $0.id == first } ?? 0
              withAnimation { first = items[min(items.count - 1, max(0, i + step * 4))].id }
            } label: {
              Image(systemName: step == 1 ? "chevron.right" : "chevron.left").font(.headline).frame(
                width: 28, height: 28
              ).background(.white.opacity(0.09), in: .circle)
            }
          }.buttonStyle(.plain)
        }
      }.padding(.horizontal, 36)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(items) { r in Tile(release: r).frame(width: 164).id(r.id) }
        }.scrollTargetLayout()
      }.contentMargins(.horizontal, 36, for: .scrollContent).scrollIndicators(.hidden)
        .scrollPosition(id: $first, anchor: .leading)
    }
  }
}

struct Root: View {
  @ObservedObject private var offline = Offline.shared
  @EnvironmentObject var store: Store
  var header: some View {
    HStack(spacing: 13) {
      Button {
        store.section = .latest
        store.detail = nil
        store.search = ""
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "play.fill").foregroundStyle(accent)
          Text("AniLibrix").font(.system(size: 22, weight: .black, design: .rounded))
        }
      }
      if store.detail != nil {
        Button("Назад", systemImage: "chevron.left") { store.detail = nil }.keyboardShortcut("[")
      }
      ForEach(SectionID.allCases) { s in
        Button {
          store.detail = nil
          store.section = s
          store.search = ""
        } label: {
          Group {
            if s == .downloads {
              Label(
                offline.active.isEmpty ? "Загрузки" : "Загрузки (\(offline.active.count))",
                systemImage: s.icon)
            } else {
              Text(s == .latest ? "Главная" : s.rawValue)
            }
          }.fixedSize().font(.headline).foregroundStyle(
            store.section == s ? .white : .white.opacity(0.62)
          )
          .padding(.vertical, 10).overlay(alignment: .bottom) {
            if store.section == s { Capsule().fill(accent).frame(height: 3) }
          }
        }
      }
      Spacer(minLength: 0)
      if store.detail == nil {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
          TextField("Поиск", text: $store.search).textFieldStyle(.plain)
          if !store.search.isEmpty {
            Button {
              store.search = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }
          }
        }.padding(.horizontal, 10).frame(minWidth: 90, maxWidth: 200).frame(height: 32).background(
          .white.opacity(0.08), in: .capsule)
      }
      Button {
        store.localFile()
      } label: {
        Image(systemName: "folder")
      }.help("Открыть видео")
      SettingsLink { Image(systemName: "gearshape") }.help("Настройки")
    }.buttonStyle(.plain).padding(.leading, 90).padding(.trailing, 32).frame(height: 62).background(
      night)
  }
  var body: some View {
    ZStack {
      night.ignoresSafeArea()
      VStack(spacing: 0) {
        header
        if let release = store.detail {
          Details(release: release).id(release.id)
        } else if store.section == .downloads {
          DownloadsView()
        } else {
          browser
        }
      }.opacity(store.movie == nil ? 1 : 0).disabled(store.movie != nil).accessibilityHidden(
        store.movie != nil)
      if let movie = store.movie { PlayerSheet(movie: movie).id(movie.id) }
    }.ignoresSafeArea(edges: .top).preferredColorScheme(.dark)
      .onChange(of: store.section) {
        store.detail = nil
        store.search = ""
        store.page = 1
      }
      .task(id: store.request) { await store.refresh() }
      .task {
        while !Task.isCancelled {
          do { try await Task.sleep(for: .seconds(600)) } catch { break }
          if store.section == .latest && store.term.isEmpty { store.reload += 1 }
        }
      }

      .alert("Не удалось сохранить медиатеку", isPresented: $store.writeFailed) { Button("ОК") {} }
  }
  var browser: some View {
    let items = store.items
    let hero = store.section == .latest && store.term.isEmpty && !items.isEmpty
    return ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if store.failed {
          HStack {
            Label("Сервис недоступен. Показаны сохранённые данные.", systemImage: "wifi.slash")
            Spacer()
            Button("Повторить") { store.reload += 1 }
          }.foregroundStyle(.secondary)
        }
        if hero {
          Spotlight(releases: Array(items.prefix(5)))
          Rail(title: "Последние релизы", items: items)
          let recent = store.library.history.compactMap { store.library.titles[$0] }
          if !recent.isEmpty { Rail(title: "Продолжить просмотр", items: recent) }
          let action = items.filter { $0.genres.contains("Экшен") }
          if !action.isEmpty { Rail(title: "Экшен", items: action) }
          let romance = items.filter { $0.genres.contains("Романтика") }
          if !romance.isEmpty { Rail(title: "Романтика", items: romance) }
        } else if !items.isEmpty {
          Text(store.term.isEmpty ? store.section.rawValue : "Результаты поиска").font(
            .title.bold())
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 18)],
            alignment: .leading, spacing: 24
          ) {
            ForEach(items) { release in Tile(release: release) }
          }
          if store.section == .catalog && store.term.isEmpty && store.hasMore && !store.failed {
            Button("Загрузить ещё") { store.page += 1 }.disabled(store.loading).frame(
              maxWidth: .infinity)
          }
        } else if store.loading {
          ProgressView().frame(maxWidth: .infinity, minHeight: 320)
        } else {
          ContentUnavailableView(
            store.term.isEmpty ? "Здесь пока пусто" : "Ничего не найдено",
            systemImage: store.section.icon,
            description: Text(
              store.failed
                ? "Проверьте подключение или откройте видео с Mac."
                : "Попробуйте найти сериал в каталоге.")
          )
          .frame(minHeight: 340)
        }
      }.padding(hero ? 0 : 30).padding(.bottom, 36)
    }.id(store.section)
  }
}
struct Details: View {
  @ViewState private var batch = false
  @EnvironmentObject var store: Store
  @ViewState var release: Release
  @ViewState var failed = false
  @ViewState var retry = 0
  @ViewState var loading = true
  @AppStorage("quality") var quality = "1080"
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        HStack(alignment: .top, spacing: 24) {
          Color.clear.frame(width: 180, height: 252).overlay { Cover(release: release) }.clipShape(
            .rect(cornerRadius: 16))
          VStack(alignment: .leading, spacing: 10) {
            Text(release.title).font(.largeTitle.bold())
            if !release.english.isEmpty { Text(release.english).foregroundStyle(.secondary) }
            Text(([release.year] + release.genres).filter { !$0.isEmpty }.joined(separator: " · "))
              .font(.callout.bold())
            HStack {
              if let ep = release.episodes.first(where: {
                !store.library.record(release, $0).completed && !$0.streams.isEmpty
              }) {
                Button("Смотреть · " + ep.title, systemImage: "play.fill") { play(ep) }.buttonStyle(
                  .borderedProminent)
              }
              Favorite(release: release)
            }.controlSize(.large)
            Text(release.summary).textSelection(.enabled).lineSpacing(3)
          }
        }
        Divider()
        HStack {
          Text("Серии").font(.title2.bold())
          Spacer()
          Button("Скачать серии", systemImage: "arrow.down.to.line") { batch = true }.disabled(
            release.episodes.isEmpty)
          Picker("Качество", selection: $quality) {
            ForEach(["1080", "720", "480"], id: \.self) { Text($0 + "p") }
          }.fixedSize()
        }
        if loading {
          ProgressView()
        } else if failed {
          HStack {
            Text("Не удалось загрузить серии.")
            Button("Повторить") { retry += 1 }
          }
        } else if release.episodes.isEmpty {
          Text("Серии ещё не вышли.")
        }
        LazyVStack(spacing: 8) {
          ForEach(release.episodes) { ep in
            let mark = store.library.record(release, ep)
            HStack {
              Button {
                play(ep)
              } label: {
                HStack {
                  Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(accent)
                  Text(ep.title).bold()
                  Text(ep.name).lineLimit(1).foregroundStyle(.secondary)
                  Spacer()
                  if ep.streams.isEmpty {
                    Text("Недоступно")
                  } else if mark.position > 0 && !mark.completed {
                    Text(Duration.seconds(mark.position).formatted(.time(pattern: .minuteSecond)))
                  }
                }.contentShape(Rectangle())
              }.buttonStyle(.plain).disabled(ep.streams.isEmpty)
              DownloadButton(release: release, episode: ep, quality: quality)
              Button {
                store.library.save(release, ep, ProgressRecord(completed: !mark.completed))
              } label: {
                Image(systemName: mark.completed ? "checkmark.circle.fill" : "circle").font(.title3)
              }.buttonStyle(.plain).help(mark.completed ? "Снять отметку" : "Просмотрено")
            }.padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
          }
        }
      }.padding(28)
    }.sheet(isPresented: $batch) {
      Batch(release: release, quality: quality).environmentObject(store)
    }.task(id: retry) {
      loading = true
      if release.episodes.isEmpty, let saved = store.library.titles[release.id] { release = saved }
      do {
        guard let fresh = try await Service.fetch("anime/releases/\(release.id)").first else {
          throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        release = fresh
        if store.library.titles[fresh.id] != nil { store.library.titles[fresh.id] = fresh }
        failed = false
      } catch { failed = true }
      loading = false
    }
  }
  func play(_ ep: Episode) {
    if let url = Offline.shared.local(release, ep) ?? ep.stream(quality) {
      store.movie = Movie(url: url, release: release, episode: ep)
    }
  }
}
typealias ViewState<Value> = SwiftUI.State<Value>
