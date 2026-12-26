import SwiftUI

// ==== 设计系统：统一配色 + 常用样式 ====
enum FC {
    static let paper = Color(red: 0.957, green: 0.945, blue: 0.910)
    static let bg    = Color(red: 0.949, green: 0.937, blue: 0.902)
    static let ink   = Color(red: 0.086, green: 0.075, blue: 0.055)
    static let brass = Color(red: 0.60,  green: 0.47,  blue: 0.20)
    static let muted = Color(red: 0.44,  green: 0.42,  blue: 0.36)
    static let hair  = Color(red: 0.85,  green: 0.82,  blue: 0.75)
}

/// Opaque controls remain legible above the keyboard and sheet content.
struct FCSolidActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(prominent && isEnabled ? FC.paper : FC.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(prominent && isEnabled ? FC.ink : FC.hair, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

extension Font {
    static func serif(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font {
        .system(size: size, weight: w, design: .serif)
    }
}

// 白色圆角卡片容器
struct FCCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(FC.hair, lineWidth: 1))
    }
}

// 小标题（黄铜、字距）
func fcSection(_ t: String) -> some View {
    Text(t).font(.system(size: 12, weight: .semibold)).tracking(1.6).foregroundColor(FC.brass)
}


// ---------------------------------------------------------------------------
// Getting the keyboard out of the way.
//
// Almost every field in this app is `axis: .vertical` (North Star, rules,
// reflections) — which means Return inserts a newline instead of dismissing.
// So there must be a deliberate way out, or the keyboard sits there covering
// the very preview the user is trying to look at.
//
// Three ways out, all of them always available:
//   1. the Done bar above the keyboard          (keyboardDone)
//   2. drag the page                            (.scrollDismissesKeyboard)
//   3. tap any blank part of the page           (tapToDismissKeyboard)
// ---------------------------------------------------------------------------
func fcDismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                    to: nil, from: nil, for: nil)
}

extension View {
    /// A "Done" bar pinned above the keyboard. Attach once, at the root of a
    /// screen or sheet — it serves every field inside it.
    func keyboardDone() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { fcDismissKeyboard() }
                    .buttonStyle(FCSolidActionStyle())
            }
        }
    }

    /// Tap anywhere blank to put the keyboard away. Uses a simultaneous gesture
    /// so buttons, check circles and links underneath still work normally.
    func tapToDismissKeyboard() -> some View {
        simultaneousGesture(
            TapGesture().onEnded { fcDismissKeyboard() }
        )
    }
}
