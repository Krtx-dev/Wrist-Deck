import SwiftUI
import WristDeckCore

@MainActor @Observable final class DemoController {
    var slide = 0
    var isOpen = false
    static let count = 6
    func restart() { slide = 0 }
    func advance(_ d: Int) { slide = min(Self.count - 1, max(0, slide + d)) }
}

/// A real key-driven presentation, so slide gestures can be shown without Keynote or PowerPoint.
struct DemoPresentation: View {
    @Bindable var demo: DemoController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismissWindow) private var dismissWindow
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.075, blue: 0.09).ignoresSafeArea()
            slide.id(demo.slide)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(72)
            VStack { Spacer(); HStack { Spacer(); Text("\(demo.slide + 1) / \(DemoController.count)").monospacedDigit().foregroundStyle(.white.opacity(0.45)) } }.padding(28)
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .spring(duration: 0.45), value: demo.slide)
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.rightArrow) { demo.advance(1); return .handled }
        .onKeyPress(.leftArrow) { demo.advance(-1); return .handled }
        .onKeyPress(.space) { demo.advance(1); return .handled }
        .onKeyPress(.escape) { dismissWindow(id: "demo"); return .handled }
        .onAppear { demo.isOpen = true; focused = true }.onDisappear { demo.isOpen = false }
        .accessibilityElement(children: .combine)
    }
    private func text(_ kicker: String, _ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(kicker).font(.title3).foregroundStyle(.white.opacity(0.55))
            Text(title).font(.system(size: 60, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(body).font(.title).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: 760, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private var slide: some View {
        switch demo.slide {
        case 0: VStack(alignment: .leading, spacing: 28) { BrandMark().frame(width: 120, height: 120); Text("WristDeck").font(.system(size: 84, weight: .semibold)); Text("Control beyond touch.").font(.title).foregroundStyle(.white.opacity(0.7)) }
        case 1: text("The idea", "The devices you wear already know how you move.", "A wrist turn, a nod or a tap on your phone can do the work of a keyboard and mouse.")
        case 2: HStack(spacing: 72) { ForEach([("applewatch", "Watch", "Point, click, turn the Crown"), ("iphone", "iPhone", "Trackpad and keyboard"), ("airpodspro", "AirPods", "Nod, shake, tilt")], id: \.0) { d in
            VStack(alignment: .leading, spacing: 14) { Image(systemName: d.0).font(.system(size: 64, weight: .light)); Text(d.1).font(.largeTitle.weight(.semibold)); Text(d.2).font(.title3).foregroundStyle(.white.opacity(0.7)) } } }
        case 3: text("Private by design", "Everything stays between your devices.", "Devices pair with a matching code. Traffic is encrypted, and nothing goes to a server.")
        case 4: text("Safe by default", "It stops when you stop.", "Lost connections release the mouse. One shortcut halts all input. Closing or quitting always asks twice.")
        default: text("Your turn", "Flick right for the next slide.", "Every gesture can be changed in Gesture Studio, for each app you use.")
        }
    }
}

/// Safe targets for showing pointer control: everything here only changes this window.
struct PracticeView: View {
    @State private var hits: Set<Int> = []
    @State private var menuUses = 0
    @State private var chip = CGPoint(x: 80, y: 60)
    @State private var text = ""
    @State private var doubles = 0
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Click the circles").font(.title2.weight(.semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 18) {
                    ForEach(0..<8, id: \.self) { i in
                        Button { withAnimation(.snappy) { if hits.contains(i) { hits.remove(i) } else { hits.insert(i) } } } label: {
                            Circle().fill(hits.contains(i) ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: i % 3 == 0 ? 72 : 48, height: 72)
                                .overlay { if hits.contains(i) { Image(systemName: "checkmark").foregroundStyle(.white).bold() } }
                        }.buttonStyle(.plain).accessibilityLabel("Target \(i + 1)").accessibilityValue(hits.contains(i) ? "Hit" : "Not hit")
                    }
                }
                Divider()
                HStack(spacing: 24) {
                    Label("Right-click here: \(menuUses)", systemImage: "contextualmenu.and.cursorarrow").contextMenu { Button("Count This") { menuUses += 1 } }
                    Label("Double-click here: \(doubles)", systemImage: "cursorarrow.click.2").onTapGesture(count: 2) { doubles += 1 }
                }.padding(.vertical, 8)
                Text("Drag the block").font(.headline)
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 10).fill(.tint).frame(width: 72, height: 44).position(chip)
                        .gesture(DragGesture(coordinateSpace: .named("area")).onChanged { chip = CGPoint(x: min(max(36, $0.location.x), g.size.width - 36), y: min(max(22, $0.location.y), g.size.height - 22)) })
                }.coordinateSpace(.named("area")).frame(height: 120).background(.quinary, in: .rect(cornerRadius: 12))
                TextField("Type here from your iPhone", text: $text)
                Button("Reset") { withAnimation { hits = []; menuUses = 0; doubles = 0; text = ""; chip = CGPoint(x: 80, y: 60) } }
            }.padding(28).frame(maxWidth: .infinity)
            Divider()
            List(1..<61) { i in Text("Row \(i)").monospacedDigit() }.frame(width: 220)
        }.frame(minWidth: 760, minHeight: 560)
    }
}
