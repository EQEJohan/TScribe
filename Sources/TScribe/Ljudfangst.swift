import CoreMedia

/// Fångsten ligger bakom ett protokoll så att den kan bytas mot processtappar (2.2, extrasteg A).
protocol Ljudfangst: AnyObject {
    /// Startar fångst av allt ljud från appen med det angivna paket-id:t.
    /// Kastar Fangstfel.appenArInteIgang eller Fangstfel.behorighetSaknas.
    func starta(paketID: String,
                vidLjud: @escaping (CMSampleBuffer) -> Void,
                vidAvbrott: @escaping (Error?) -> Void) async throws
    func stoppa() async
}

enum Fangstfel: Error {
    case appenArInteIgang
    case behorighetSaknas

    /// Koden i tillståndsfilen (14.3).
    var kod: String {
        switch self {
        case .appenArInteIgang: "appenArInteIgang"
        case .behorighetSaknas: "behorighetSaknas"
        }
    }
}
