import AppKit
import AVFoundation

// TScribeSpelare (14.3): en liten app som öppnar ett fönster, spelar ljudfilen den får som
// startargument och avslutar sig när filen är slut.
//
//   open -n /Applications/TScribeSpelare.app --args <ljudfil> [--vanta <sekunder>]

final class Spelare: NSObject, NSApplicationDelegate, AVAudioPlayerDelegate {
    var fonster: NSWindow!
    var spelare: AVAudioPlayer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let a = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn") }
        var vanta = 0.0
        var fil: String?
        var it = a.makeIterator()
        while let x = it.next() {
            if x == "--vanta", let v = it.next() { vanta = Double(v) ?? 0 } else { fil = x }
        }
        fonster = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 60),
                           styleMask: [.titled], backing: .buffered, defer: false)
        fonster.title = "TScribeSpelare"
        fonster.contentView = NSTextField(labelWithString: fil.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "ingen fil")
        fonster.center()
        fonster.orderFrontRegardless()

        guard let fil, let s = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: fil)) else {
            FileHandle.standardError.write(Data("TScribeSpelare: kan inte spela filen\n".utf8))
            NSApp.terminate(nil); return
        }
        s.delegate = self
        s.prepareToPlay()
        spelare = s
        DispatchQueue.main.asyncAfter(deadline: .now() + vanta) { s.play() }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegat = Spelare()
app.delegate = delegat
app.setActivationPolicy(.regular)
app.run()
