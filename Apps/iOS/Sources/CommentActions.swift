import SafariServices
import SwiftUI
import UIKit

enum ReplyLinkAction: String, CaseIterable, Identifiable {
  case ask, system, reader
  var id: Self { self }
  var title: String {
    switch self {
    case .ask: "显示操作菜单"
    case .system: "直接用系统打开"
    case .reader: "直接在应用内浏览"
    }
  }
}

enum ReplyTextPanel: Identifiable {
  case text(String), inspect(ReplyLink), browser(URL)
  var id: String {
    switch self {
    case .text: "text"
    case .inspect(let link): link.id
    case .browser(let url): url.absoluteString
    }
  }

  @ViewBuilder var content: some View {
    switch self {
    case .text(let message): OriginalReplySheet(message: message)
    case .inspect(let link): ReplyAddressSheet(link: link)
    case .browser(let url): SafariPage(url: url)
    }
  }
}

struct ReplyLinkButtons: View {
  let reply: Reply
  let links: [ReplyLink]
  @Binding var sheet: ReplyTextPanel?
  @AppStorage("replyLinkAction") private var policy = ReplyLinkAction.ask
  @Environment(\.openURL) private var openURL

  var body: some View {
    Group {
      if !links.isEmpty {
        ScrollView(.horizontal) {
          LazyHStack {
            ForEach(links) { item in
              Button {
                tap(item)
              } label: {
                Label(item.displayText, systemImage: item.needsReview ? "questionmark.circle" : "link")
                  .lineLimit(1).truncationMode(.middle).frame(maxWidth: 250)
              }
              .accessibilityIdentifier("reply-link-\(item.range.location)")
              .contextMenu { actions(item) }
            }
          }
        }.scrollIndicators(.hidden)
      }
      if reply.links.count == ReplyLinks.maximumLinks {
        Text("链接数量较多，其余网址可从原文中选取。").foregroundStyle(.secondary)
      } else if reply.message.utf16.count > 64000 {
        Text("评论较长，可选择正文复制网址。").foregroundStyle(.secondary)
      }
    }.font(.caption)
  }

  @ViewBuilder private func actions(_ item: ReplyLink) -> some View {
    if let address = item.originalURL {
      Button("复制链接") { UIPasteboard.general.string = address }
    }
    Button(item.needsReview ? "查看并编辑候选" : "链接操作") { sheet = .inspect(item) }
  }

  private func tap(_ item: ReplyLink) {
    guard policy != .ask, let address = item.originalURL,
          let url = ReplyLinks.webpage(address) else {
      sheet = .inspect(item)
      return
    }
    switch policy {
    case .system: openURL(url)
    case .reader: sheet = .browser(url)
    case .ask: break
    }
  }
}

private struct ReplyAddressSheet: View {
  let link: ReplyLink
  @State private var value: String
  @State private var inReader = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  init(link: ReplyLink) {
    self.link = link
    _value = State(initialValue: link.address ?? link.original)
  }

  private var destination: URL? {
    guard link.source != .incomplete || value != link.original else { return nil }
    return ReplyLinks.webpage(value)
  }

  var body: some View {
    MobileSheetNavigationStack {
      List {
        if link.needsReview {
          Section("原文") { Text(link.original).textSelection(.enabled) }
          Section {
            TextField("输入完整的网址", text: $value, axis: .vertical)
              .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
              .accessibilityIdentifier("reply-address-editor")
              .keyboardDismissButton("reply-address-editor")
          } header: {
            Text("候选地址")
          } footer: {
            Text(link.changes.joined(separator: "、"))
          }
          Button("复制原文") { UIPasteboard.general.string = link.original; dismiss() }
        } else {
          Section("链接地址") { Text(value).textSelection(.enabled) }
        }
        Section {
          Button("复制链接") { UIPasteboard.general.string = value; dismiss() }
          Button("在应用内浏览") { inReader = true }
          Button("用系统打开") {
            if let destination { openURL(destination); dismiss() }
          }
        }.disabled(destination == nil)
      }
      .navigationTitle(link.needsReview ? "可能的链接" : "链接操作")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .duoSheetAction(.cancellationAction)) { Button("取消", sheetSymbol: "xmark") { dismiss() } } }
      .sheet(isPresented: $inReader) { if let destination { SafariPage(url: destination) } }
    }.presentationDetents([.medium, .large])
  }
}

// Safari receives only the URL. Bilibili request headers and login cookies remain in the app's API session.
private struct SafariPage: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
  func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct OriginalReplySheet: View {
  let message: String
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    MobileSheetNavigationStack {
      SelectableReply(message: message)
        .padding(.horizontal).navigationTitle("选择部分文字").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .duoSheetAction(.cancellationAction)) {
            Button("关闭", sheetSymbol: "xmark") { dismiss() }.accessibilityIdentifier("reply-selection-close")
          }
          ToolbarItem(placement: .duoSheetAction(.primaryAction)) {
            Button("复制全文", sheetSymbol: "doc.on.doc") { UIPasteboard.general.string = message; dismiss() }
          }
        }
    }.presentationDetents([.medium, .large])
  }
}

private struct SelectableReply: UIViewRepresentable {
  let message: String
  func makeUIView(context: Context) -> UITextView {
    let input = UITextView()
    input.isEditable = false
    input.isSelectable = true
    input.font = .preferredFont(forTextStyle: .body)
    input.adjustsFontForContentSizeCategory = true
    input.dataDetectorTypes = []
    input.backgroundColor = .clear
    input.accessibilityIdentifier = "reply-selectable-original"
    return input
  }
  func updateUIView(_ input: UITextView, context: Context) {
    if input.text != message { input.text = message }
  }
}
