import SwiftUI

struct ProseText: View {
  let prose: DynamicProse
  var lineLimit: Int? = nil
  var allowsInlineSelection = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase
  @ScaledMetric private var iconHeight = 20.0
  @State private var visible = true
  @State private var playback: [CommentEmote: EmoteSequence] = [:]
  @State private var missingPictures = false
  @State private var retryCount = 0
  @State private var epoch = Date()

  private struct Load: Equatable {
    let pictures: [CommentEmote]
    let motion: Bool
    let active: Bool
    let retry: Int
  }

  var body: some View {
    let request = Load(pictures: pictures, motion: !reduceMotion, active: phase == .active && visible, retry: retryCount)
    VStack(alignment: .leading, spacing: 4) {
      let rendered = Group {
        if request.active && request.motion && playback.values.contains(where: { $0.frames.count > 1 }) {
          TimelineView(.animation(minimumInterval: 0.04)) { context in
            message(at: context.date.timeIntervalSince(epoch))
          }
        } else { message(at: 0) }
      }
      .lineLimit(lineLimit).accessibilityLabel(prose.copyText)
      if allowsInlineSelection { rendered.textSelection(.enabled) }
      else { rendered.textSelection(.disabled) }
      if missingPictures {
        Button("重新加载表情") { retryCount += 1 }.font(.caption).buttonStyle(.borderless)
      }
    }
    .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
    .task(id: request) {
      playback.removeAll()
      missingPictures = false
      guard request.active else { return }
      epoch = Date()
      var cost = 0
      for picture in request.pictures.prefix(128) {
        let animate = request.motion && cost < 4_000_000
        var sources = [picture.url] + picture.alternatives
        if !animate, let poster = picture.poster {
          sources = [poster] + sources.filter { $0 != poster }
        }
        for (index, url) in sources.enumerated() {
          if Task.isCancelled { return }
          guard let sequence = try? await EmotePlayback.shared.sequence(for: url, motion: animate) else { continue }
          if Task.isCancelled { return }
          playback[picture] = sequence
          // Some packs offer a still WebP alongside an animated GIF. Keep
          // the poster visible while checking another offered motion resource.
          let untriedMotion = sources.dropFirst(index + 1).contains { picture.motionCandidates.contains($0) }
          if !animate || sequence.frames.count > 1 || !untriedMotion { break }
        }
        cost += playback[picture]?.cost ?? 0
        if !Task.isCancelled && playback[picture] == nil { missingPictures = true }
      }
    }
    .onDisappear { playback.removeAll() }
  }

  private var pictures: [CommentEmote] {
    var seen = Set<CommentEmote>()
    return prose.runs.compactMap {
      if case .picture(let item) = $0.kind, seen.insert(item).inserted { return item }
      return nil
    }
  }

  private func message(at time: TimeInterval) -> Text {
    prose.runs.reduce(Text("")) { text, run in
      let segment = segment(run, time: time)
      return Text("\(text)\(segment)")
    }
  }

  private func segment(_ run: DynamicProse.Run, time: TimeInterval) -> Text {
    switch run.kind {
    case .picture(let item):
      guard let sequence = playback[item] else { return Text(verbatim: run.text) }
      let image = sequence.frames[sequence.index(at: time)]
      let height = iconHeight * (item.large ? 2 : 1)
      let scale = max(CGFloat(image.height) / height, CGFloat(image.width) / (height * 2.2))
      return Text(Image(decorative: image, scale: scale)).baselineOffset(-height * 0.18)
    case .target(_, let address):
      return linked(run.text, address)
    case .person(let uid):
      return linked(run.text, URL(string: "https://space.bilibili.com/\(uid)"))
    default: return Text(verbatim: run.text)
    }
  }

  private func linked(_ text: String, _ url: URL?) -> Text {
    var value = AttributedString(text)
    value.link = url
    return Text(value)
  }
}
