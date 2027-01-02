import CoreText
import SwiftUI

// Match Android's Archivo body, semi-expanded and expanded faces. The bundled
// TTFs share a PostScript name, so registering them globally loses the widths.
// A CTFont created from the individual files preserves each file's outlines.
enum SonaraType: String, CaseIterable {
    case book = "Archivo-500"
    case body = "Archivo-600"
    case bold = "Archivo-700"
    case strong = "Archivo-800"
    case semi = "ArchivoSemiExpanded-700"
    case heading = "ArchivoSemiExpanded-800"
    case title = "ArchivoExpanded-900"

    private static let faces: [SonaraType: CGFont] = {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return [:] }
        let folder = frameworks.appending(path: "App.framework/flutter_assets/assets/fonts")
        var result: [SonaraType: CGFont] = [:]
        for face in allCases {
            let path = folder.appending(component: face.rawValue + ".ttf")
            if let source = CGDataProvider(url: path as CFURL), let font = CGFont(source) {
                result[face] = font
            }
        }
        return result
    }()

    static var loaded: Bool { faces.count == allCases.count }

    func font(_ size: CGFloat, relativeTo style: UIFont.TextStyle) -> Font {
        let traits = UIFontMetrics(forTextStyle: style)
        let points = traits.scaledValue(for: size)
        let weight: Font.Weight = switch self {
        case .book: .medium
        case .body: .semibold
        case .bold, .semi: .bold
        case .strong, .heading: .heavy
        case .title: .black
        }
        guard let face = Self.faces[self] else {
            return .system(size: points, weight: weight)
        }
        return Font(CTFontCreateWithGraphicsFont(face, points, nil, nil))
    }
}

extension Font {
    static func sonara(_ size: CGFloat, _ face: SonaraType = .body,
                       relativeTo style: UIFont.TextStyle = .body) -> Font {
        face.font(size, relativeTo: style)
    }
}

extension Color {
    fileprivate static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let color = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((color >> 16) & 255) / 255,
                           green: CGFloat((color >> 8) & 255) / 255,
                           blue: CGFloat(color & 255) / 255, alpha: 1)
        })
    }

    // lib/theme.dart • Palette
    static let sonaraGround = adaptive(0xffffff, 0x0b0b0d)
    static let sonaraSurface = adaptive(0xf4f4f5, 0x18181b)
    static let sonaraRaised = adaptive(0xe4e4e7, 0x242428)
    static let sonaraInk = adaptive(0x0b0b0d, 0xf7f7f8)
    static let sonaraMuted = adaptive(0x52525b, 0xa1a1aa)
    static let sonaraFaint = adaptive(0x71717a, 0x85858f)
    static let sonaraHeart = Color(argb: 0xffff5c7a)
    static let sonaraPurple = adaptive(0x7c4fd6, 0xd6b0fa)
}

extension Appearance {
    func brand(_ scheme: ColorScheme) -> Color {
        let selected = accent ?? (scheme == .dark ? darkAccent : lightAccent)
        return selected.map(Color.init(argb:)) ?? .sonaraPurple
    }
}

// Content is already inside the safe area imposed by the system's bars.
// Add only the missing visual margin where our custom header touches a
// rounded corner. Side bars can move to either edge, including in Split View.
struct SonaraPageInsets: ViewModifier {
    @ScaledMetric(relativeTo: .title3) private var topMargin: CGFloat = 20

    // Both the viewport and reserved regions use this reader's local
    // coordinates. The native bars may have already cleared the camera.
    static func headerInset(size: CGSize, occupied: CGFloat, radius: CGFloat, margin: CGFloat,
                            occlusions: [CGRect]) -> CGFloat {
        let desired = max(min(30, margin), min(32, radius * 0.4))
        var extra = max(0, desired - occupied)
        let header = CGRect(origin: .zero, size: CGSize(width: size.width, height: min(size.height, extra + 64)))
        for area in occlusions where header.intersects(area) {
            extra = max(extra, area.maxY)
        }
        return extra
    }

