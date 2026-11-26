import SwiftUI

struct MobileBrandIcon: View {
  let size: CGFloat

  private static let icon: UIImage? = {
    let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
    let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
    let files = primary?["CFBundleIconFiles"] as? [String] ?? []
    return files.reversed().lazy.compactMap { UIImage(named: $0) }.first
  }()

  var body: some View {
    Group {
      if let icon = Self.icon {
        Image(uiImage: icon).resizable().scaledToFit()
      } else {
        Image(systemName: "play.rectangle.fill").resizable().scaledToFit().foregroundStyle(biliPink)
      }
    }
    .frame(width: size, height: size)
    .clipShape(.rect(cornerRadius: size * 0.24))
    .accessibilityHidden(true)
  }
}

/// A wide editorial card with its action and metadata aligned over the image.
struct MobileShowcaseHero: View {
  let title: String
  let cover: String
  var subtitle = ""
  var summary = ""
  let actionTitle: String
  var actionIcon = "play.fill"
  let onOpen: () -> Void

  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Color.clear
      .aspectRatio(1.85, contentMode: .fit)
      .frame(minHeight: typeSize.isAccessibilitySize ? 370 : 268, maxHeight: 415)
      .frame(maxWidth: .infinity)
      .overlay {
        Thumbnail(url: cover, placeholder: "film")
          .background(Color(red: 0.15, green: 0.12, blue: 0.19))
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .overlay {
        ZStack {
          LinearGradient(stops: [
            .init(color: .black.opacity(0.02), location: 0),
            .init(color: .black.opacity(0.12), location: 0.30),
            .init(color: .black.opacity(0.74), location: 0.76),
            .init(color: .black.opacity(0.94), location: 1)
          ], startPoint: .top, endPoint: .bottom)
          LinearGradient(colors: [.black.opacity(0.36), .clear], startPoint: .leading, endPoint: .trailing)
        }.allowsHitTesting(false)
      }
      .overlay(alignment: .bottomLeading) {
        VStack(alignment: .leading, spacing: 8) {
          Text(title).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.72)
            .accessibilityAddTraits(.isHeader)
          if !subtitle.isEmpty {
            Text(subtitle).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.86)).lineLimit(1)
          }
          if !summary.isEmpty && !typeSize.isAccessibilitySize {
            Text(summary).font(.subheadline).foregroundStyle(.white.opacity(0.89)).lineLimit(2)
          }
          Button(action: onOpen) {
            Label(actionTitle, systemImage: actionIcon)
              .font(.subheadline.weight(.bold)).foregroundStyle(Color(red: 0.16, green: 0.08, blue: 0.17))
              .padding(.horizontal, 16).frame(minHeight: 44)
              .background(Color(red: 1, green: 0.88, blue: 0.94), in: .rect(cornerRadius: 12))
              .contentShape(.rect)
          }.buttonStyle(.plain).accessibilityIdentifier("showcase-hero-action")
        }
        .frame(maxWidth: 480, alignment: .leading)
        .foregroundStyle(.white)
        .padding(16)
      }
      .clipShape(.rect(cornerRadius: 18))
      .contentShape(.rect)
      .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.16)).allowsHitTesting(false) }
  }
}

struct MobileShowcaseShelf<Item: Identifiable, Card: View>: View {
  let title: String
  let items: [Item]
  @ViewBuilder var card: (Item) -> Card

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
      ScrollView(.horizontal) {
        LazyHStack(spacing: 10) {
          ForEach(items) { item in
            card(item)
              .containerRelativeFrame(.horizontal) { width, _ in
                let visibleCards: CGFloat = width >= 760 ? 5.2 : width >= 530 ? 4.25 : 2.65
                return max(86, min(186, (width - 10 * (visibleCards - 1)) / visibleCards))
              }
          }
        }
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      .accessibilityIdentifier("showcase-shelf-" + title)
    }
  }
}

struct MobileShowcasePoster: View {
  let title: String
  let cover: String
  var subtitle = ""

  var body: some View {
    Thumbnail(url: cover, placeholder: "film")
      .aspectRatio(2 / 3, contentMode: .fit)
      .background(Color(red: 0.16, green: 0.13, blue: 0.20))
      .overlay(alignment: .bottomLeading) {
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.subheadline.bold()).lineLimit(2)
          if !subtitle.isEmpty {
            Text(subtitle).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.83)).lineLimit(1)
          }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.bottom, 9)
        .padding(.top, 25)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          LinearGradient(colors: [.clear, .black.opacity(0.79), .black.opacity(0.97)],
                         startPoint: .top, endPoint: .bottom)
        }
      }
      .clipShape(.rect(cornerRadius: 9))
      .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.13)) }
      .contentShape(.rect)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(title)
      .accessibilityValue(subtitle)
  }
}

struct MobileShowcaseChipStyle: ButtonStyle {
  var selected = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.subheadline.weight(selected ? .bold : .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
      .padding(.horizontal, 13).frame(minWidth: 44, minHeight: 44)
      .foregroundStyle(selected ? biliPink : .primary)
      .background(selected ? AnyShapeStyle(biliPink.opacity(0.15)) : AnyShapeStyle(.thinMaterial),
                  in: .rect(cornerRadius: 12))
      .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? biliPink.opacity(0.58) : .primary.opacity(0.12)) }
      .opacity(configuration.isPressed ? 0.68 : 1)
      .contentShape(.rect)
  }
}
