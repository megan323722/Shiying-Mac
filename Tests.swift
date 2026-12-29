import AVFoundation
import Foundation

@main struct Tests {
  static func main() async {
    do { try await run() } catch {
      print("ERROR", error.localizedDescription)
      exit(1)
    }
  }
  static func run() async throws {
    for (text, expected) in [
      ("样例 https://weixin.qq.com/sph/example。", Source.channels),
      ("1.2 https://v.douyin.com/test/ 复制", .douyin), ("笔记http://xhslink.com/a/token，", .red),
      ("https://www.xiaohongshu.com/explore/xx?xsec_token=abc%3D&xsec_source=pc_share", .red),
      ("https://example.com/test.mp4", .direct),
    ] {
      guard let url = Source.extract(text) else { fatalError("extract") }
      precondition(Source.classify(url) == expected && publicHTTPS(url))
    }
    let dy = Source.extract("抖音测试 https://v.douyin.com/aB_C-2/ 复制此链接，打开【抖音】")!
    if ResolverConfig.endpoint(for: .douyin) == nil {
      precondition((try? Media.resolverRequest(dy)) == nil)
    }
    let wxLink = URL(string: "https://weixin.qq.com/sph/example")!
    if ResolverConfig.endpoint(for: .channels) == nil {
      precondition((try? Media.resolverRequest(wxLink)) == nil)
    }
    let request = try Media.makeRequest(dy, endpoint: URL(string: "https://example.org/api/media/resolve")!)
    let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
    precondition(request.url?.absoluteString == "https://example.org/api/media/resolve")
    precondition(
      body == ["url": dy.absoluteString, "platform": "douyin"] && request.httpMethod == "POST")
    let wx = try Media.makeRequest(wxLink, endpoint: URL(string: "https://example.org/api/resolve")!)
    let wxBody = try JSONSerialization.jsonObject(with: wx.httpBody!) as! [String: String]
    precondition(wx.url?.path == "/api/resolve" && wxBody.count == 1 && wxBody["platform"] == nil)
    let response =
      #"{"ok":true,"data":{"platform":"douyin","title":"抖音样例","description":"分享文案","download_url":"http://a.douyinvod.com/1","alternatives":[{"url":"https://a.douyinvod.com/1"},{"url":"https://a.zjcdn.com/2"},{"url":"https://a.zjcdn.com.example.com/bad"}]}}"#
    let resolved = try Clip.decode(Data(response.utf8), source: .douyin)
    precondition(
      resolved.title == "抖音样例" && resolved.caption == "分享文案" && resolved.streams.count == 2
        && resolved.streams[0].url.scheme == "https")
    let local =
      #"<script>window._ROUTER_DATA = {"loaderData":{"video":{"videoInfoRes":{"item_list":[{"aweme_id":"1234567890123456789","desc":"演示","author":{"nickname":"作者"},"video":{"play_addr":{"url_list":["https://aweme.snssdk.com/example"]}}}]}}}};</script>"#
    let share = try Douyin.sharePage(
      URL(string: "https://www.douyin.com/video/1234567890123456789")!)
    precondition(share.path.contains("/share/video/"))
    let clipLocal = try Douyin.parse(Data(local.utf8), final: share, status: 200)
    precondition(clipLocal.title == "演示" && clipLocal.author == "作者")
    precondition((try? Douyin.parse(Data(local.utf8), final: share, status: 403)) == nil)
    precondition(
      (try? Douyin.parse(
        Data(local.replacingOccurrences(of: "1234567890123456789", with: "123").utf8), final: share,
        status: 200)) == nil)
    precondition((try? Media.resolverRequest(URL(string: "https://xhslink.com/o/test")!)) == nil)
    print("PASS Douyin and WeChat endpoints / local share / candidate URLs / restricted pages")
    let redInput = #"小红薯们，视频分享 https\://xhslink.com/o/example 先复制这段，去【小红书】看看有多精彩\~"#
    let redURL = Source.extract(redInput)!
    precondition(redURL.absoluteString == "https://xhslink.com/o/example")
    precondition(
      !Source.classify(redURL).usesResolver && Source.channels.usesResolver
        && Source.douyin.usesResolver)
    precondition(Source.extract("https://xhslink.com/o/aB\u{200B}12。")?.path == "/o/aB12")
    let page =
      #"<meta content="笔记标题 - 小红书" property="og:title"><meta property="og:description" content="A &amp; B"><meta property="og:image" content="http://pic.xhscdn.com/img"><meta property="og:video" content="https://v.xhscdn.com/a.mp4?a=1&amp;b=2">"#
    let red = try RedNote.parse(Data(page.utf8), final: redURL, status: 200)
    precondition(red.title == "笔记标题" && red.caption == "A & B" && red.cover?.scheme == "https")
    precondition(red.streams.first?.url.query == "a=1&b=2")
    let ld =
      #"<script type="application/ld+json">{"@type":"VideoObject","name":"视频","contentUrl":"https://v.xhscdn.com/sample.mp4"}</script>"#
    let alt = try RedNote.parse(Data(ld.utf8), final: redURL, status: 200)
    precondition(alt.streams.first?.url.lastPathComponent == "sample.mp4")
    for (url, status, body) in [
      (redURL, 403, page), (URL(string: "https://www.xiaohongshu.com/login")!, 200, page),
      (redURL, 200, ""),
      (redURL, 200, page.replacingOccurrences(of: "v.xhscdn.com", with: "xhscdn.com.example.org")),
    ] {
      precondition((try? RedNote.parse(Data(body.utf8), final: url, status: status)) == nil)
    }
    print("PASS Xiaohongshu local parsing / Open Graph / JSON-LD / restricted pages / host checks")
    precondition(Source.extract("没有链接") == nil)
    precondition(!publicHTTPS(URL(string: "https://127.0.0.1/test")!))
    precondition(!publicHTTPS(URL(string: "https://user:pass@example.com")!))
    precondition(fileStem("../../a").contains("/") == false)
    let json =
      #"{"ok":true,"data":{"author":"样例","description":"测试视频","cover_url":"https://example.com/cover.jpg","h264_url":"https://finder.video.qq.com/a","h265_url":"https://finder.video.qq.com/b"}}"#
    let c = try Clip.decode(Data(json.utf8), source: .channels)
    precondition(c.streams.count == 2 && c.author == "样例" && c.caption == "测试视频")
    precondition((try? Clip.decode(Data("<html>".utf8), source: .channels)) == nil)
    print("PASS input / domains / file names / two formats / invalid response")
    guard CommandLine.arguments.count > 1 else { return }
    let link = Source.extract(CommandLine.arguments[1])!
    let clip = try await Media.resolve(link)
    let folder =
      CommandLine.arguments.count > 2
      ? URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
      : FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let base = clip.source == .direct ? "flower" : "拾影验收 · " + clip.title
    if clip.source == .direct {
      try Data("original".utf8).write(
        to: folder.appendingPathComponent("flower.mp4"), options: .withoutOverwriting)
    }
    let file = try await Media.save(clip.streams[0], name: base, folder: folder) { bytes, total in
      print("progress", bytes, total)
    }
    let asset = AVURLAsset(url: file.0)
    let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
    print(
      "PASS download", file.0.lastPathComponent, file.1, file.2, frame.width, frame.height,
      clip.streams.count)
    if clip.source == .direct {
      precondition(file.0.lastPathComponent == "flower (2).mp4")
      let other = try String(
        contentsOf: folder.appendingPathComponent("flower.mp4"), encoding: .utf8)
      precondition(other == "original")
      let cancellation = Task {
        try await Media.save(clip.streams[0], name: "cancelled", folder: folder) { _, _ in }
      }
      cancellation.cancel()
      let _ = try? await cancellation.value
      precondition(
        !FileManager.default.fileExists(atPath: folder.appendingPathComponent("cancelled.mp4").path)
      )
      print("PASS cancel / existing file preserved")
    }
  }
}