    private func occlusions(in proxy: GeometryProxy) -> [CGRect] {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .occlusion).map(\.frame)
        }
        #endif
        return []
    }

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let corners = proxy.containerCornerInsets
            let radius = max(corners.topLeading.height, corners.topTrailing.height)
            let occupied = max(0, proxy.safeAreaInsets.top, proxy.frame(in: .global).minY)
            let extra = Self.headerInset(size: proxy.size, occupied: occupied, radius: radius,
                                         margin: topMargin, occlusions: occlusions(in: proxy))
            content
                .padding(.top, extra)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }
}

struct SonaraHeading: View {
    let title: LocalizedStringKey
    var wide = false
    var body: some View {
        Text(title)
            .font(.sonara(wide ? 40 : 30, .title, relativeTo: .largeTitle))
            .foregroundStyle(.sonaraInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 5)
            .containerCornerOffset(.horizontal, sizeToFit: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SonaraSection<Content: View>: View {
    let title: LocalizedStringKey?
    @ViewBuilder let content: () -> Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(.sonara(20, .heading, relativeTo: .title2))
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0, content: content)
                .font(.sonara(15, .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .modifier(GlassPanel())
        }
        .foregroundStyle(.sonaraInk)
    }
}

struct GlassPanel: ViewModifier {
    @AppStorage("glassMode") private var glassMode = "standard"
    @Environment(SonaraStore.self) private var store
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        let appearance = store.appearance
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if opaque || appearance.reducedBlur || glassMode == "off" {
            content.background(.sonaraSurface, in: shape)
        } else {
            let tint = contrast == .increased ? 0.88 : appearance.glassOpacity * (appearance.hasBackdrop ? 0.40 : 0.70)
            if glassMode == "ultra" && contrast == .standard {
                content.glassEffect(.clear.tint(Color.sonaraSurface.opacity(tint)), in: shape)
            } else {
                content.glassEffect(.regular.tint(Color.sonaraSurface.opacity(tint)), in: shape)
            }
        }
    }
}

extension ShapeStyle where Self == Color {
    static var sonaraInk: Color { Color.sonaraInk }
    static var sonaraSurface: Color { Color.sonaraSurface }
    static var sonaraRaised: Color { Color.sonaraRaised }
    static var sonaraMuted: Color { Color.sonaraMuted }
    static var sonaraFaint: Color { Color.sonaraFaint }
    static var sonaraGround: Color { Color.sonaraGround }
    static var sonaraHeart: Color { Color.sonaraHeart }
}

// The original scrollable text tabs preserve their counts across Dynamic Type
// sizes. VoiceOver treats each name and count as a single selectable button.
struct SonaraTabs: View {
    struct Choice: Identifiable {
        let id: String
        let label: LocalizedStringKey
        var count: Int? = nil
        var icon: String? = nil
    }
    let items: [Choice]
    @Binding var selected: String
    let prefix: String
    var pills = false
    var underline = false
    var centered = false
    var selectAgain: ((String) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(SonaraStore.self) private var store

    var body: some View {
        let compact = sizeClass == .compact && !pills && !underline
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 5) {
                    HStack(spacing: pills ? 9 : underline ? 21 : compact ? 11 : 18) {
                        ForEach(items) { choice in
                            let on = choice.id == selected
                            Button {
                                if on { selectAgain?(choice.id) }
                                else { selected = choice.id }
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: pills ? 7 : 4) {
                                    if let icon = choice.icon {
                                        Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                                    }
                                    Text(choice.label)
                                        .font(pills || underline ? .sonara(14, .bold) :
                                                .sonara(compact ? 18 : 20, .heading, relativeTo: .title3))
                                    if let count = choice.count {
                                        Text(count, format: .number)
                                            .font(.sonara(12, .bold, relativeTo: .caption1))
                                            .baselineOffset(5)
                                            .foregroundStyle(.sonaraFaint)
                                    }
                                }
                                .lineLimit(1).fixedSize()
                                .foregroundStyle(labelColor(selected: on))
                                .padding(.horizontal, pills ? 14 : 0)
                                .frame(minHeight: pills ? 36 : 35)
                                .modifier(TabGlass(pill: pills, selected: on))
                                .overlay(alignment: .bottom) {
                                    if underline && on { Capsule().fill(.sonaraInk).frame(height: 2) }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(choice.id)
                            .accessibilityIdentifier(prefix + "." + choice.id)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, pills ? 4 : 0)
                }
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(centered ? .center : .leading, for: .alignment)
            // Horizontal scroll views can draw under a vertical system bar.
            .clipped()
            .onChange(of: centered) { _, _ in reader.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, value in
                withAnimation(reduceMotion ? nil : .snappy) { reader.scrollTo(value, anchor: .center) }
            }
            .onAppear { reader.scrollTo(selected, anchor: .center) }
        }
    }

    private func labelColor(selected: Bool) -> Color {
        if selected { return .sonaraInk }
        if store.appearance.hasBackdrop { return .sonaraInk.opacity(0.82) }
        return pills ? .sonaraMuted : .sonaraFaint
    }
}

private struct TabGlass: ViewModifier {
    let pill, selected: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        if pill {
            let shade = scheme == .dark ? Color.white : .black
            content
                .background {
                    if opaque { Capsule().fill(selected ? .sonaraRaised : .sonaraSurface) }
                }
                .glassEffect(.regular.tint(shade.opacity(selected ? 0.13 : 0.015)).interactive(), in: .capsule)
        } else { content }
    }
}

struct SonaraChoice<Content: View>: View {
    let title: LocalizedStringKey
    let value: String
    var width: CGFloat = 172
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: value).lineLimit(1).minimumScaleFactor(0.82)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.sonaraMuted)
            }
            .font(.sonara(14, .bold)).foregroundStyle(.sonaraInk)
            .padding(.horizontal, 15).frame(maxWidth: width, minHeight: 40)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: value))
    }
}

