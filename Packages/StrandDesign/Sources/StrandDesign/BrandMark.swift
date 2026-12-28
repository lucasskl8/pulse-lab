import SwiftUI

// MARK: - BrandMark: the Pulse Lab logo mark
//
// A mint laboratory flask on a near-black disc, with a white pulse line running through the liquid: the
// same drawing as the app icon, in the icon's own 1024-unit coordinates. Everything scales from one
// `size`, so the mark stays crisp from a 22 pt list avatar to a 120 pt onboarding hero.

public struct BrandMark: View {

    /// Edge length of the square mark; everything scales from this.
    public var size: CGFloat

    public init(size: CGFloat = 120) {
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, canvas in
            let k = canvas.width / 1024
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            let mint = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [NoopVisualStyle.mintGlow, NoopVisualStyle.mintDeep]), startPoint: at(236, 190), endPoint: at(788, 860))

            ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: canvas)), with: .color(Color(hex: "#0D1715")))

            var glass = Path()
            glass.move(to: at(432, 250))
            glass.addLine(to: at(432, 424))
            glass.addLine(to: at(265, 720))
            glass.addQuadCurve(to: at(318, 806), control: at(222, 800))
            glass.addLine(to: at(706, 806))
            glass.addQuadCurve(to: at(759, 720), control: at(802, 800))
            glass.addLine(to: at(592, 424))
            glass.addLine(to: at(592, 250))
            var liquid = ctx
            liquid.clip(to: glass)
            liquid.fill(Path(CGRect(x: 0, y: 610 * k, width: canvas.width, height: 260 * k)), with: .color(NoopVisualStyle.mint.opacity(0.24)))

            let stroke = StrokeStyle(lineWidth: max(1.2, 50 * k), lineCap: .round, lineJoin: .round)
            var rim = Path()
            rim.move(to: at(384, 246))
            rim.addLine(to: at(640, 246))
            ctx.stroke(rim, with: mint, style: stroke)
            ctx.stroke(glass, with: mint, style: stroke)

            var pulse = Path()
            pulse.move(to: at(330, 680))
            for p in [(424, 680), (468, 586), (538, 758), (586, 680), (694, 680)] as [(CGFloat, CGFloat)] { pulse.addLine(to: at(p.0, p.1)) }
            ctx.stroke(pulse, with: .color(.white), style: StrokeStyle(lineWidth: max(1, 40 * k), lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Pulse Lab"))
        .accessibilityAddTraits(.isImage)
    }
}

#if DEBUG
#Preview("BrandMark — sizes") {
    VStack(spacing: 40) {
        BrandMark(size: 120)
        HStack(spacing: 28) {
            BrandMark(size: 72)
            BrandMark(size: 44)
            BrandMark(size: 28)
        }
    }
    .padding(48)
    .frame(width: 420, height: 460)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
