import SwiftUI

/// The JIS Return key is one closed reverse-L Shape. The top arm spans the full
/// 1.5u width for the first row; the lower arm is inset by 0.25u on the left.
public struct JISEnterShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let notchWidth = rect.width * (0.25 / 1.5)
        let midY = rect.minY + rect.height * 0.5
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + notchWidth, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + notchWidth, y: midY))
        path.addLine(to: CGPoint(x: rect.minX, y: midY))
        path.closeSubpath()
        return path
    }
}

/// One floating glass keycap. The outer panel has no background or border; only
/// individual key shapes receive `.glassEffect(_:in:)`.
struct KeyCapView: View {
    let key: KeyDefinition
    let presentation: KeyPresentation
    let frame: CGRect
    let center: CGPoint
    let rotationAnchor: CGPoint
    let unitSize: CGFloat

    private var cornerRadius: CGFloat {
        min(unitSize * 0.17, min(frame.width, frame.height) * 0.26)
    }

    private var keyShape: AnyShape {
        switch key.shape {
        case .rect:
            return AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .jisEnter:
            return AnyShape(JISEnterShape())
        }
    }

    private var glass: Glass {
        if presentation.isLayerActiveSource {
            return Glass.regular.tint(BrandPalette.overlayLayerTint)
        }
        if presentation.isPressed {
            return Glass.regular.tint(BrandPalette.overlayPressedTint)
        }
        return Glass.regular
    }

    private var keyScale: CGFloat {
        if presentation.isLayerActiveSource { return 1.045 }
        if presentation.isPressed { return 0.955 }
        return 1.0
    }

    private var mainFontSize: CGFloat {
        let heightFactor: CGFloat = key.h < 0.75 ? 0.25 : 0.31
        let length = presentation.mainLabel.count
        let lengthFactor: CGFloat = length >= 6 ? 0.72 : (length >= 4 ? 0.84 : 1.0)
        return max(8, unitSize * heightFactor * lengthFactor)
    }

    private var badgeFontSize: CGFloat {
        max(8, unitSize * 0.19)
    }

    var body: some View {
        ZStack {
            VStack(spacing: max(1, unitSize * 0.025)) {
                Spacer(minLength: 0)
                Text(presentation.mainLabel)
                    .font(.system(size: mainFontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(presentation.isDisabled ? Color.secondary.opacity(0.85) : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                if let sublabel = presentation.sublabel {
                    Text(sublabel)
                        .font(.system(size: badgeFontSize, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.primary.opacity(0.92))
                        .padding(.horizontal, max(3, unitSize * 0.07))
                        .padding(.vertical, max(0.5, unitSize * 0.012))
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.13))
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
            .offset(
                x: key.shape == .jisEnter ? frame.width * 0.085 : 0,
                y: key.shape == .jisEnter ? frame.height * 0.25 : 0
            )
        }
        .frame(width: frame.width, height: frame.height)
        .contentShape(keyShape)
        .glassEffect(glass, in: keyShape)
        .scaleEffect(keyScale)
        .rotationEffect(.degrees(key.r), anchor: UnitPoint(x: rotationAnchor.x, y: rotationAnchor.y))
        .position(x: center.x, y: center.y)
        .animation(.spring(response: 0.2, dampingFraction: 0.78), value: presentation.isPressed)
        .animation(.easeOut(duration: 0.18), value: presentation.isLayerActiveSource)
        .animation(.easeOut(duration: 0.18), value: presentation.mainLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if let sublabel = presentation.sublabel {
            return "\(presentation.mainLabel), \(sublabel)"
        }
        return presentation.mainLabel
    }
}

/// SwiftUI view hosted in the borderless transparent panel.
public struct KeyboardOverlayView: View {
    @ObservedObject private var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        let preset = model.currentPreset
        let geometry = LayoutGeometry(keys: preset.keys)
        let size = geometry.canvasSizePoints()
        let presentationsByID = Dictionary(
            model.presentations.map { ($0.keyID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let isVisible = model.isOverlayShown || model.positionAdjustmentEnabled
        let spacing = geometry.glassContainerSpacing

        GlassEffectContainer(spacing: spacing) {
            ZStack(alignment: .topLeading) {
                ForEach(preset.keys, id: \.id) { key in
                    let presentation = presentationsByID[key.id]
                        ?? KeyPresentation(keyID: key.id, mainLabel: key.defaultCode.replacingOccurrences(of: "KC_", with: ""))
                    let frame = geometry.keycapFramePoints(for: key)
                    let center = geometry.centerPoints(for: key)
                    let anchor = geometry.rotationAnchor(for: key)
                    KeyCapView(
                        key: key,
                        presentation: presentation,
                        frame: frame,
                        center: center,
                        rotationAnchor: anchor,
                        unitSize: geometry.unitSize
                    )
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .opacity(isVisible ? 1 : 0)
        .scaleEffect(isVisible ? 1 : 0.965, anchor: .bottom)
        .blur(radius: isVisible ? 0 : 4)
        .animation(.easeOut(duration: 0.24), value: isVisible)
        .animation(.easeOut(duration: 0.2), value: model.activeLayoutID)
        .allowsHitTesting(model.positionAdjustmentEnabled)
    }
}
