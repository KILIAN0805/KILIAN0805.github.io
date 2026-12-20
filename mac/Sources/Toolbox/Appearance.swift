import SwiftUI
import AppKit

/// Fenster "Aussehen & Inhalt": Vorschau + alle Einstellungen eines Widgets, wirkt sofort.
struct AppearanceView: View {
    let id: String
    @ObservedObject var m = DesktopModel.shared

    var body: some View {
        if let w = m.cfg.widgets.first(where: { $0.id == id }) {
            let sz = m.size(w)
            let f = min(1, min(380 / sz.width, 200 / sz.height))
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.11, green: 0.17, blue: 0.39), Color(red: 0.97, green: 0.8, blue: 0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    DeskWidgetView(id: id, preview: true).frame(width: sz.width, height: sz.height).scaleEffect(f).frame(width: sz.width * f, height: sz.height * f)
                }
                .frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                row("Look") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(WidgetTypes.styles.indices, id: \.self) { i in
                            Button(WidgetTypes.styles[i]) { m.update(id) { $0.style = i } }
                                .buttonStyle(.bordered).tint(w.style == i ? .accentColor : nil).frame(maxWidth: .infinity)
                        }
                    }
                }
                row("Farbe") {
                    HStack(spacing: 6) {
                        ForEach(WidgetTypes.colors, id: \.1) { c in
                            Circle().fill(Color(nsColor: Hex.color(c.1))).frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(Color.primary, lineWidth: w.color.uppercased() == c.1 ? 2 : 0).padding(-3))
                                .onTapGesture { m.update(id) { $0.color = c.1 } }.help(c.0)
                        }
                        ColorPicker("", selection: Binding(get: { Color(nsColor: Hex.color(w.color)) }, set: { v in m.update(id) { $0.color = Hex.string(NSColor(v)) } })).labelsHidden()
                    }
                }
                row("Schrift") { Picker("", selection: Binding(get: { w.font }, set: { v in m.update(id) { $0.font = v } })) { ForEach(WidgetTypes.fonts.indices, id: \.self) { Text(WidgetTypes.fonts[$0]).tag($0) } }.pickerStyle(.segmented).labelsHidden() }
                row("Ecken") { Picker("", selection: Binding(get: { w.corner }, set: { v in m.update(id) { $0.corner = v } })) { ForEach(WidgetTypes.corners.indices, id: \.self) { Text(WidgetTypes.corners[$0]).tag($0) } }.pickerStyle(.segmented).labelsHidden() }
                row("Größe") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("", selection: Binding(get: { w.w > 0 ? 3 : w.size }, set: { v in if v < 3 { m.setSize(id, v) } })) { Text("Klein").tag(0); Text("Mittel").tag(1); Text("Groß").tag(2); Text("Frei").tag(3) }.pickerStyle(.segmented).labelsHidden()
                        Text("Frei: am Widget unten rechts ziehen – der Inhalt ordnet sich neu an.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                content(w)
                HStack {
                    Button("Auf alle Widgets übertragen") { m.copyLookToAll(w) }
                    Spacer()
                    Button("Fertig") { AppearanceWindow.win?.close() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(18).frame(width: 460)
        }
    }

    func row<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(t).foregroundStyle(.secondary).frame(width: 70, alignment: .leading); c() }
    }

    @ViewBuilder func content(_ w: WidgetDef) -> some View {
        switch w.type {
        case "countdown":
            Divider()
            row("Titel") { TextField("z. B. Ferien", text: Binding(get: { w.text }, set: { v in m.update(id) { $0.text = v } })) }
            row("Datum") {
                DatePicker("", selection: Binding(get: { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.date(from: w.text2) ?? Date().addingTimeInterval(30 * 86400) },
                                                  set: { v in let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; m.update(id) { $0.text2 = f.string(from: v) } }), displayedComponents: .date).labelsHidden()
            }
        case "worldclock":
            Divider()
            row("Stadt") {
                Picker("", selection: Binding(get: { w.text2 }, set: { v in m.update(id) { $0.text2 = v; $0.text = WidgetTypes.zones.first { $0.1 == v }?.0 ?? "" } })) { ForEach(WidgetTypes.zones, id: \.1) { Text($0.0).tag($0.1) } }.labelsHidden()
            }
        case "note":
            Divider()
            row("Überschrift") { TextField("Notiz", text: Binding(get: { w.text2 }, set: { v in m.update(id) { $0.text2 = v } })) }
            TextEditor(text: Binding(get: { w.text }, set: { v in m.update(id) { $0.text = v } })).frame(height: 80).border(Color.secondary.opacity(0.3))
        case "photo":
            Divider()
            row("Foto") {
                HStack {
                    Button("Foto wählen…") { if let p = m.pickImage() { m.update(id) { $0.text2 = p } } }
                    TextField("Beschriftung (optional)", text: Binding(get: { w.text }, set: { v in m.update(id) { $0.text = v } }))
                }
            }
        case "headphones":
            Divider()
            Toggle("Nur zeigen, wenn Kopfhörer verbunden sind", isOn: Binding(get: { w.text2 != "immer" }, set: { v in m.update(id) { $0.text2 = v ? "" : "immer" }; m.smartTick() })).toggleStyle(.switch)
        default: EmptyView()
        }
    }
}

enum AppearanceWindow {
    static var win: NSWindow?
    static func open(_ id: String) {
        win?.close()
        let name = DesktopModel.shared.cfg.widgets.first { $0.id == id }.map { WidgetTypes.name($0.type) } ?? "Widget"
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Aussehen – " + name; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: AppearanceView(id: id))
        w.setContentSize(w.contentView!.fittingSize)
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}
