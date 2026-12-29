import Foundation

/// Parse only public metadata. No credentials, private APIs or external resolver.
enum RedNote {
  static func allowed(_ u: URL) -> Bool {
    guard publicHTTPS(u), let host = u.host?.lowercased() else { return false }
    return Source.classify(u) == .red || host == "xhscdn.com" || host.hasSuffix(".xhscdn.com")
  }

  static func asset(_ value: String?) -> URL? {
    guard var s = value?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
      return nil
    }
    if s.hasPrefix("//") { s = "https:" + s }
    if s.hasPrefix("http://") { s = "https://" + s.dropFirst(7) }
    guard let url = URL(string: s), allowed(url) else { return nil }
    return url
  }

  static func resolve(_ url: URL) async throws -> Clip {
    guard publicHTTPS(url), Source.classify(url) == .red else { throw Notice("请输入小红书笔记链接。") }
    let s = Media.session(delegate: Transfer(redOnly: true))
    defer { s.invalidateAndCancel() }
    let (data, response) = try await s.data(from: url)
    guard let http = response as? HTTPURLResponse, let final = http.url, allowed(final)
    else { throw Notice("未取得小红书页面，请检查分享链接。") }
    return try parse(data, final: final, status: http.statusCode)
  }

  static func parse(_ data: Data, final: URL, status: Int) throws -> Clip {
    let path = final.path.lowercased()
    if status == 401 || path.contains("/login") || path.contains("/signin") {
      throw Notice("小红书要求登录才能查看这条笔记。拾影仅读取公开页面，不会读取你的登录信息。")
    }
    if status == 429 || status == 403 || path.contains("captcha") || path.contains("/verify") {
      throw Notice("小红书暂时限制了访问。请稍后再试，或在小红书中打开原笔记。")
    }
    guard status == 200, !path.contains("/404") else {
      throw Notice("小红书链接未打开有效笔记（HTTP \(status)），请从原笔记重新复制链接。")
    }
    let html = String(decoding: data.prefix(3_000_000), as: UTF8.self)
    let metaPattern = try NSRegularExpression(pattern: #"(?is)<meta\s+[^>]*>"#)
    let attrPattern = try NSRegularExpression(
      pattern: #"(?is)\b(property|content|name)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    let ldPattern = try NSRegularExpression(
      pattern:
        #"(?is)<script\b[^>]*\btype\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script\s*>"#)
    func unescape(_ s: String) -> String {
      var v = s
      for pair in [
        ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&lt;", "<"), ("&gt;", ">"),
        ("&#38;", "&"), ("&amp;", "&"),
      ] {
        v = v.replacingOccurrences(of: pair.0, with: pair.1)
      }
      return v
    }
    let range = NSRange(html.startIndex..., in: html)
    var og = [String: String]()
    for tag in metaPattern.matches(in: html, range: range) {
      var attrs = [String: String]()
      for part in attrPattern.matches(in: html, range: tag.range) {
        guard let key = Range(part.range(at: 1), in: html),
          let value = Range(part.range(at: 2), in: html) ?? Range(part.range(at: 3), in: html)
        else { continue }
        attrs[html[key].lowercased()] = unescape(String(html[value]))
      }
      if let key = attrs["property"] ?? attrs["name"], let value = attrs["content"], !value.isEmpty
      {
        og[key.lowercased()] = value
      }
    }
    var video = [String: Any]()
    for match in ldPattern.matches(in: html, range: range) {
      guard let r = Range(match.range(at: 1), in: html),
        let record = try? JSONSerialization.jsonObject(with: Data(html[r].utf8)) as? [String: Any],
        record["@type"] as? String == "VideoObject"
      else { continue }
      video = record
      break
    }
    let candidates = [
      video["contentUrl"] as? String, og["og:video:secure_url"], og["og:video:url"], og["og:video"],
    ]
    guard
      let url = candidates.compactMap(asset).first(where: {
        !["m3u8", "mpd", "html"].contains($0.pathExtension.lowercased())
      })
    else {
      if let kind = og["og:type"], kind.hasPrefix("article") || kind.hasPrefix("image") {
        throw Notice("这是图文笔记，页面没有可下载的视频。")
      }
      throw Notice("小红书公开页面没有提供可用的视频地址。请检查笔记类型及可见范围，或从原笔记重新复制链接。")
    }
    var title = og["og:title"] ?? video["name"] as? String ?? "小红书视频"
    if title.hasSuffix(" - 小红书") { title.removeLast(" - 小红书".count) }
    let description = og["og:description"] ?? video["description"] as? String ?? ""
    let cover = asset(video["thumbnailUrl"] as? String) ?? asset(og["og:image"])
    let author = (video["author"] as? [String: Any])?["name"] as? String ?? og["author"] ?? ""
    return Clip(
      source: .red, title: title, author: author, caption: description, cover: cover,
      streams: [Stream(name: og["og:videoquality"] ?? "原始视频", url: url)])
  }
}
