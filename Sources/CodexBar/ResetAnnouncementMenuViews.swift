import SwiftUI

struct ResetAnnouncementCompactContent: View {
    let presentation: ResetAnnouncementPresentation
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: self.presentation.symbolName)
                .font(.body)
                .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(self.presentation.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                    Spacer(minLength: 8)
                    Text(self.presentation.timingText)
                        .font(.caption)
                        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                }
                Text(self.presentation.summary)
                    .font(.caption)
                    .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    Text(self.presentation.sourceLabel)
                    Text("·")
                    Text(self.presentation.freshnessText)
                }
                .font(.caption2)
                .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                .lineLimit(1)
            }
        }
    }
}

struct ResetAnnouncementMenuRowView: View {
    let presentation: ResetAnnouncementPresentation
    let width: CGFloat

    var body: some View {
        ResetAnnouncementCompactContent(presentation: self.presentation)
            .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
            .padding(.vertical, 6)
            .frame(width: self.width, alignment: .leading)
    }
}

struct ResetAnnouncementDetailView: View {
    let presentation: ResetAnnouncementPresentation
    let width: CGFloat
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: self.presentation.symbolName)
                Text(self.presentation.title)
                    .fontWeight(.semibold)
                Spacer(minLength: 8)
                Text(self.presentation.timingText)
                    .font(.footnote)
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
            }
            Text(self.presentation.summary)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            if let scope = self.presentation.scope,
               scope != self.presentation.timingText
            {
                Text(scope)
                    .font(.footnote)
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(self.presentation.sourceLabel)
                Spacer(minLength: 8)
                Text(self.presentation.freshnessText)
            }
            .font(.caption)
            .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
        }
        .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
        .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
        .padding(.vertical, 8)
        .frame(width: self.width, alignment: .leading)
    }
}
