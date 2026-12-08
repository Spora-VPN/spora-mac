// Opens a link as a click in another app does (NSWorkspace), to test how the
// app takes a share link. `open` does not do this: it sends an https link to
// the default browser, whether or not an app has a claim on it.
//
//   swift scripts/open-link.swift <url>        as a universal link only: fails
//                                              when macOS has no app for it,
//                                              and opens no browser
//   swift scripts/open-link.swift --any <url>  as a plain click: the app the
//                                              link belongs to, else the
//                                              default browser
//
// Prints the app macOS handed the link to. Run it in the logged-in user's
// session (see dev.sh).
import AppKit

var arguments = Array(CommandLine.arguments.dropFirst())
let any = arguments.first == "--any"
if any { arguments.removeFirst() }
guard arguments.count == 1, let url = URL(string: arguments[0]), url.scheme != nil else {
    FileHandle.standardError.write(Data("usage: open-link.swift [--any] <url>\n".utf8))
    exit(2)
}

let configuration = NSWorkspace.OpenConfiguration()
configuration.requiresUniversalLinks = !any
var failed = false
let done = DispatchSemaphore(value: 0)
NSWorkspace.shared.open(url, configuration: configuration) { app, error in
    if let error {
        failed = true
        print("not opened: \(error.localizedDescription)")
    } else {
        print("handed to \(app?.bundleURL?.path ?? "an app")")
    }
    done.signal()
}
if done.wait(timeout: .now() + 15) == .timedOut {
    failed = true
    print("not opened: no answer from macOS")
}
exit(failed ? 1 : 0)
