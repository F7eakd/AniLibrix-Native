import SwiftUI

@MainActor final class Offline: ObservableObject {
  static let shared = Offline()
  private let file = libraryFile.deletingLastPathComponent().appending(path: "offline.json")
  @Published private(set) var index = OfflineIndex()
  @Published private(set) var active = [UUID: TransferProgress]()
  @Published var warning: String?
  private var worker: Task<Void, Never>?
  private var intact = true
  private init() {
    if FileManager.default.fileExists(atPath: file.path) {
      do { index = try JSONDecoder().decode(OfflineIndex.self, from: Data(contentsOf: file)) } catch
      {
        intact = false
        warning = "Не удалось прочитать список загрузок."
        return
      }
    }
    for i in index.jobs.indices where index.jobs[i].done {
      if let url = index.jobs[i].location, FileManager.default.fileExists(atPath: url.path) {
        continue
      }
      index.jobs[i].done = false
      index.jobs[i].error = "Файл отсутствует. Повторите загрузку."
    }
    schedule()
  }
  func local(_ r: Release, _ ep: Episode) -> URL? {
    guard let j = index.job(r, ep), j.done, let url = j.location,
      FileManager.default.fileExists(atPath: url.path)
    else { return nil }
    return url
  }
  func enqueue(_ release: Release, _ episodes: [Episode], _ quality: String) {
    guard intact else { return }
    index.enqueue(release, episodes, quality: quality)
    schedule()
  }
  private func persist() {
    guard intact else { return }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(index).write(to: file, options: .atomic)
    } catch { warning = error.localizedDescription }
  }
  private func schedule() {
    persist()
    guard worker == nil,
      let j = index.jobs.first(where: { !$0.done && !$0.paused && $0.error == nil })
    else { return }
    guard let url = index.episode(j)?.stream(j.quality) else {
      finish(j.id, "Нет доступного видео")
      return
    }
    active[j.id] = TransferProgress(fraction: 0, bytes: 0, status: "Подключение")
    worker = Task {
      do {
        let output = try await Transfer.fetch(j, source: url) { progress in
          await self.report(j.id, progress)
        }
        if let i = index.jobs.firstIndex(where: { $0.id == j.id }) {
          index.jobs[i].location = output
          index.jobs[i].done = true
          index.jobs[i].paused = false
        }
      } catch {
        if !Task.isCancelled, let i = index.jobs.firstIndex(where: { $0.id == j.id }) {
          index.jobs[i].error = error.localizedDescription
        }
      }
      if !index.jobs.contains(where: { $0.id == j.id }) {
        try? FileManager.default.removeItem(at: Transfer.folder(j.id))
      }
      active[j.id] = nil
      worker = nil
      schedule()
    }
  }
  private func report(_ id: UUID, _ progress: TransferProgress) { active[id] = progress }
  func finish(_ id: UUID, _ message: String) {
    guard let i = index.jobs.firstIndex(where: { $0.id == id }) else { return }
    index.jobs[i].error = message
    index.jobs[i].done = false
    schedule()
  }
  func pause(_ job: OfflineJob) {
    guard let i = index.jobs.firstIndex(where: { $0.id == job.id }) else { return }
    index.jobs[i].paused.toggle()
    if index.jobs[i].paused, active[job.id] != nil { worker?.cancel() }
    schedule()
  }
  func retry(_ job: OfflineJob) {
    guard let i = index.jobs.firstIndex(where: { $0.id == job.id }) else { return }
    index.jobs[i].error = nil
    index.jobs[i].paused = false
    schedule()
  }
  func remove(_ job: OfflineJob) {
    let directory = Transfer.folder(job.id)
    if active[job.id] != nil {
      worker?.cancel()
    } else if FileManager.default.fileExists(atPath: directory.path) {
      do { try FileManager.default.trashItem(at: directory, resultingItemURL: nil) } catch {
        warning = error.localizedDescription
        return
      }
    }
    index.jobs.removeAll { $0.id == job.id }
    if !index.jobs.contains(where: { $0.series == job.series }) { index.titles[job.series] = nil }
    schedule()
  }
}

struct DownloadButton: View {
  @ObservedObject var offline = Offline.shared
  @EnvironmentObject var store: Store
  let release: Release
  let episode: Episode
  let quality: String
  var body: some View {
    let job = offline.index.job(release, episode)
    Button {
      if job != nil {
        store.detail = nil
        store.section = .downloads
      } else {
        offline.enqueue(release, [episode], quality)
      }
    } label: {
      Image(
        systemName: job == nil
          ? "arrow.down.circle"
          : job!.done
            ? "checkmark.circle.fill"
            : job!.error != nil ? "exclamationmark.triangle" : "clock.arrow.circlepath"
      )
      .font(.title3).foregroundStyle(job == nil ? Color.primary : accent)
    }.buttonStyle(.plain).disabled(episode.streams.isEmpty && job == nil)
      .help(job == nil ? "Скачать · " + episode.title : "Открыть загрузки")
  }
}

