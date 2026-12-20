import AVKit
import SwiftUI

struct Movie: Identifiable {
  let id = UUID()
  let url: URL
  var release: Release?
  var episode: Episode?
}

struct PlayerSheet: View {
  @EnvironmentObject var store: Store
  @ViewState var movie: Movie
  @ViewState private var player = AVPlayer()
  @ViewState private var fullScreen = false
  @ViewState private var barsHidden = false
  @ViewState private var lastActivity = ContinuousClock.now
  @ViewState private var controlsHeight: CGFloat = 100
  @ViewState private var failed = false
  @ViewState private var ended = false
  @ViewState private var drawer = false
  @ViewState private var elapsed = 0.0
  @ViewState private var duration = 0.0
  @ViewState private var dragging = false
  @ViewState private var playing = true
  @ViewState private var waiting = true
  @ViewState private var volume = 1.0
  @ViewState private var muted = false
  @ViewState private var pending: UUID?
  @AppStorage("autoplay") var auto = true
  @AppStorage("quality") var quality = "1080"

  var previous: Episode? {
    movie.episode.flatMap { movie.release?.adjacent(to: $0, forward: false) }
  }
  var next: Episode? { movie.episode.flatMap { movie.release?.adjacent(to: $0, forward: true) } }
  func stamp(_ value: Double) -> String {
    Duration.seconds(value.rounded(.down)).formatted(.time(pattern: .minuteSecond))
  }
  func showControls() {
    lastActivity = .now
    if barsHidden { barsHidden = false }
  }

