import Foundation

setbuf(stdout, nil)
let args = Array(CommandLine.arguments.dropFirst())
func usage(_ code: Int32 = 2) -> Never {
    print("Usage: stem-probe --live SECONDS | --replay 'YYYY-MM-DD HH:MM:SS' SECONDS")
    print("       stem-probe --packet-log FILE.pklg")
    print("Use local time, 1–120 seconds. Physical squeezes can still skip music or start voice.")
    exit(code)
}
if args == ["--help"] || args == ["-h"] { usage(0) }
let local = DateFormatter()
local.locale = Locale(identifier: "en_US_POSIX")
local.dateFormat = "yyyy-MM-dd HH:mm:ss"
var summary = Summary()
do {
    if args.count == 2, args[0] == "--packet-log" {
        let count = try readPacketLog(URL(fileURLWithPath: args[1])) { stamp, report in
            print(String(format: "%.6f  ", stamp) + summary.add(.report(report)))
        }
        print("Received ACL records \(count). Only complete, unfragmented stem reports are decoded.")
    } else {
        guard let last = args.last, let seconds = Int(last), (1...120).contains(seconds) else { usage() }
        if args.count == 2, args[0] == "--live" {
            try LogProbe.run(seconds: seconds, start: nil, summary: &summary)
        } else if args.count == 3, args[0] == "--replay",
                  let start = local.date(from: args[1]), local.string(from: start) == args[1] {
            try LogProbe.run(seconds: seconds, start: start, summary: &summary)
        } else { usage() }
    }
    print(summary.result)
} catch {
    fputs("Could not read diagnostic records. Check the input format and permissions.\n", stderr)
    exit(1)
}
