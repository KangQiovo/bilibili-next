import SwiftUI

extension EnvironmentValues {
  @Entry var isHomeFeed = false
}

/// Accounts may see different followed shows and different live rooms.
@MainActor final class HomeCatalogHistory {
  private var account: Int?
  private var visits: [CatalogKind: CatalogVisit] = [:]

  func visit(_ kind: CatalogKind, account: Int?) -> CatalogVisit {
    if self.account != account {
      self.account = account
      visits.removeAll()
    }
    if let existing = visits[kind] { return existing }
    let visit = CatalogVisit(kind: kind)
    visits[kind] = visit
    return visit
  }
}

struct MobileHome: View {
  @Bindable var store: Store
  var destination: StartPage?
  var selectInSidebar: ((StartPage) -> Void)?
  private var navigation = NavigationCustomization()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  private struct StatusHeader {
    let height: CGFloat
    let heading: CGRect
  }

  private var page: StartPage {
    if let destination { return destination }
    switch store.phoneHomeTab {
    case 0: return .recommend
    case 1: return .popular
    default: return store.homeCatalogKind?.page ?? .regions
    }
  }

  private var primary: StartPage {
    page == .recommend || page == .popular ? page : .regions
  }
  private var catalog: CatalogKind? { CatalogKind.allCases.first { $0.page == page } }
  private var isShowcase: Bool { catalog == .bangumi || catalog == .cinema }
  private var categories: [CatalogKind] {
    navigation.preferences.visible.compactMap { page in CatalogKind.allCases.first { $0.page == page } }
  }
  private var primaryModes: [StartPage] {
    var modes = navigation.preferences.visible.filter(\.isHome)
    if !modes.contains(.regions) && !categories.isEmpty { modes.append(.regions) }
    return modes
  }

  private var regionKey: Int { page == .regions ? store.homeRegion : 0 }
  private var feedKey: String { "\(page.rawValue).\(regionKey).\(store.account?.mid ?? 0)" }

