import Foundation

enum Douyin {
  typealias Dict = [String: Any]
  static func allowed(_ url: URL) -> Bool {
    guard publicHTTPS(url), let host = url.host?.lowercased() else { return false }
    return [
      "douyin.com", "iesdouyin.com", "douyinvod.com", "douyinpic.com", "snssdk.com", "zjcdn.com",
      "byteimg.com", "ixigua.com", "bytecdn.cn", "douyincdn.com",
    ].contains { host == $0 || host.hasSuffix("." + $0) }
  }
  static func asset(_ raw: String) -> URL? {
    var address = raw
    if address.hasPrefix("//") { address = "https:" + address }
    if address.hasPrefix("http://") { address = "https://" + address.dropFirst(7) }
    guard let url = URL(string: address), allowed(url) else { return nil }
    return url
  }
  static func sharePage(_ url: URL) throws -> URL {
    guard publicHTTPS(url), Source.classify(url) == .douyin else { throw Notice("请使用抖音单条作品的分享链接。") }
    let parts = url.pathComponents
    if parts.contains("note") || parts.contains("slides") { throw Notice("这是抖音图文链接，目前只支持单条视频。") }
    if url.host == "live.douyin.com" || parts.contains("user") || parts.contains("live") {
      throw Notice("请在单条视频中点分享，复制作品链接。主页和直播暂不支持。")
    }
    if let pos = parts.firstIndex(of: "video"), parts.indices.contains(pos + 1),
      parts[pos + 1].range(of: #"^[0-9]{10,24}$"#, options: .regularExpression) != nil,
      !parts.contains("share"),
      let share = URL(string: "https://www.iesdouyin.com/share/video/" + parts[pos + 1] + "/")
    {
      return share
    }
    return url
  }
  static func resolve(_ url: URL) async throws -> Clip {
    var request = URLRequest(url: try sharePage(url))
    request.setValue(
      "Shiying/1.2 (Macintosh; Mobile) AppleWebKit/605.1.15 Mobile",
      forHTTPHeaderField: "User-Agent")
    let session = Media.session(delegate: Transfer(douyinOnly: true))
    defer { session.invalidateAndCancel() }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, let final = http.url, allowed(final) else {
      throw Notice("未能打开抖音公开分享页。")
    }
    let clip = try parse(data, final: final, status: http.statusCode)
    if let url = clip.streams.first?.url, await readable(url, session: session) { return clip }
    try Task.checkCancellation()
    return Clip(
      source: .douyin, title: clip.title, author: clip.author, caption: clip.caption,
      cover: clip.cover, streams: [])
  }
  static func readable(_ url: URL, session: URLSession) async -> Bool {
    var request = URLRequest(url: url)
    request.setValue("bytes=0-63", forHTTPHeaderField: "Range")
    request.timeoutInterval = 10
    do {
      let (bytes, response) = try await session.bytes(for: request)
      defer { bytes.task.cancel() }
      guard let r = response as? HTTPURLResponse, [200, 206].contains(r.statusCode) else {
        return false
      }
      var data = [UInt8]()
      for try await byte in bytes.prefix(12) { data.append(byte) }
      return data.count == 12
        && ["ftyp", "moov", "mdat", "wide", "free"].contains(
          String(decoding: data[4..<8], as: UTF8.self))
    } catch { return false }
  }
  static func parse(_ data: Data, final: URL, status: Int) throws -> Clip {
    guard allowed(final) else { throw Notice("分享链接跳转到了抖音以外的网站。") }
    if [401, 403, 429].contains(status)
      || ["login", "verify", "captcha"].contains(where: { final.pathComponents.contains($0) })
    {
      throw Notice("该页面要求登录或验证，拾影仅读取公开内容。")
    }
    let missing = Notice("抖音公开页没有提供可用的视频。请检查作品是否公开，或重新复制单条视频的分享链接。")
    guard status == 200 else { throw Notice("抖音分享页暂时无法打开（HTTP \(status)）。") }
    let page = String(decoding: data.prefix(4_000_000), as: UTF8.self)
    // Read the JSON data published in the share page without executing scripts.
    guard let start = page.range(of: #"window\._ROUTER_DATA\s*=\s*"#, options: .regularExpression),
      let end = page.range(
        of: "</script>", options: .caseInsensitive, range: start.upperBound..<page.endIndex)
    else { throw missing }
    let json = String(page[start.upperBound..<end.lowerBound]).trimmingCharacters(
      in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ";")))
    guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? Dict,
      let loaded = root["loaderData"] as? Dict
    else { throw missing }
    let expectedID = final.pathComponents.last(where: { $0 != "/" }).flatMap {
      $0.allSatisfy(\.isNumber) ? $0 : nil
    }
    for case let entry as Dict in loaded.values {
      guard let info = entry["videoInfoRes"] as? Dict, let list = info["item_list"] as? [Dict],
        let item = list.first(where: {
          expectedID == nil || $0["aweme_id"] as? String == expectedID
        })
      else { continue }
      if let images = item["images"] as? [Any], !images.isEmpty {
        throw Notice("这是抖音图文作品，目前只支持单条视频。")
      }
      if (item["aweme_control"] as? Dict)?["can_download"] as? Bool == false
        || (item["status"] as? Dict)?["allow_download"] as? Bool == false
      {
        throw Notice("作品不允许下载。")
      }
      guard let video = item["video"] as? Dict else { continue }
      func resource(_ key: String) -> URL? {
        let address = video[key] as? Dict
        return (address?["url_list"] as? [String])?.compactMap(asset).first
      }
      guard let address = resource("download_addr") ?? resource("play_addr") else { continue }
      let text = item["desc"] as? String ?? ""
      let author = (item["author"] as? Dict)?["nickname"] as? String ?? ""
      let title = text.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? "抖音视频"
      return Clip(
        source: .douyin, title: title, author: author, caption: text, cover: resource("cover"),
        streams: [Stream(name: "分享页视频", url: address)])
    }
    throw missing
  }
}
