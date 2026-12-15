import AppKit
import SwiftUI
import TScribeKarna

/// Stoppdialogen (7.3). Ett litet fönster överst; inspelningen fortsätter medan det är öppet
/// och stoppas först när du bekräftar. Esc, Fortsätt spela in och fönstrets stängningsknapp fortsätter.
@MainActor
final class Stoppdialog: NSObject, NSWindowDelegate {
    static let maxTecken = Ordlista.maxTecken

    private let modell: Stoppdialogmodell
    private var fonster: NSWindow?
    private let klar: (Stoppval?) -> Void
    private var avgjord = false

    /// `klar` får ett Stoppval när du väljer Stoppa och transkribera, och nil när du fortsätter spela in.
    /// `avbrutenFran` ger dialogens andra form (7.3): rubriken `Avbruten inspelning från …` och knapparna
    /// `Transkribera` och `Avbryt`.
    init(start: Date, sprak: String, tidigareBolag: [String], ordlistaFor: @escaping (String) -> String?,
         avbrutenFran: String? = nil, klar: @escaping (Stoppval?) -> Void) {
        modell = Stoppdialogmodell(start: start, sprak: sprak, tidigareBolag: tidigareBolag, ordlistaFor: ordlistaFor)
        modell.avbrutenFran = avbrutenFran
        self.klar = klar
        super.init()
        modell.bekrafta = { [weak self] in self?.avgor(stoppa: true) }
        modell.fortsatt = { [weak self] in self?.avgor(stoppa: false) }
    }

    func visa() {
        if fonster == nil {
            let f = NSWindow(contentViewController: NSHostingController(rootView: StoppdialogVy(modell: modell)))
            f.title = modell.avbrutenFran == nil ? "Stoppa och transkribera" : "Transkribera avbruten inspelning"
            f.styleMask = [.titled, .closable]
            f.level = .floating
            f.isReleasedWhenClosed = false
            f.delegate = self
            f.center()
            fonster = f
        }
        // Appen saknar Dock-ikon, så den måste aktiveras för att fönstret ska hamna överst.
        NSApp.activate(ignoringOtherApps: true)
        fonster?.makeKeyAndOrderFront(nil)
    }

    /// Stänger fönstret utan att anropa `klar` (inspelningen stoppades på annat sätt).
    func stang() {
        avgjord = true
        fonster?.close()
        fonster = nil
    }

    func windowWillClose(_ notification: Notification) {
        if !avgjord { avgjord = true; klar(nil) }
        fonster = nil
    }

    private func avgor(stoppa: Bool) {
        guard !avgjord else { return }
        avgjord = true
        let val: Stoppval? = stoppa ? modell.stoppval : nil
        fonster?.close()
        fonster = nil
        klar(val)
    }
}

@MainActor
final class Stoppdialogmodell: ObservableObject {
    let start: Date
    let tidigareBolag: [String]
    @Published var bolag = "" {
        didSet {
            // Fält 3 följer bolagets namn så länge du inte har skrivit något eget där.
            if !namnetArEget { namn = bolagRent }
            // Ett tidigare bolag fyller fält 2 med sin ordlista; ett nytt bolag ger ett tomt fält (7.3).
            let n = Bolagsregister.nyckel(bolag)
            guard n != fylldFran else { return }
            if let sparad = ordlistaFor(bolag) {
                ordlista = sparad
                fylldFran = n
            } else if fylldFran != nil {
                ordlista = ""
                fylldFran = nil
            }
        }
    }
    /// Det bolag vars sparade ordlista står i fält 2 just nu.
    private var fylldFran: String?
    private let ordlistaFor: (String) -> String?
    @Published var ordlista = ""
    @Published var namn = ""
    @Published var namnetArEget = false
    @Published var sprak: String
    var avbrutenFran: String?
    var bekrafta: () -> Void = {}
    var fortsatt: () -> Void = {}

