import AVFoundation
import AppKit
import SwiftUI

let accent = Color(red: 0.02, green: 0.46, blue: 0.41)
let ink = Color(red: 0.08, green: 0.15, blue: 0.21)
let sub = Color(red: 0.32, green: 0.39, blue: 0.44)
let panelLine = Color(red: 0.86, green: 0.9, blue: 0.9)
let mint = Color(red: 0.89, green: 0.96, blue: 0.94)
let paper = Color(red: 0.955, green: 0.97, blue: 0.97)

struct ActionStyle: ButtonStyle {
  var solid = false
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18).frame(
      height: 39
    )
    .foregroundStyle(solid ? .white : accent)
    .background(solid ? accent : mint, in: RoundedRectangle(cornerRadius: 11))
    .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.52)
    .contentShape(Rectangle())
  }
}
extension View {
  func panel() -> some View {
    self.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(panelLine, lineWidth: 1))
      .shadow(color: ink.opacity(0.025), radius: 5, y: 3)
  }
}
struct Poster: View {
  let url: URL?
  @State private var image: NSImage?
  var body: some View {
    ZStack {
      LinearGradient(
        colors: [mint, Color(red: 0.7, green: 0.88, blue: 0.84)], startPoint: .topLeading,
        endPoint: .bottomTrailing)
      if let image {
        Image(nsImage: image).resizable().scaledToFill()
      } else {
        Image(systemName: "play.rectangle.fill").font(.title).foregroundStyle(accent)
      }
    }.task(id: url) {
      image = nil
      guard let url else { return }
      if url.isFileURL {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 340, height: 340)
        if let frame = try? await g.image(at: .zero).image, !Task.isCancelled {
          image = NSImage(cgImage: frame, size: .zero)
        }
      } else if publicHTTPS(url) {
        let s = Media.session()
        defer { s.finishTasksAndInvalidate() }
        guard
          let (tmp, res) = try? await s.download(
            for: URLRequest(url: url),
            delegate: Transfer(redOnly: RedNote.allowed(url), douyinOnly: Douyin.allowed(url))),
          let r = res as? HTTPURLResponse, r.statusCode == 200
        else { return }
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let source = CGImageSourceCreateWithURL(tmp as CFURL, nil),
          let img = CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceThumbnailMaxPixelSize: 500,
              kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary), !Task.isCancelled
        else { return }
        image = NSImage(cgImage: img, size: .zero)
      }
    }
  }
}
struct LibraryView: View {
  @ObservedObject var m: Library
  @FocusState private var entry: Bool
  @State var confirmClear = false
  @State var showHelp = false
  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          entryPanel
          if !m.message.isEmpty {
            Label(
              m.message,
              systemImage: m.problem ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
            )
            .foregroundStyle(m.problem ? Color(red: 0.68, green: 0.24, blue: 0.06) : accent)
            .font(.system(size: 13, weight: .medium)).textSelection(.enabled).padding(
              .horizontal, 4)
          }
          if let c = m.clip { result(c) }
          recent
        }.padding(.horizontal, 30).padding(.bottom, 24).padding(.top, 5)
      }
      Divider()
      HStack(spacing: 8) {
        Image(systemName: "folder")
        Text("保存至").foregroundStyle(sub)
        Button(m.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
          NSWorkspace.shared.open(m.folder)
        }
        .help("在访达中打开").lineLimit(1).truncationMode(.middle)
        Button("更改…") { m.choose() }.foregroundStyle(accent).disabled(m.active)
        Spacer()
        Text("仅保存已获授权且平台允许下载的内容").foregroundStyle(sub)
      }.font(.system(size: 12)).padding(.horizontal, 30).frame(height: 47).background(
        .white.opacity(0.68))
    }.frame(minWidth: 735, minHeight: 600)
      .background(paper).foregroundStyle(ink).buttonStyle(.plain).tint(accent).preferredColorScheme(
        .light
      )
      .alert("使用第三方服务解析？", isPresented: $m.prompt) {
        Button("取消", role: .cancel) {}
        Button("发送链接并解析") { m.resolve() }
      } message: {
        Text(
          "将这条\(m.source?.rawValue ?? "")链接及其参数发给 \(ResolverConfig.endpoint(for: m.source)?.host ?? "外部服务")。对方可能记录请求。只发送下方网址，不提交其他文案、账号或 Cookie。请确认作品已获授权且允许下载。\n\n\(m.link?.absoluteString ?? "")"
        )
      }
      .alert("清空下载记录？", isPresented: $confirmClear) {
        Button("取消", role: .cancel) {}
        Button("仅清空列表", role: .destructive) { m.forget() }
      } message: {
        Text("本地视频文件会保留。")
      }
      .onAppear { entry = true }
  }
  var header: some View {
    HStack(spacing: 13) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
      Text("拾影").font(.system(size: 25, weight: .bold))
      Divider().frame(height: 18)
      Text("视频下载").font(.system(size: 14, weight: .medium)).foregroundStyle(sub)
      Spacer()
      Button {
        showHelp = true
      } label: {
        Label("使用说明", systemImage: "questionmark.circle")
      }.foregroundStyle(sub)
        .popover(isPresented: $showHelp, arrowEdge: .bottom) {
          VStack(alignment: .leading, spacing: 12) {
            Text("怎样保存视频？").font(.headline)
            Text("1. 复制单条公开视频的分享链接，或粘贴包含网址的整段文案。一次只处理第一个网址。")
            Text("2. 小红书在本机读取公开页面。抖音默认支持本机解析。视频号需要另配服务。外部解析需逐次确认。视频直链由本机访问。")
            Text("3. 确认文件名、格式和底部保存位置，点击下载。过期时请重新解析。")
            Text("支持 MP4 和 MOV，不移除画面水印。暂不支持图集、直播、登录受限或受保护的资源。记录仅在本机保留最近 60 条。").foregroundStyle(
              .secondary)
          }.lineSpacing(4).padding(20).frame(width: 350).fixedSize(
            horizontal: false, vertical: true)
        }
    }.padding(.horizontal, 29).padding(.top, 8).padding(.bottom, 16)
  }
  var entryPanel: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("添加视频").font(.system(size: 17, weight: .semibold))
        Spacer()
        if let s = m.source {
          Label(s.rawValue, systemImage: "link").foregroundStyle(accent).font(
            .system(size: 12, weight: .medium))
        } else {
          Text(ResolverConfig.endpoint(for: .channels) == nil ? "抖音   /   小红书   /   视频直链" : "微信视频号   /   抖音   /   小红书   /   视频直链").font(.system(size: 12)).foregroundStyle(sub)
        }
      }
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: 12).fill(paper.opacity(0.57))
        if m.text.isEmpty {
          Text("粘贴分享链接或整段分享文案…").font(.system(size: 15)).foregroundStyle(sub.opacity(0.86)).padding(
            .leading, 15
          ).padding(.top, 14).allowsHitTesting(false)
        }
        TextEditor(text: $m.text).font(.system(size: 15)).scrollContentBackground(.hidden).padding(
          .horizontal, 10
        ).padding(.vertical, 12).focused($entry).disabled(m.active)
      }.frame(height: m.clip == nil ? 94 : 64)
        .overlay(
          RoundedRectangle(cornerRadius: 12).stroke(
            entry ? accent.opacity(0.63) : panelLine, lineWidth: 1.2
          ).allowsHitTesting(false))
      HStack(spacing: 10) {
        if m.active && m.clip == nil {
          ProgressView().controlSize(.small)
          Text(m.busy).foregroundStyle(sub)
          Spacer()
          Button("取消") { m.cancel() }.buttonStyle(ActionStyle())
        } else {
          Button {
            m.paste()
            entry = true
          } label: {
            Label("粘贴", systemImage: "doc.on.clipboard")
          }.buttonStyle(ActionStyle()).disabled(m.active)
          if !m.text.isEmpty {
            Button("清空") {
              m.text = ""
              entry = true
            }.foregroundStyle(sub).padding(.horizontal, 4).disabled(m.active)
          }
          Spacer()
          if m.source == .direct {
            Text("本机直连").font(.caption).foregroundStyle(sub)
          } else if m.source == .red {
            Text("本机解析 · 仅访问小红书").font(.caption).foregroundStyle(sub)
          } else if m.source == .douyin && ResolverConfig.endpoint(for: .douyin) != nil {
            Button("本机解析") {
              entry = false
              m.resolve(localDouyin: true)
            }
            .buttonStyle(ActionStyle()).disabled(m.active).help("仅访问抖音公开分享页面及资源域名")
          } else if m.source == .douyin {
            Text("本机解析").font(.caption).foregroundStyle(sub)
          } else if m.source == .channels {
            Text(ResolverConfig.endpoint(for: .channels)?.host ?? "未配置视频号服务").font(.caption).foregroundStyle(sub)
          }
          Button {
            entry = false
            m.start()
          } label: {
            HStack {
              Text(
                ResolverConfig.endpoint(for: m.source) != nil
                  ? "第三方解析" : m.clip != nil ? "重新解析" : (m.source == .direct ? "准备下载" : "解析链接"))
              Image(systemName: "arrow.right")
            }
          }.buttonStyle(ActionStyle(solid: true)).disabled(m.active).keyboardShortcut(
            .return, modifiers: .command)
        }
      }
    }.panel()
  }
  func result(_ c: Clip) -> some View {
    HStack(spacing: 17) {
      Poster(url: c.cover).frame(width: 115, height: 138).clipShape(
        RoundedRectangle(cornerRadius: 12))
      VStack(alignment: .leading, spacing: 11) {
        HStack {
          Text(c.source.rawValue).fontWeight(.medium).foregroundStyle(accent)
          Text(c.author).foregroundStyle(sub).lineLimit(1)
          Spacer()
          if !c.caption.isEmpty {
            Button {
              m.copyCaption()
            } label: {
              Label("复制文案", systemImage: "doc.on.doc")
            }.foregroundStyle(accent)
          }
        }
        TextField("保存名称", text: $m.name).font(.system(size: 15, weight: .medium)).textFieldStyle(
          .roundedBorder
        ).disabled(m.active)
        if m.active {
          HStack {
            Text(m.busy)
            Text(formatSize(m.received) + (m.expected > 0 ? " / " + formatSize(m.expected) : ""))
              .monospacedDigit().foregroundStyle(sub)
            Spacer()
            Button("取消下载") { m.cancel() }.foregroundStyle(accent)
          }
          ProgressView(
            value: m.expected > 0 ? min(1, Double(m.received) / Double(m.expected)) : nil)
        } else if c.streams.isEmpty {
          Text("已读取作品信息，但没有验证到可用视频。")
            .foregroundStyle(sub).font(.system(size: 13)).fixedSize(
              horizontal: false, vertical: true)
        } else {
          HStack {
            Picker("格式", selection: $m.selection) {
              ForEach(c.streams.indices, id: \.self) { i in Text(c.streams[i].name).tag(i) }
            }.frame(maxWidth: 215).fixedSize()
            Spacer()
            Button {
              m.save()
            } label: {
              Label("下载视频", systemImage: "arrow.down.to.line")
            }.buttonStyle(ActionStyle(solid: true))
          }
        }
      }
    }.panel()
  }
  var recent: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("最近下载").font(.system(size: 16, weight: .semibold))
        Spacer()
        if !m.history.isEmpty { Button("清空记录") { confirmClear = true }.foregroundStyle(sub) }
      }
      if m.history.isEmpty {
        VStack(spacing: 8) {
          ZStack {
            RoundedRectangle(cornerRadius: 9).fill(accent.opacity(0.15)).frame(
              width: 56, height: 39
            ).rotationEffect(.degrees(-13)).offset(x: -5, y: -4)
            RoundedRectangle(cornerRadius: 9).fill(mint).frame(width: 56, height: 39).overlay(
              Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(accent))
            Image(systemName: "arrow.down.circle.fill").font(.system(size: 23)).symbolRenderingMode(
              .palette
            ).foregroundStyle(.white, accent).offset(x: 26, y: 15)
          }.padding(.bottom, 7)
          Text("还没有下载记录").font(.system(size: 14, weight: .medium))
          Text("下载完成后，可以在这里播放视频或在访达中定位文件。").font(.system(size: 12)).foregroundStyle(sub)
        }.frame(maxWidth: .infinity).frame(height: 144).background(
          .white.opacity(0.58), in: RoundedRectangle(cornerRadius: 16))
      } else {
        LazyVStack(spacing: 0) {
          ForEach(m.history) { row in
            HStack(spacing: 13) {
              Poster(url: row.file).frame(width: 72, height: 46).clipShape(
                RoundedRectangle(cornerRadius: 7))
              VStack(alignment: .leading, spacing: 5) {
                Text(row.file.lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(
                  1
                ).truncationMode(.middle)
                Text(
                  "\(row.platform)    ·    \(formatSize(row.size))    ·    \(Int(row.seconds.rounded())) 秒    ·    \(row.date.formatted(.dateTime.month().day().hour().minute()))"
                ).font(.system(size: 12)).foregroundStyle(sub)
              }
              Spacer()
              Button {
                m.reveal(row, play: true)
              } label: {
                Image(systemName: "play.circle").font(.title2)
              }.help("播放视频")
              Button {
                m.reveal(row)
              } label: {
                Image(systemName: "folder").font(.title3)
              }.help("在访达中显示")
            }.padding(.vertical, 11).padding(.horizontal, 15).foregroundStyle(ink)
            if row.id != m.history.last?.id { Divider().padding(.horizontal, 15) }
          }
        }.background(.white, in: RoundedRectangle(cornerRadius: 14))
      }
    }.padding(.top, 4)
  }
}

@main struct ShiyingApp: App {
  @StateObject private var library = Library()
  var body: some Scene {
    Window("拾影", id: "main") {
      LibraryView(m: library)
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 800, height: 655).windowResizability(
      .contentMinSize)
  }
}
