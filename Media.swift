import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct Notice: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

enum Source: String {
  case channels = "微信视频号"
  case douyin = "抖音"
  case red = "小红书"
  case direct = "视频直链"
  static func classify(_ url: URL) -> Source {
    let host = url.host?.lowercased() ?? ""
    func matches(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
    if ["weixin.qq.com", "channels.weixin.qq.com"].contains(host) { return .channels }
    if matches("douyin.com") || matches("iesdouyin.com") { return .douyin }
    if matches("xiaohongshu.com") || matches("xhslink.com") { return .red }
    return .direct
  }
  var usesResolver: Bool { self == .channels || self == .douyin }
  static func extract(_ raw: String) -> URL? {
    // Chat and Markdown exports sometimes escape punctuation in a plain share URL.
    let text = raw.replacingOccurrences(of: #"\:"#, with: ":")
      .replacingOccurrences(of: #"\/"#, with: "/")
      .replacingOccurrences(of: #"\&"#, with: "&")
      .replacingOccurrences(of: "\u{200B}", with: "")
      .replacingOccurrences(of: "\u{FEFF}", with: "")
    let pattern = #"(?i)https?://[^\s<>「」【】《》“”‘’，。！？；、（）"'\u4e00-\u9fff]+"#
    guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
    var s = String(text[range])
    while let c = s.last, ".,;!)]}".contains(c) { s.removeLast() }
    guard var c = URLComponents(string: s), c.user == nil, c.password == nil, let h = c.host,
      !h.isEmpty
    else { return nil }
    c.fragment = nil
    if c.scheme?.lowercased() == "http", let u = c.url, classify(u) != .direct {
      c.scheme = "https"
    }
    return c.url
  }
}
func publicHTTPS(_ u: URL) -> Bool {
  guard let h = u.host?.lowercased(), u.scheme?.lowercased() == "https", u.user == nil,
    u.password == nil,
    u.port == nil || u.port == 443, h.contains("."), !h.hasSuffix(".local"),
    !h.hasSuffix(".localhost"),
    h.range(of: #"^[a-z0-9.-]+\.[a-z]{2,}$"#, options: .regularExpression) != nil
  else { return false }
  return true
}
struct Stream: Hashable {
  let name: String
  let url: URL
}
struct Clip {
  let source: Source
  let title: String
  let author: String
  let caption: String
  let cover: URL?
  let streams: [Stream]
  static func decode(_ bytes: Data, source: Source) throws -> Clip {
    typealias Dict = [String: Any]
    guard let root = (try? JSONSerialization.jsonObject(with: bytes)) as? Dict else {
      throw Notice("解析服务没有返回可识别的数据，请稍后重试。")
    }
    guard root["ok"] as? Bool != false, let d = root["data"] as? Dict else {
      throw Notice("未获取到视频。请检查分享链接是否有效、作品是否公开且允许下载。")
    }
    func str(_ keys: [String], _ obj: Dict) -> String {
      for k in keys { if let s = obj[k] as? String, !s.isEmpty { return s } }
      return ""
    }
    func media(_ s: String) -> URL? {
      guard !s.isEmpty, let u = URL(string: s), publicHTTPS(u) else { return nil }
      return u
    }
    let desc = str(["description", "title", "desc", "caption"], d)
    if source == .douyin {
      let candidates =
        [str(["download_url"], d)] + (d["alternatives"] as? [Dict] ?? []).map { str(["url"], $0) }
      var choices = [Stream]()
      for value in candidates {
        guard let u = Douyin.asset(value), !choices.contains(where: { $0.url == u }) else {
          continue
        }
        choices.append(Stream(name: choices.isEmpty ? "默认视频" : "备用地址 \(choices.count)", url: u))
        if choices.count == 4 { break }
      }
      guard !choices.isEmpty else { throw Notice("未返回有效的抖音视频地址。可试用「本机解析」。") }
      let title = str(["title", "description"], d)
      return Clip(
        source: .douyin, title: title.isEmpty ? "抖音视频" : title,
        author: str(["author", "nickname"], d), caption: desc,
        cover: Douyin.asset(str(["cover_url"], d)), streams: choices)
    }
    let author = str(["author", "nickname", "author_name"], d)
    var streams = [Stream]()
    func add(_ label: String, _ s: String) {
      guard let u = media(s), !streams.contains(where: { $0.url == u }) else { return }
      streams.append(Stream(name: label, url: u))
    }
    for obj in [d, d["video"] as? Dict ?? [:]] {
      add("H.264 · 兼容优先", str(["h264_url", "h264Url"], obj))
      add("H.265 · 节省空间", str(["h265_url", "h265Url", "hevc_url"], obj))
      add(
        "默认视频",
        str(
          [
            "video_url", "download_url", "play_url", "mp4_url", "videoUrl", "downloadUrl",
            "playUrl", "url",
          ], obj))
    }
    if streams.isEmpty { throw Notice("没有找到可用的视频文件。图文、直播、受限内容或分段视频暂不支持。") }
    let first = desc.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
    return Clip(
      source: source, title: first.isEmpty ? (author.isEmpty ? source.rawValue : author) : first,
      author: author, caption: desc, cover: media(str(["cover_url", "cover", "coverUrl"], d)),
      streams: streams)
  }
}
func fileStem(_ s: String) -> String {
  let ban = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
  let clean = s.components(separatedBy: ban).joined(separator: " ").trimmingCharacters(
    in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
  var v = ""
  for char in clean.prefix(48) {
    if v.utf8.count + String(char).utf8.count > 155 { break }
    v.append(char)
  }
  return v.isEmpty ? "视频" : v
}
func formatSize(_ n: Int64) -> String {
  ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}
typealias ProgressBlock = @Sendable (Int64, Int64) -> Void
final class Transfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  let report: ProgressBlock
  let redirects: Bool
  let redOnly: Bool
  let douyinOnly: Bool
  init(
    redirects: Bool = true, redOnly: Bool = false, douyinOnly: Bool = false,
    report: @escaping ProgressBlock = { _, _ in }
  ) {
    self.redOnly = redOnly
    self.douyinOnly = douyinOnly
    self.report = report
    self.redirects = redirects
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    if douyinOnly {
      guard redirects, let u = request.url, let https = Douyin.asset(u.absoluteString) else {
        completionHandler(nil)
        return
      }
      var next = request
      next.url = https
      completionHandler(next)
      return
    }
    completionHandler(
      redirects && request.url.map(redOnly ? RedNote.allowed : publicHTTPS) == true ? request : nil)
  }
  // A completion-handler download suppresses the delegate's intermediate progress callbacks.
  // Each instance owns exactly one transfer and receives events on its serial delegate queue.
  private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
  func fetch(_ url: URL) async throws -> (URL, URLResponse) {
    let s = Media.session(delegate: self)
    defer { s.finishTasksAndInvalidate() }
    let job = s.downloadTask(with: url)
    return try await withTaskCancellationHandler(
      operation: {
        try await withCheckedThrowingContinuation { c in
          s.delegateQueue.addOperation {
            self.continuation = c
            if job.state == .canceling || job.state == .completed {
              self.finish(.failure(CancellationError()))
            } else {
              job.resume()
            }
          }
        }
      }, onCancel: { job.cancel() })
  }
  private func finish(_ result: Result<(URL, URLResponse), Error>) {
    let pending = continuation
    continuation = nil
    pending?.resume(with: result)
  }
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    guard let res = downloadTask.response, continuation != nil else { return }
    let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
      try FileManager.default.moveItem(at: location, to: staged)
      finish(.success((staged, res)))
    } catch { finish(.failure(error)) }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if continuation != nil { finish(.failure(error ?? URLError(.badServerResponse))) }
  }
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) { report(totalBytesWritten, totalBytesExpectedToWrite) }
}
enum ResolverConfig {
  // Leave unset unless you operate or have permission to use the service.
  static let channelsURL: URL? = nil
  static let douyinURL: URL? = nil

  static func endpoint(for source: Source?) -> URL? {
    let url: URL?
    switch source {
    case .channels: url = channelsURL
    case .douyin: url = douyinURL
    default: return nil
    }
    guard let url, publicHTTPS(url), url.query == nil, url.fragment == nil else { return nil }
    return url
  }
}

enum Media {
  static func session(delegate: URLSessionDelegate? = nil) -> URLSession {
    let c = URLSessionConfiguration.ephemeral
    c.httpShouldSetCookies = false
    c.httpCookieStorage = nil
    c.urlCredentialStorage = nil
    c.urlCache = nil
    c.timeoutIntervalForRequest = 45
    c.timeoutIntervalForResource = 7200
    return URLSession(configuration: c, delegate: delegate, delegateQueue: nil)
  }
  static func resolve(_ url: URL) async throws -> Clip {
    guard publicHTTPS(url) else { throw Notice("请输入公开的 HTTPS 分享链接或 MP4、MOV 文件直链。") }
    let src = Source.classify(url)
    if src == .red { return try await RedNote.resolve(url) }
    if src == .direct {
      let name = url.deletingPathExtension().lastPathComponent
      return Clip(
        source: src, title: name.isEmpty || name.count > 70 ? "视频" : name, author: url.host ?? "",
        caption: "", cover: nil, streams: [Stream(name: "原始文件", url: url)])
    }
    let request = try resolverRequest(url)
    let s = session()
    defer { s.finishTasksAndInvalidate() }
    let (data, res) = try await s.data(for: request, delegate: Transfer(redirects: false))
    let code = (res as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else {
      if src == .douyin { throw Notice("抖音解析服务未能读取该作品（HTTP \(code)）。可点「本机解析」读取公开分享页。") }
      throw Notice("解析服务暂时无法处理该链接（HTTP \(code)）。请检查链接或稍后再试。")
    }
    return try Clip.decode(data, source: src)
  }
  static func resolverRequest(_ url: URL) throws -> URLRequest {
    let src = Source.classify(url)
    guard publicHTTPS(url), src.usesResolver else { throw Notice("该链接仅在本机处理。") }
    guard let endpoint = ResolverConfig.endpoint(for: src) else {
      throw Notice("当前版本未配置该平台的外部解析服务。")
    }
    return try makeRequest(url, endpoint: endpoint)
  }
  static func makeRequest(_ url: URL, endpoint: URL) throws -> URLRequest {
    let src = Source.classify(url)
    guard publicHTTPS(url), src.usesResolver, publicHTTPS(endpoint) else {
      throw Notice("服务地址或分享链接无效。")
    }
    var payload = ["url": url.absoluteString]
    if src == .douyin { payload["platform"] = "douyin" }
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.httpBody = try JSONSerialization.data(withJSONObject: payload)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    return req
  }
  static func validate(_ url: URL) async throws -> Double {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    let secs = try await asset.load(.duration).seconds
    guard !tracks.isEmpty, secs.isFinite, secs > 0 else { throw Notice("文件缺少可播放的视频轨道。") }
    return secs
  }
  static func save(_ stream: Stream, name: String, folder: URL, progress: @escaping ProgressBlock)
    async throws -> (URL, Int64, Double)
  {
    guard publicHTTPS(stream.url) else { throw Notice("仅支持公开的 HTTPS 视频地址。") }
    try Task.checkCancellation()
    let (tmp, res) = try await Transfer(
      redOnly: RedNote.allowed(stream.url), douyinOnly: Douyin.allowed(stream.url), report: progress
    )
    .fetch(stream.url)
    let fm = FileManager.default
    defer { try? fm.removeItem(at: tmp) }
    guard let http = res as? HTTPURLResponse, http.statusCode == 200 else {
      throw Notice("视频地址不可用或已过期，请重新解析分享链接。")
    }
    let handle = try FileHandle(forReadingFrom: tmp)
    let head = try handle.read(upToCount: 32) ?? Data()
    try handle.close()
    let count = (try fm.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0
    guard head.count >= 12,
      ["ftyp", "moov", "mdat", "wide", "free"].contains(
        String(decoding: head[4..<8], as: UTF8.self))
    else {
      throw Notice("返回内容不是 MP4 或 MOV 文件。请使用视频直链或受支持的分享链接。")
    }
    if http.expectedContentLength > 0 && http.value(forHTTPHeaderField: "Content-Encoding") == nil
      && count != http.expectedContentLength
    {
      throw Notice("文件未完整下载，请重试。")
    }
    let ext = String(decoding: head[8..<12], as: UTF8.self) == "qt  " ? "mov" : "mp4"
    let stage = folder.appendingPathComponent(".shiying-\(UUID().uuidString).\(ext)")
    try fm.moveItem(at: tmp, to: stage)
    defer { try? fm.removeItem(at: stage) }
    let length = try await validate(stage)
    try Task.checkCancellation()
    let base = fileStem(name)
    for n in 1...9999 {
      let target = folder.appendingPathComponent(base + (n == 1 ? "" : " (\(n))") + "." + ext)
      do {
        try fm.moveItem(at: stage, to: target)
        return (target, count, length)
      } catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
    }
    throw Notice("文件夹中的同名视频过多，请更换保存名称。")
  }
}