  var body: some View {
    Group {
      if #available(iOS 27.1, *), DuoDevice.isSupported, !typeSize.isAccessibilitySize {
        duoHome
      } else {
        homeLayout(status: nil, topGap: verticalSizeClass == .compact ? 8 : 10)
      }
    }
    .navigationTitle("Bilibili NEXT")
    .toolbar(.hidden, for: .navigationBar)
    .onAppear { normalize() }
    .onChange(of: navigation.preferences) { normalize() }
  }

  @available(iOS 27.1, *)
  private var duoHome: some View {
    GeometryReader { safe in
      let top = safe.safeAreaInsets.top
      GeometryReader { canvas in
        let isPortrait = safe.size.height + top > safe.size.width
        let leading = CGRect(x: 8, y: 0, width: max(0, canvas.size.width / 2 - 8), height: top)
        let obstructions = canvas.reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame)
        let heading = PlayerRegionGeometry.clear(leading, of: obstructions)
        let integratesStatus = top >= 44 && isPortrait
          && heading.width >= 140 && heading.height >= 44
        let gap: CGFloat = isPortrait && !integratesStatus ? 10 : 8
        // Fit the title into the remaining status band so the tabs do not lose a row.
        let band = leading.inset(by: UIEdgeInsets(top: gap, left: 0, bottom: 0, right: 0))
        let status = integratesStatus ? StatusHeader(height: top - gap,
          heading: heading.intersection(band).offsetBy(dx: 0, dy: -gap)) : nil
        // Keep one scroll view and one load task mounted while either display rotates or folds.
        homeLayout(status: status, topGap: gap)
          .padding(.top, integratesStatus ? 0 : top)
      }
      .ignoresSafeArea(.container, edges: .top)
    }
  }

  @ViewBuilder private func homeLayout(status: StatusHeader?, topGap: CGFloat) -> some View {
    // The refresh control belongs to the scroll viewport below the header.
    // The scroll view draws beyond its safe area under the floating tab bar
    // and player accessory. Clipping this stack would cut off that content.
    VStack(spacing: 0) {
      header(status: status).padding(.top, topGap).zIndex(1)
      contents(headerInset: isShowcase ? 0 : 8).environment(\.isHomeFeed, true)
    }
  }

  @ViewBuilder private func contents(headerInset: CGFloat) -> some View {
    if let catalog {
      CatalogPage(store: store, kind: catalog,
        visit: store.catalogHistory.visit(catalog, account: store.account?.mid),
        headerInset: headerInset) { store.open($0) }
        .id("\(catalog.rawValue).\(store.account?.mid ?? 0)")
    } else {
      let feed = store.homeFeeds.model(for: feedKey)
      let selectedPage = page, selectedRegion = regionKey
      MobileVideoList(title: page.title, store: store, model: feed,
        refreshOnReturn: page == .recommend, showsNavigationTitle: false, featured: page == .recommend) { index in
        try await videos(for: selectedPage, region: selectedRegion, pageNumber: index)
      }
      .id(feedKey)
    }
  }

  private func header(status: StatusHeader?) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if let status {
        Color.clear.frame(height: status.height).overlay(alignment: .topLeading) {
          heading.frame(width: status.heading.width, height: status.heading.height, alignment: .leading)
            .offset(x: status.heading.minX, y: status.heading.minY)
        }
        HStack(spacing: 4) {
          primaryStrip
          Spacer(minLength: 0)
          actions
        }.padding(.trailing, 6).buttonStyle(.plain)
      } else {
        HStack(spacing: 8) {
          heading.padding(.leading, 6).frame(minHeight: 38)
          Spacer()
          actions
        }.padding(.horizontal, 6).buttonStyle(.plain)
        primaryStrip
      }
      if primary == .regions {
        strip(selected: catalog?.page.rawValue ?? (page == .regions ? "region-\(regionKey)" : nil), id: "home-region-tabs") {
          ForEach(categories) { channel in
            chip(channel.rawValue, id: channel.page.rawValue, selected: page == channel.page) { choose(channel.page) }
          }
          if navigation.preferences.allows(.regions) {
            ForEach(VideoRegion.all) { region in
              chip(region.title == "影视" ? "影视分区" : region.title,
                   id: "region-\(region.id)", selected: page == .regions && regionKey == region.id) {
                store.homeRegion = region.id
                choose(.regions)
              }
            }
          }
        }
      }
    }
    .padding(.top, status == nil ? 3 : 0).padding(.bottom, 3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      let shape = RoundedRectangle(cornerRadius: AppMetrics.panelRadius, style: .continuous)
      Group {
        if reduceTransparency {
          shape.fill(Color(uiColor: .secondarySystemBackground))
        } else {
          Color.clear.appGlassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(0.22)), in: shape)
        }
      }.overlay { shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.36 : 0.12), lineWidth: 1) }
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("home-glass-header")
    .padding(.horizontal, 8)
  }

  private var heading: some View {
    HStack(spacing: 7) {
      if isShowcase { MobileBrandIcon(size: 24) }
      Text(destination == nil && !isShowcase ? "Bilibili NEXT" : page.title)
        .font(.headline).fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(destination == nil ? "home-heading" : "tablet-page-heading")
    }
  }

  @ViewBuilder private var actions: some View {
    if catalog == nil {
      Button {
        let feed = store.homeFeeds.model(for: feedKey)
        let selectedPage = page, selectedRegion = regionKey
        Task { await feed.load(reset: true) { try await videos(for: selectedPage, region: selectedRegion, pageNumber: $0) } }
      } label: { headerIcon("arrow.clockwise") }
        .disabled(store.homeFeeds.model(for: feedKey).loading)
        .accessibilityLabel("刷新列表").accessibilityIdentifier(destination == nil ? "home-refresh" : "tablet-refresh-list")
    }
    if destination == nil {
      if store.isPlaybackOpen && !store.showPlayer {
        Button { store.showPlayer = true } label: { headerIcon("play.rectangle") }
          .accessibilityLabel("返回正在播放").accessibilityIdentifier("home-resume-player")
      }
      NavigationLink { MobileSearch(store: store) } label: { headerIcon("magnifyingglass") }
        .accessibilityLabel("搜索").accessibilityIdentifier("home-search")
    }
  }

  private var primaryStrip: some View {
    strip(selected: primary.rawValue, id: "home-mode-tabs") {
      ForEach(primaryModes) { item in
        chip(item.title, id: item.rawValue, selected: primary == item) {
          choose(item == .regions ? navigation.preferences.regionEntryPage : item)
        }
      }
    }
  }

  private func headerIcon(_ systemName: String) -> some View {
    Image(systemName: systemName).frame(width: 44, height: 44)
      .contentShape(.circle)
  }

  private func strip<Chips: View>(selected: String?, id: String, @ViewBuilder chips: @escaping () -> Chips) -> some View {
    let buttons = HStack(spacing: 4) { chips() }.padding(.horizontal, 6)
    return ViewThatFits(in: .horizontal) {
      buttons.fixedSize(horizontal: true, vertical: false)
      ScrollViewReader { reader in
        ScrollView(.horizontal) { buttons }
          .scrollIndicators(.hidden)
          .accessibilityIdentifier(id)
          .onChange(of: selected, initial: true) { _, item in
            guard let item else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { reader.scrollTo(item, anchor: .center) }
          }
      }
    }
  }

  private func chip(_ title: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.subheadline.weight(selected ? .bold : .medium))
        .lineLimit(1).fixedSize().foregroundStyle(.primary)
        .padding(.horizontal, 12).frame(minHeight: 32)
        .background(selected ? biliPink.opacity(0.24) : Color.clear, in: .capsule)
        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
    }.buttonStyle(.plain).id(id)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityIdentifier("home-" + id)
  }

  private func choose(_ target: StartPage) {
    let previous = page
    if target != .recommend && target != .popular {
      store.homeCatalogKind = CatalogKind.allCases.first { $0.page == target }
    }
    if let selectInSidebar {
      if previous != target { selectInSidebar(target) }
      return
    }
    store.phoneHomeTab = target == .recommend ? 0 : target == .popular ? 1 : 2
    store.browseDestination = target
    store.isRecommendedVisible = target == .recommend
    if target == .recommend && previous != .recommend { store.homeReturnRevision += 1 }
  }

  private func normalize() {
    if let channel = store.homeCatalogKind, !navigation.preferences.allows(channel.page) { store.homeCatalogKind = nil }
    if !navigation.preferences.allows(page),
       let first = navigation.preferences.visible.first(where: { $0.isHome || [.live, .bangumi, .cinema].contains($0) }) {
      choose(first)
    }
  }

  private func videos(for page: StartPage, region: Int, pageNumber: Int) async throws -> [Video] {
    switch page {
    case .recommend: return try await store.api.recommendations(page: pageNumber)
    case .popular: return try await store.api.popular(page: pageNumber)
    default: return try await store.api.regionVideos(region, page: pageNumber)
    }
  }
}
