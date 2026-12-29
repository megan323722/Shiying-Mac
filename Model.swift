import AVKit
import SwiftUI

struct Saved: Codable, Identifiable {
  let id: UUID
  let path: String
  let platform: String
  let size: Int64
  let seconds: Double
  let date: Date
  var file: URL { URL(fileURLWithPath: path) }
}
@MainActor final class Library: ObservableObject {
  @Published var text = "" { didSet { if text != oldValue { invalidate() } } }
  @Published var clip: Clip?
  @Published var name = ""
  @Published var selection = 0
  @Published var message = ""
  @Published var problem = false
  @Published var busy = ""
  @Published var received: Int64 = 0
  @Published var expected: Int64 = 0
  @Published var prompt = false
  @Published var history = [Saved]()
  @Published var folder: URL
  private var token = UUID()
  private var task: Task<Void, Never>?
  private let defaults = UserDefaults.standard
  var link: URL? { Source.extract(text) }
  var source: Source? { link.map(Source.classify) }
  var active: Bool { !busy.isEmpty }
  init() {
    folder =
      defaults.url(forKey: "folder")
      ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    if let data = defaults.data(forKey: "saved"),
      let rows = try? JSONDecoder().decode([Saved].self, from: data)
    {
      history = rows
    }
  }
  func setMessage(_ s: String, _ fail: Bool = false) {
    message = s
    problem = fail
  }
  func invalidate() {
    token = UUID()
    task?.cancel()
    task = nil
    clip = nil
    busy = ""
    name = ""
    selection = 0
    setMessage("")
  }
  func cancel() {
    task?.cancel()
    busy = "正在取消"
  }
  func paste() {
    guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else {
      setMessage("剪贴板中没有文字链接。", true)
      return
    }
    text = s
  }
  func copyCaption() {
    guard let c = clip else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(c.caption, forType: .string)
    setMessage("文案已复制到剪贴板。")
  }
  func choose() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true
    panel.directoryURL = folder
    panel.prompt = "选择文件夹"
    if panel.runModal() == .OK, let u = panel.url {
      folder = u
      defaults.set(u, forKey: "folder")
    }
  }
  func start() {
    guard !active else { return }
    guard let u = link, publicHTTPS(u) else {
      setMessage("请粘贴含 HTTPS 链接的分享文案或视频直链。", true)
      return
    }
    let src = Source.classify(u)
    if ResolverConfig.endpoint(for: src) != nil {
      prompt = true
    } else if src == .channels {
      setMessage("此版本未配置视频号解析服务。", true)
    } else {
      resolve(localDouyin: src == .douyin)
    }
  }
  func failed(_ error: Error) {
    if Task.isCancelled || (error as? URLError)?.code == .cancelled {
      setMessage("已取消。")
    } else if error is URLError {
      setMessage("网络请求失败。请检查网络，或稍后重新解析。", true)
    } else {
      setMessage(error.localizedDescription, true)
    }
  }
  func resolve(localDouyin: Bool = false) {
    guard !active, let url = link else { return }
    invalidate()
    busy = "正在解析"
    let marker = token
    task = Task {
      defer {
        if marker == token {
          busy = ""
          task = nil
        }
      }
      do {
        let result = try await (localDouyin ? Douyin.resolve(url) : Media.resolve(url))
        try Task.checkCancellation()
        guard marker == token else { return }
        name = fileStem(result.title)
        clip = result
      } catch { if marker == token { failed(error) } }
    }
  }
  func persist() { defaults.set(try? JSONEncoder().encode(history), forKey: "saved") }
  func forget() {
    history = []
    persist()
  }
  func reveal(_ item: Saved, play: Bool = false) {
    guard FileManager.default.fileExists(atPath: item.path) else {
      setMessage("视频已移动或删除，请检查保存文件夹。", true)
      return
    }
    if play {
      NSWorkspace.shared.open(item.file)
    } else {
      NSWorkspace.shared.activateFileViewerSelecting([item.file])
    }
  }
  func save() {
    guard !active, let c = clip, c.streams.indices.contains(selection) else { return }
    let stream = c.streams[selection]
    let directory = folder
    let stem = name.isEmpty ? c.title : name
    received = 0
    expected = 0
    setMessage("")
    busy = "正在下载"
    token = UUID()
    let marker = token
    task = Task {
      defer {
        busy = ""
        task = nil
      }
      do {
        let (file, size, duration) = try await Media.save(stream, name: stem, folder: directory) {
          [weak self] bytes, total in
          Task { @MainActor [weak self] in
            guard let self, self.token == marker, self.busy == "正在下载" else { return }
            self.received = max(bytes, self.received)
            self.expected = total
          }
        }
        history.insert(
          Saved(
            id: UUID(), path: file.path, platform: c.source.rawValue, size: size, seconds: duration,
            date: Date()), at: 0)
        history = Array(history.prefix(60))
        persist()
        clip = nil
        text = ""
        setMessage("已保存  ·  \(file.lastPathComponent)")
      } catch { failed(error) }
    }
  }
}
