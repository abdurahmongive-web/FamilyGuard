import SwiftUI

// Decorative landscape behind the summary. The content determines the height at any text size.
struct FamilySummary<Content: View>: View {
    var night: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background {
                LinearGradient(colors: night
                               ? [Color(red: 0.19, green: 0.14, blue: 0.43), Color(red: 0.34, green: 0.26, blue: 0.68)]
                               : [Color(red: 0.06, green: 0.19, blue: 0.42), Color(red: 0.05, green: 0.36, blue: 0.57)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(alignment: .topTrailing) {
                        Horizon(night: night)
                            .frame(width: 116, height: 108)
                            .accessibilityHidden(true)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct Horizon: View {
    let night: Bool

    var body: some View {
        Canvas { context, _ in
            let sun = CGPoint(x: 65, y: 42)
            for radius in [CGFloat(43), 31, 20] {
                let rect = CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)
                let light = Color(red: 1, green: 0.85, blue: 0.48)
                context.fill(Path(ellipseIn: rect), with: .color(radius == 20 ? light : .white.opacity(0.09)))
            }
            for layer in 0..<3 {
                let offset = CGFloat(layer) * 11
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: 79 + offset))
                ridge.addCurve(to: CGPoint(x: 116, y: 38 + offset),
                               control1: CGPoint(x: 37, y: 18 + offset * 2),
                               control2: CGPoint(x: 65, y: 106 - offset))
                ridge.addLine(to: CGPoint(x: 116, y: 108))
                ridge.addLine(to: CGPoint(x: 0, y: 108))
                ridge.closeSubpath()
                let color = night ? Color.purple : Color.mint
                context.fill(ridge, with: .linearGradient(Gradient(colors: [color.opacity(0.54), .clear]),
                                                         startPoint: CGPoint(x: 97, y: 49),
                                                         endPoint: CGPoint(x: 64, y: 102)))
            }
            for point in [CGPoint(x: 24, y: 31), CGPoint(x: 92, y: 17), CGPoint(x: 101, y: 44)] {
                var star = Path()
                star.move(to: CGPoint(x: point.x - 3, y: point.y))
                star.addLine(to: CGPoint(x: point.x + 3, y: point.y))
                star.move(to: CGPoint(x: point.x, y: point.y - 3))
                star.addLine(to: CGPoint(x: point.x, y: point.y + 3))
                context.stroke(star, with: .color(.white.opacity(0.85)), lineWidth: 1.4)
            }
        }
    }
}

struct SummaryHeading: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.medium))
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.trailing, 80)
        .frame(minHeight: 65, alignment: .leading)
    }
}

extension View {
    func familyCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 19, style: .continuous))
    }
}