struct Batch: View {
  @Environment(\.dismiss) var dismiss
  @ObservedObject var offline = Offline.shared
  @EnvironmentObject var store: Store
  let release: Release
  @ViewState var quality: String
  @ViewState private var selected = Set<String>()
  var eligible: [Episode] {
    release.episodes.filter { !$0.streams.isEmpty && offline.index.job(release, $0) == nil }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Скачать серии").font(.title.bold())
      Text(release.title).font(.headline).lineLimit(1)
      HStack {
        Button("Все") { selected = Set(eligible.map(\.id)) }
        Button("Непросмотренные") {
          selected = Set(eligible.filter { !store.library.record(release, $0).completed }.map(\.id))
        }
        Button("Снять выбор") { selected = [] }
        Spacer()
        Picker("Качество", selection: $quality) {
          ForEach(["1080", "720", "480"], id: \.self) { Text($0 + "p") }
        }.labelsHidden().frame(width: 96)
      }
      List(eligible) { ep in
        Toggle(
          isOn: Binding(
            get: { selected.contains(ep.id) },
            set: { if $0 { selected.insert(ep.id) } else { selected.remove(ep.id) } })
        ) {
          HStack {
            Text(ep.title).bold()
            Text(ep.name).lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            if let url = ep.stream(quality),
              let q = ep.streams.first(where: { $0.value == url })?.key
            {
              Text(q + "p").foregroundStyle(.secondary)
            }
          }
        }.toggleStyle(.checkbox).padding(.vertical, 4)
      }.overlay { if eligible.isEmpty { Text("Все доступные серии уже добавлены.") } }
      HStack {
        Text("Выбрано: " + String(selected.count)).foregroundStyle(.secondary)
        Spacer()
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Скачать") {
          offline.enqueue(release, eligible.filter { selected.contains($0.id) }, quality)
          dismiss()
        }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
      }
    }.padding(24).frame(width: 590, height: 510).tint(accent)
  }
}

struct DownloadsView: View {
  @EnvironmentObject var store: Store
  @ObservedObject var offline = Offline.shared
  @ViewState private var removing: OfflineJob?
  var body: some View {
    let jobs = offline.index.jobs.filter {
      offline.index.titles[$0.series]?.matches(store.term) == true
    }
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("Загрузки").font(.largeTitle.bold())
          Spacer()
          Text("Готово: " + String(jobs.filter(\.done).count) + " из " + String(jobs.count))
            .foregroundStyle(.secondary)
        }.padding(.bottom, 10)
        if let warning = offline.warning { Text(warning).foregroundStyle(accent) }
        if jobs.isEmpty {
          ContentUnavailableView(
            "Нет загрузок", systemImage: "arrow.down.circle",
            description: Text(
              store.term.isEmpty
                ? "Выберите «Скачать серии» на странице сериала." : "Попробуйте другой запрос.")
          ).frame(maxWidth: .infinity, minHeight: 320)
        }
        ForEach(jobs) { job in
          if let r = offline.index.titles[job.series], let ep = offline.index.episode(job) {
            HStack(spacing: 16) {
              Color.clear.frame(width: 56, height: 78).overlay { Cover(release: r) }.clipShape(
                .rect(cornerRadius: 7))
              VStack(alignment: .leading, spacing: 6) {
                Button(r.title) { store.detail = r }.buttonStyle(.plain).font(.headline).lineLimit(
                  1)
                Text(ep.title + "  ·  " + job.quality + "p   " + ep.name).lineLimit(1)
                  .foregroundStyle(.secondary)
                if job.done {
                  Label("Доступно офлайн", systemImage: "checkmark.circle.fill").foregroundStyle(
                    .green)
                } else if let error = job.error {
                  Text(error).foregroundStyle(accent).lineLimit(3).textSelection(.enabled)
                } else if job.paused {
                  Text("Приостановлено")
                } else if let task = offline.active[job.id] {
                  let fraction = task.fraction
                  HStack {
                    ProgressView(value: fraction).frame(maxWidth: 200)
                    Text(fraction.formatted(.percent.precision(.fractionLength(1))))
                      .monospacedDigit()
                    Text(ByteCountFormatter.string(fromByteCount: task.bytes, countStyle: .file))
                    Text(task.status)
                  }.font(.caption)
                } else {
                  Text("В очереди")
                }
              }.font(.callout)
              Spacer()
              if job.done {
                if let url = job.location {
                  Button("Показать в Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                  }.labelStyle(.iconOnly).help("Показать в Finder")
                }
                Button("Смотреть", systemImage: "play.fill") {
                  if let url = offline.local(r, ep) {
                    store.movie = Movie(url: url, release: r, episode: ep)
                  } else {
                    offline.finish(job.id, "Файл отсутствует. Повторите загрузку.")
                  }
                }.buttonStyle(.borderedProminent)
              } else if job.error != nil {
                Button("Повторить") { offline.retry(job) }
              } else {
                Button(job.paused ? "Продолжить" : "Пауза") { offline.pause(job) }
              }
              Button(
                job.done ? "Удалить загрузку" : "Отменить загрузку",
                systemImage: job.done ? "trash" : "xmark"
              ) {
                if job.done { removing = job } else { offline.remove(job) }
              }.labelStyle(.iconOnly).buttonStyle(.plain).help(
                job.done ? "Удалить загрузку" : "Отменить загрузку")
            }.padding(14).background(.white.opacity(0.055), in: .rect(cornerRadius: 12))
          }
        }
      }.padding(30)
    }.alert(
      "Удалить скачанную серию?",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      presenting: removing
    ) { job in
      Button("Удалить", role: .destructive) { offline.remove(job) }
      Button("Отмена", role: .cancel) {}
    } message: { job in
      Text(
        (offline.index.titles[job.series]?.title ?? "") + " · "
          + (offline.index.episode(job)?.title ?? ""))
    }
  }
}
