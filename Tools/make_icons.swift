// Renders the WristDeck icon set. Run from the project folder: swiftc Tools/make_icons.swift Apps/Shared/BrandMark.swift -parse-as-library -o /tmp/wd-icons && /tmp/wd-icons
import AppKit
import SwiftUI
struct Icon: View {
    let mac: Bool
    var body: some View {
        let plate = ZStack {
            LinearGradient(colors: [Color(red: 0.235, green: 0.25, blue: 0.285), Color(red: 0.10, green: 0.108, blue: 0.128)], startPoint: .top, endPoint: .bottom)
            BrandMark(ring: Color(white: 0.93), pointer: Color(red: 0.29, green: 0.52, blue: 1)).frame(width: mac ? 520 : 640, height: mac ? 520 : 640)
        }
        if mac { plate.frame(width: 824, height: 824).clipShape(.rect(cornerRadius: 186, style: .continuous)).shadow(color: .black.opacity(0.3), radius: 14, y: 10).frame(width: 1024, height: 1024) }
        else { plate.frame(width: 1024, height: 1024) }
    }
}
@main struct Main {
    @MainActor static func write(_ v: some View, _ px: Int, _ path: String, opaque: Bool) {
        let r = ImageRenderer(content: v); r.scale = Double(px) / 1024; r.isOpaque = opaque
        try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!.write(to: URL(filePath: path))
    }
    @MainActor static func main() {
        for p in [16, 32, 64, 128, 256, 512, 1024] { write(Icon(mac: true), p, "Apps/Mac/Assets.xcassets/AppIcon.appiconset/icon_\(p).png", opaque: false) }
        for a in ["iPhone", "Watch"] { write(Icon(mac: false), 1024, "Apps/\(a)/Assets.xcassets/AppIcon.appiconset/icon_1024.png", opaque: true) }
    }
}