struct OptionLine<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            Text(title).layoutPriority(1)
            if !type.isAccessibilitySize { Spacer(minLength: 4) }
            content()
        }
        .padding(.vertical, 7)
        .frame(minHeight: 62)
    }
}

// The SwiftUI proposal already excludes the system's tab bar and camera safe
// areas. A division can be off center in that coordinate space. Never infer
// the fold from a model name, the physical screen or the device orientation.
struct SonaraDivision: Equatable {
    let axis: Axis
    let first: CGFloat
    let gap: CGFloat
    let second: CGFloat

    init?(size: CGSize, frame: CGRect) {
        guard size.width > 0, size.height > 0, !frame.isNull, !frame.isInfinite else { return nil }
        axis = frame.height >= frame.width ? .horizontal : .vertical
        let span = axis == .horizontal ? size.width : size.height
        let low = axis == .horizontal ? frame.minX : frame.minY
        let high = axis == .horizontal ? frame.maxX : frame.maxY
        // ReservedRegion.frame already contains the system's margins.
        let center = (low + high) / 2
        let distance = max(10, (high - low) / 2)
        guard center - distance >= 100, span - center - distance >= 100 else { return nil }
        first = center - distance
        gap = distance * 2
        second = span - center - distance
    }

    // The inactive hinge remains at the physical midpoint on the flat inner
    // display. Its frame is already in stage coordinates, including bar insets.
    static func unfoldedCenter(in stage: GeometryProxy) -> CGFloat? {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            for division in stage.reservedRegions(kind: .division, options: .includeInactive) {
                let frame = division.frame
                if frame.height > frame.width, frame.midX > 0, frame.midX < stage.size.width {
                    return frame.midX
                }
            }
        }
        #endif
        return nil
    }

    static func book(in proxy: GeometryProxy) -> Self? {
        guard let split = active(in: proxy), split.axis == .horizontal else { return nil }
        return split
    }

    // A flat inner screen still reports an inactive division, with no exclusion gap.
    static func hasFold(in proxy: GeometryProxy) -> Bool {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            return !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
        }
        #endif
        return false
    }

    static func active(in proxy: GeometryProxy) -> Self? {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            for area in proxy.reservedRegions(kind: .division) {
                if let split = Self(size: proxy.size, frame: area.frame) { return split }
            }
        }
        #endif
        return nil
    }

    // An inactive fold has no exclusion zone. Keep the same even column
    // count when possible, without leaving an artificial gap while flat.
    static func prefersEvenColumns(in proxy: GeometryProxy) -> Bool {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            return proxy.reservedRegions(kind: .division, options: .includeInactive)
                .contains { $0.frame.height > $0.frame.width }
        }
        #endif
        return false
    }
}

