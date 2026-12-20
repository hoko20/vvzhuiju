import SwiftUI

struct RemoteImage: View {
    let url: String
    var headers: [String: String] = [:]
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            AppColor.card
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "film")
                    .font(.system(size: 22))
                    .foregroundStyle(AppColor.sub.opacity(0.4))
            }
        }
        .task(id: url) {
            guard !url.isEmpty else { return }
            image = await ImageCache.shared.load(url: url, headers: headers)
        }
    }
}

struct PosterCard: View {
    let drama: Drama
    var showSource: Bool = false
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            PosterBody(drama: drama, showSource: showSource)
        }
        .buttonStyle(.plain)
    }
}

struct PosterBody: View {
    let drama: Drama
    var showSource: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                RemoteImage(url: drama.pic)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AppColor.line, lineWidth: 1)
                    )
                if !drama.remark.isEmpty {
                    Text(drama.remark)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(7)
                }
            }
            Text(drama.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColor.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !drama.displaySub.isEmpty {
                Text(drama.displaySub)
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.sub)
                    .lineLimit(1)
            }
            if showSource {
                Text(drama.sourceId)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(AppColor.accentSoft)
            }
        }
    }
}

struct SectionTitle: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppColor.text)
            Spacer()
            if let trailing { trailing }
        }
        .padding(.horizontal, 16)
    }
}

struct ChipButton: View {
    let title: String
    var selected: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .white : AppColor.sub)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule().fill(selected ? AppColor.accent : AppColor.card)
                )
                .overlay(Capsule().strokeBorder(selected ? .clear : AppColor.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct Badge: View {
    let text: String
    var color: Color = AppColor.sub

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct LoadingHint: View {
    var text: String = "加载中…"

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).font(.footnote).foregroundStyle(AppColor.sub)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }
}

struct EmptyHint: View {
    let text: String
    var icon: String = "tray"

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(AppColor.sub.opacity(0.7))
            Text(text)
                .font(.footnote)
                .foregroundStyle(AppColor.sub)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width && x > 0 {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}