    init(start: Date, sprak: String, tidigareBolag: [String], ordlistaFor: @escaping (String) -> String?) {
        self.ordlistaFor = ordlistaFor
        self.start = start
        self.sprak = sprak
        self.tidigareBolag = tidigareBolag
    }

    var bolagRent: String { bolag.trimmingCharacters(in: .whitespacesAndNewlines) }
    var harBolag: Bool { !bolagRent.isEmpty }

    var stoppval: Stoppval {
        Stoppval(namn: namn, bolag: harBolag ? bolagRent : nil, ordlista: harBolag ? ordlista : nil, sprak: sprak)
    }
}

struct StoppdialogVy: View {
    @ObservedObject var modell: Stoppdialogmodell

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let fran = modell.avbrutenFran {
                Text("Avbruten inspelning från \(fran)").font(.headline)
            } else {
                TimelineView(.periodic(from: modell.start, by: 1)) { kontext in
                    Text("Inspelningen pågår – \(Tidstext.langd(kontext.date.timeIntervalSince(modell.start)))")
                        .font(.headline)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Bolag")
                Kombinationsruta(text: $modell.bolag, val: modell.tidigareBolag,
                                 platshallare: "Välj eller skriv ett bolag – lämna tomt för ingen ordlista")
                    .frame(height: 24)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(modell.harBolag ? "Ordlista för \(modell.bolagRent)" : "Ordlista")
                TextField(modell.harBolag ? "Namn och facktermer, skilda av komma"
                                          : "Välj ett bolag för att använda en ordlista",
                          text: Binding(get: { modell.ordlista },
                                        set: { modell.ordlista = String($0.prefix(Stoppdialog.maxTecken)) }),
                          axis: .vertical)
                    .lineLimit(3...6)
                    .disabled(!modell.harBolag)
                HStack {
                    Text("Sparas för bolaget och används nästa gång.")
                    Spacer()
                    Text("\(modell.ordlista.count) av \(Stoppdialog.maxTecken) tecken")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Namn på inspelningen")
                TextField("Lämna tomt för att använda klockslaget",
                          text: Binding(get: { modell.namn },
                                        set: { nytt in
                                            modell.namn = nytt
                                            modell.namnetArEget = !nytt.isEmpty && nytt != modell.bolagRent
                                        }))
            }

            Picker("Språk", selection: $modell.sprak) {
                Text("Svenska").tag("sv")
                Text("Engelska").tag("en")
            }
            .pickerStyle(.menu)
            .fixedSize()

            HStack {
                Spacer()
                Button(modell.avbrutenFran == nil ? "Fortsätt spela in" : "Avbryt") { modell.fortsatt() }
                    .keyboardShortcut(.cancelAction)
                Button(modell.avbrutenFran == nil ? "Stoppa och transkribera" : "Transkribera") { modell.bekrafta() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

/// NSComboBox: en lista med tidigare bolag, senast använda överst, och fri inmatning av ett nytt (7.3).
struct Kombinationsruta: NSViewRepresentable {
    @Binding var text: String
    let val: [String]
    let platshallare: String

    func makeNSView(context: Context) -> NSComboBox {
        let r = NSComboBox()
        r.usesDataSource = false
        r.completes = true
        r.placeholderString = platshallare
        r.delegate = context.coordinator
        r.addItems(withObjectValues: val)
        r.numberOfVisibleItems = 10
        return r
    }

    func updateNSView(_ r: NSComboBox, context: Context) {
        if r.stringValue != text { r.stringValue = text }
    }

    func makeCoordinator() -> Samordnare { Samordnare(text: $text) }

    final class Samordnare: NSObject, NSComboBoxDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ n: Notification) {
            if let r = n.object as? NSComboBox { text.wrappedValue = r.stringValue }
        }
        func comboBoxSelectionDidChange(_ n: Notification) {
            guard let r = n.object as? NSComboBox, r.indexOfSelectedItem >= 0,
                  let v = r.itemObjectValue(at: r.indexOfSelectedItem) as? String else { return }
            text.wrappedValue = v
        }
    }
}
