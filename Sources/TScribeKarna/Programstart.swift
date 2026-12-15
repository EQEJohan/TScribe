import Darwin
import Foundation

/// Startar ett program med posix_spawn, med argumenten som UTF-8 precis som de är.
///
/// Foundations `Process` skickar argumenten i sönderdelad form (NFD): å blir a + ring. whisper-cli får då
/// fler token för en ordlista med å, ä och ö, och modellen ser andra tecken än de som skrevs (utfall i
/// steg 11, se Avvikelser). Här skickas strängens egna byte.
public struct Programstart {
    public let pid: pid_t

    /// stdout går till /dev/null; stderr till `stderr` (skrivänden av en pipe).
    public static func starta(_ program: URL, argument: [String], stderr: FileHandle) throws -> Programstart {
        var handlingar: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&handlingar)
        defer { posix_spawn_file_actions_destroy(&handlingar) }
        posix_spawn_file_actions_addopen(&handlingar, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&handlingar, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_adddup2(&handlingar, stderr.fileDescriptor, 2)

        // Barnet får standardhanteringen av signalerna och ingen spärrad signal, oavsett vad den startande
        // processen ärvt; annars kan SIGTERM vara ignorerad och avbrottet verkar inte.
        var egenskaper: posix_spawnattr_t?
        posix_spawnattr_init(&egenskaper)
        defer { posix_spawnattr_destroy(&egenskaper) }
        var standard = sigset_t(), tom = sigset_t()
        sigfillset(&standard)
        sigemptyset(&tom)
        posix_spawnattr_setsigdefault(&egenskaper, &standard)
        posix_spawnattr_setsigmask(&egenskaper, &tom)
        posix_spawnattr_setflags(&egenskaper, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let alla = [program.path] + argument
        var argv: [UnsafeMutablePointer<CChar>?] = alla.map { strdup($0) } + [nil]
        defer { for a in argv { free(a) } }
        var pid: pid_t = 0
        let svar = posix_spawn(&pid, program.path, &handlingar, &egenskaper, &argv, environ)
        guard svar == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(svar)) }
        return Programstart(pid: pid)
    }

    /// Väntar på att programmet avslutas, på en egen tråd. Ger avslutskoden, eller 128 + signalen.
    public func vanta() async -> Int32 {
        await withCheckedContinuation { k in
            let pid = self.pid
            Thread.detachNewThread {
                var status: Int32 = 0
                while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                let signal = status & 0x7f
                k.resume(returning: signal == 0 ? (status >> 8) & 0xff : 128 + signal)
            }
        }
    }

    public func avsluta() { kill(pid, SIGTERM) }
}
