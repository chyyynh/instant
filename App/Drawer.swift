#if os(iOS)
import SwiftUI

/// iPhone: a menu under the screen, as in Threads or Claude. The screen slides aside to show it,
/// from ☰ or a swipe in from the left edge; a tap on what's left of the screen, or a swipe back,
/// slides it home.
struct Drawer<Menu: View, Content: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder let menu: Menu
    @ViewBuilder let content: Content
    /// The finger's sideways travel; springs back to 0 when let go, as isOpen settles.
    @GestureState(resetTransaction: Transaction(animation: .drawer)) private var drag: CGFloat = 0

    var body: some View {
        // The outer reader keeps to the safe area, to tell the menu where it is: the inner one
        // spans the whole screen, which leaves the menu (a plain SwiftUI view) without it.
        GeometryReader { safe in
            GeometryReader { geometry in
                slider(geometry.size, insets: safe.safeAreaInsets)
            }
            .ignoresSafeArea(.container)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: isOpen)
        .accessibilityAction(.escape) { close() }
    }

    private func slider(_ size: CGSize, insets: EdgeInsets) -> some View {
        let width = min(size.width * 0.84, 380)
        let offset = min(max((isOpen ? width : 0) + drag, 0), width)
        let progress = offset / width
        return ZStack(alignment: .leading) {
            menu
                .safeAreaPadding(.top, insets.top)
                .safeAreaPadding(.bottom, insets.bottom)
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background(Color(uiColor: .secondarySystemBackground))
                // A little behind the screen as it slides, rather than pushed by it.
                .offset(x: (progress - 1) * width * 0.25)
                .accessibilityHidden(!isOpen)

            content
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(progress == 0)
                .accessibilityHidden(isOpen)
                .overlay {
                    Color.black.opacity(0.4 * progress)
                        .contentShape(.rect)
                        .allowsHitTesting(progress > 0)
                        .onTapGesture { close() }
                        .accessibilityLabel("關閉選單")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHidden(!isOpen)
                }
                .clipShape(.rect(cornerRadius: progress > 0 ? 44 : 0))
                .shadow(color: .black.opacity(0.3 * progress), radius: 20)
                .offset(x: offset)
                // Closed: a strip along the left edge, below the navigation bar's buttons,
                // catches the swipe that opens.
                .overlay(alignment: .leading) {
                    if !isOpen {
                        Color.clear
                            .frame(width: 16)
                            .padding(.top, 120)
                            .contentShape(.rect)
                            .gesture(slide(width: width))
                    }
                }
        }
        // Open: a sideways swipe anywhere closes, alongside the menu's own scrolling.
        .simultaneousGesture(slide(width: width), including: isOpen ? .all : .subviews)
    }

    private func slide(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, drag, _ in
                if sideways(value) { drag = value.translation.width }
            }
            .onEnded { value in
                guard sideways(value) else { return }
                let end = (isOpen ? width : 0) + value.predictedEndTranslation.width
                withAnimation(.drawer) { isOpen = end > width / 2 }
            }
    }

    private func sideways(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) > abs(value.translation.height)
    }

    private func close() {
        withAnimation(.drawer) { isOpen = false }
    }
}

extension Animation {
    /// The drawer sliding open or closed.
    static var drawer: Animation { .snappy(duration: 0.32) }
}
#endif