  var body: some View {
    ZStack {
      video
        .padding(.top, fullScreen ? 0 : 63)
        .padding(.bottom, fullScreen ? 0 : controlsHeight)
      if drawer, let release = movie.release {
        ZStack(alignment: .trailing) {
          Color.black.opacity(0.35).onTapGesture { drawer = false }
          episodes(release).transition(.move(edge: .trailing))
        }.clipped().padding(.top, 63).padding(.bottom, controlsHeight)
      }
      // Keep the buttons mounted so keyboard shortcuts work while hidden.
      VStack(spacing: 0) {
        header.background(night)
        Divider()
        Spacer(minLength: 0)
        controls.background(night)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
      }
      .opacity(barsHidden ? 0 : 1)
      .allowsHitTesting(!barsHidden)
      .animation(.easeOut(duration: 0.18), value: barsHidden)
    }.background(night).tint(accent)
      .onContinuousHover { phase in
        if fullScreen, case .active = phase { showControls() }
      }
      .onAppear { start() }
      .onDisappear {
        save()
        player.pause()
        player.replaceCurrentItem(with: nil)
      }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in
      save()
      store.flush()
    }
      .onReceive(
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
      ) { note in
        guard let item = note.object as? AVPlayerItem, item === player.currentItem, !ended else {
          return
        }
        ended = true
        playing = false
        if let release = movie.release, let ep = movie.episode {
          store.library.save(release, ep, ProgressRecord(completed: true))
          if auto { select(next) }
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)
      ) { note in
        if let item = note.object as? AVPlayerItem, item === player.currentItem { failed = true }
      }
      .task {
        var ticks = 0
        while !Task.isCancelled {
          do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
          if player.currentItem?.status == .failed { failed = true }
          let length = player.currentItem?.duration.seconds ?? 0
          if length.isFinite && length > 0 && duration != length { duration = length }
          let time = player.currentTime().seconds
          if pending == nil && !dragging && time.isFinite && time >= 0 && abs(elapsed - time) > 0.12
          {
            elapsed = time
          }
          let buffering =
            player.timeControlStatus == .waitingToPlayAtSpecifiedRate || pending != nil
          if buffering != waiting { waiting = buffering }
          if playing != (player.rate > 0) { playing = player.rate > 0 }
          if fullScreen {
            if !playing || waiting || failed || ended || drawer || dragging || NSEvent.pressedMouseButtons != 0 {
              showControls()
            } else if !barsHidden && lastActivity.duration(to: .now) >= .milliseconds(2500) {
              barsHidden = true
            }
          }
          ticks += 1
          if ticks % 50 == 0 && playing { save() }
        }
      }
  }

  var header: some View {
    HStack(spacing: 16) {
      Button("Закрыть", systemImage: "chevron.left") {
        if drawer { drawer = false } else { store.movie = nil }
      }.keyboardShortcut(.cancelAction).labelStyle(.iconOnly).help("Назад · Esc")
      VStack(alignment: .leading, spacing: 3) {
        Text(
          (movie.url.isFileURL && movie.release != nil ? "Офлайн  ·  " : "")
            + (movie.release?.title ?? movie.url.lastPathComponent)
        ).font(.headline).lineLimit(1)
        if let ep = movie.episode {
          Text(ep.title + (ep.name.isEmpty ? "" : "  ·  " + ep.name)).foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      Spacer()
      if let ep = movie.episode {
        Menu {
          if let opening = ep.opening {
            Button("Опенинг  " + opening.rangeText) { seek(opening.start) }
            Button("Пропустить опенинг") { seek(opening.stop) }
          }
          if let ending = ep.ending {
            Button("Эндинг  " + ending.rangeText) { seek(ending.start) }
            Button("Пропустить эндинг") { seek(ending.stop) }
          }
          if ep.opening == nil && ep.ending == nil { Text("Нет меток для этой серии") }
        } label: {
          Label("Главы", systemImage: "bookmark")
        }.fixedSize()
        Toggle("Автопереход", isOn: $auto).toggleStyle(.switch).controlSize(.small)
        Button {
          withAnimation(.easeOut(duration: 0.18)) { drawer.toggle() }
        } label: {
          Label("Серии", systemImage: "list.bullet.rectangle").font(.headline)
            .padding(.horizontal, 14).frame(height: 32).background(
              drawer ? accent : .white.opacity(0.12), in: .capsule)
        }.keyboardShortcut("e", modifiers: []).help("Список серий · E")
      }
    }.buttonStyle(.plain).padding(.leading, 90).padding(.trailing, 24).frame(height: 62)
  }

  var video: some View {
    ZStack {
      Color.black
      VideoSurface(player: player) { active in
        fullScreen = active
        showControls()
      }.allowsHitTesting(false)
      Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { fullscreen() }.onTapGesture {
        togglePlay()
      }
      if failed {
        VStack(spacing: 12) {
          Text("Не удалось воспроизвести видео")
          Button("Повторить") { start() }
        }.padding(24).background(.regularMaterial, in: .rect(cornerRadius: 12))
      } else if waiting {
        ProgressView().allowsHitTesting(false)
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if let skip = movie.episode?.skip(at: elapsed), !failed, !dragging, pending == nil {
        Button {
          seek(skip.target)
        } label: {
          Label(skip.label, systemImage: "forward.end.fill").font(.headline)
            .padding(.horizontal, 20).padding(.vertical, 13).background(
              .white, in: .rect(cornerRadius: 8)
            ).foregroundStyle(.black)
        }.buttonStyle(.plain).keyboardShortcut("s", modifiers: []).padding(24)
          .padding(.bottom, fullScreen && !barsHidden ? controlsHeight : 0)
      }
    }
  }

  func episodes(_ release: Release) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text("Серии").font(.title2.bold())
        Text(String(release.episodes.count)).foregroundStyle(.secondary)
        Spacer()
        Button("Скрыть список", systemImage: "xmark") { drawer = false }.labelStyle(.iconOnly)
          .buttonStyle(.plain)
      }.padding(18)
      Divider()
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 6) {
            ForEach(release.episodes) { ep in
              let active = ep.id == movie.episode?.id
              let mark = store.library.record(release, ep)
              Button {
                if active { drawer = false } else { select(ep) }
              } label: {
                HStack(spacing: 12) {
                  ZStack {
                    Color.white.opacity(0.07)
                    if let image = ep.preview {
                      AsyncImage(url: image) { phase in phase.image?.resizable().scaledToFill() }
                    }
                    if active {
                      Color.black.opacity(0.55)
                      Image(systemName: "waveform").foregroundStyle(accent).font(.title2)
                    }
                  }.frame(width: 96, height: 54).clipped().clipShape(.rect(cornerRadius: 6))
                  VStack(alignment: .leading, spacing: 4) {
                    Text(ep.title).bold().foregroundStyle(active ? accent : .white)
                    if !ep.name.isEmpty {
                      Text(ep.name).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                    }
                    if ep.streams.isEmpty {
                      Text("Недоступно").font(.caption)
                    } else if mark.position > 0 && !mark.completed && !active {
                      Text(stamp(mark.position)).font(.caption.monospacedDigit())
                    }
                  }
                  Spacer()
                  if mark.completed {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                  }
                }.padding(9).background(
                  active ? accent.opacity(0.15) : .white.opacity(0.045), in: .rect(cornerRadius: 9)
                ).contentShape(Rectangle())
              }.buttonStyle(.plain).disabled(ep.streams.isEmpty).id(ep.id)
            }
          }.padding(10)
        }.onAppear {
          if let current = movie.episode { proxy.scrollTo(current.id, anchor: .center) }
        }
      }
    }.frame(width: 356).background(night.opacity(0.98))
  }

  var controls: some View {
    VStack(spacing: 10) {
      HStack(spacing: 14) {
        Text(stamp(elapsed)).frame(minWidth: 46)
        Slider(
          value: $elapsed, in: 0...max(duration, elapsed, 1),
          onEditingChanged: { editing in
            dragging = editing
            if !editing { seek(elapsed) }
          }
        ).disabled(duration <= 0).accessibilityLabel("Позиция")
        Text(duration > 0 ? stamp(duration) : "–:––").frame(minWidth: 46)
      }.font(.callout.monospacedDigit())
      HStack(spacing: 18) {
        if movie.episode != nil {
          Button("Предыдущая серия", systemImage: "backward.end.fill") { select(previous) }
            .disabled(previous == nil).keyboardShortcut(.leftArrow, modifiers: .command).help(
              "Предыдущая серия · ⌘←")
        }
        Button("Назад на 10 секунд", systemImage: "gobackward.10") { seek(elapsed - 10) }
          .keyboardShortcut(.leftArrow, modifiers: []).help("Назад на 10 секунд · ←")
        Button {
          togglePlay()
        } label: {
          Image(systemName: ended ? "arrow.counterclockwise" : playing ? "pause.fill" : "play.fill")
            .frame(width: 40, height: 40).background(accent, in: .circle)
        }.accessibilityLabel(ended ? "Повторить" : playing ? "Пауза" : "Воспроизвести")
          .keyboardShortcut(.space, modifiers: [])
        Button("Вперёд на 10 секунд", systemImage: "goforward.10") { seek(elapsed + 10) }
          .keyboardShortcut(.rightArrow, modifiers: []).help("Вперёд на 10 секунд · →")
        if movie.episode != nil {
          Button("Следующая серия", systemImage: "forward.end.fill") { select(next) }
            .disabled(next == nil).keyboardShortcut(.rightArrow, modifiers: .command).help(
              "Следующая серия · ⌘→")
        }
        Spacer()
        Button(
          "Звук", systemImage: muted || volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
        ) {
          showControls()
          muted.toggle()
          player.isMuted = muted
        }.keyboardShortcut("m", modifiers: [])
        Slider(value: $volume, in: 0...1).frame(width: 96).accessibilityLabel("Громкость")
          .onChange(of: volume) {
            player.volume = Float(volume)
            muted = false
            player.isMuted = false
          }
        Button("Полный экран", systemImage: "arrow.up.left.and.arrow.down.right") { fullscreen() }
          .keyboardShortcut("f", modifiers: []).help("Полный экран · F")
      }.buttonStyle(.plain).labelStyle(.iconOnly).font(.system(size: 19, weight: .medium))
    }.padding(.horizontal, 26).padding(.vertical, 14)
  }

  func fullscreen() { NSApp.keyWindow?.toggleFullScreen(nil) }
  func togglePlay() {
    showControls()
    if failed {
      start()
      return
    }
    if ended { seek(0) }
    if player.rate > 0 {
      player.pause()
      playing = false
      save()
    } else {
      player.play()
      playing = true
    }
  }
  func select(_ ep: Episode?) {
    guard let ep, let release = movie.release,
      let url = Offline.shared.local(release, ep) ?? ep.stream(quality)
    else { return }
    save()
    drawer = false
    movie = Movie(url: url, release: release, episode: ep)
    start()
  }
  func seek(_ time: Double) {
    showControls()
    guard let item = player.currentItem else { return }
    let target = boundedTime(time, duration: item.duration.seconds)
    ended = false
    elapsed = target
    let token = UUID()
    pending = token
    Task { @MainActor in
      guard pending == token, player.currentItem === item else { return }
      _ = await player.seek(
        to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero,
        toleranceAfter: .zero)
      if pending == token { pending = nil }
    }
  }
  func start() {
    showControls()
    player.pause()
    pending = nil
    dragging = false
    failed = false
    ended = false
    waiting = true
    playing = true
    duration = 0
    elapsed = 0
    let item = AVPlayerItem(url: movie.url)
    player.replaceCurrentItem(with: item)
    if let release = movie.release, let ep = movie.episode {
      let time = store.library.record(release, ep).position
      if time > 0 { seek(time) }
    }
    player.play()
  }
  func save() {
    let time = player.currentTime().seconds
    if !ended, pending == nil, time.isFinite, time > 0, let release = movie.release,
      let ep = movie.episode
    {
      store.library.save(release, ep, ProgressRecord(position: time))
    }
  }
}

struct VideoSurface: NSViewRepresentable {
  let player: AVPlayer
  let fullScreenChanged: (Bool) -> Void

  final class Surface: NSView {
    var fullScreenChanged: ((Bool) -> Void)?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      let center = NotificationCenter.default
      for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
        center.removeObserver(self, name: name, object: nil)
        if let window {
          center.addObserver(self, selector: #selector(updateMode), name: name, object: window)
        }
      }
      // Playback can start in a window that is already full screen.
      DispatchQueue.main.async { [weak self] in self?.updateMode() }
    }

    @objc func updateMode() {
      if let window { fullScreenChanged?(window.styleMask.contains(.fullScreen)) }
    }
  }

  func makeNSView(context: Context) -> NSView {
    let view = Surface()
    view.fullScreenChanged = fullScreenChanged
    view.layer = AVPlayerLayer(player: player)
    view.wantsLayer = true
    return view
  }
  func updateNSView(_ view: NSView, context: Context) {}
  static func dismantleNSView(_ view: NSView, coordinator: ()) {
    (view.layer as? AVPlayerLayer)?.player = nil
  }
}