struct SettingsLayout: Equatable {
    let rail: CGFloat?
    let inset: CGFloat
    let spacing: CGFloat
    let columns: Int
    let largeHeading: Bool

    init(size: CGSize, type: DynamicTypeSize, division: SonaraDivision?) {
        let room = size.width
        let expandedText = type >= .xxLarge
        largeHeading = room >= 1000 && size.height >= 730 && !expandedText
        if let division, division.axis == .horizontal,
           division.first >= 190, division.second >= 295 {
            rail = division.first - 16
            inset = 16
            spacing = division.gap
            columns = 1
        } else {
            let hasRail = room >= (expandedText ? 1040 : 830) && size.height >= 480 && !type.isAccessibilitySize
            let desktop = room >= 1040
            let menu: CGFloat = desktop ? 200 : 158
            rail = hasRail ? menu : nil
            inset = hasRail ? (desktop ? 30 : 14) : 0
            spacing = hasRail ? (desktop ? 16 : 8) : 0
            let remaining = room - (rail ?? 0) - inset - spacing
            columns = remaining >= (expandedText ? 830 : 654) && !type.isAccessibilitySize ? 2 : 1
        }
    }
}

// Keep the two scroll regions independent across an active hinge. On a
// continuous display the sections share one scrolling surface.
struct SonaraFeed<Primary: View, Secondary: View>: View {
    let spacing: CGFloat
    @ViewBuilder let primary: () -> Primary
    @ViewBuilder let secondary: () -> Secondary

    var body: some View {
        GeometryReader { geo in
            if let split = SonaraDivision.active(in: geo), min(split.first, split.second) >= 210 {
                let book = split.axis == .horizontal
                let layout = book ? AnyLayout(HStackLayout(spacing: split.gap))
                                  : AnyLayout(VStackLayout(spacing: split.gap))
                layout {
                    column(primary)
                        .frame(width: book ? split.first : nil, height: book ? nil : split.first)
                    column(secondary)
                        .frame(width: book ? split.second : nil, height: book ? nil : split.second)
                }
            } else {
                column {
                    primary()
                    secondary()
                }
            }
        }
    }

    private func column<C: View>(@ViewBuilder _ items: () -> C) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: spacing, content: items)
                .padding(.top, 8).padding(.bottom, 24)
        }
        .clipped()
    }
}

// System sheets usually already fit one pane. Only constrain a surface
// when the hinge actually intersects its own coordinate space.
struct SonaraSinglePane: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { geo in
            let split = SonaraDivision.active(in: geo)
            let first = split?.first ?? 0
            let second = split?.second ?? 0
            let span = max(first, second)
            let offset = second > first ? first + (split?.gap ?? 0) : 0
            let book = split?.axis == .horizontal
            content
                .frame(width: split != nil && book ? span : geo.size.width,
                       height: split != nil && !book ? span : geo.size.height)
                .offset(x: book ? offset : 0, y: book ? 0 : offset)
        }
    }
}
