// Only keep the immediately preceding sample in memory. No measurements,
// app-supplied strings, or element identifiers belong in the output.
struct TextExtent {
    var size: Size?
    var location: Int?  // nil means a character count, not a visible range
    var length: Int?
}

struct Size: Equatable {
    let width, height: Int
}

struct Sample {
    var text = [TextExtent]()
    var groups = [Size?]()
    var windows = [Size?]()
    var scrolls = [Size?]()
    var controls = [Size?]()
    var fields = 0, others = 0
    var busy = false, progress = false, partial = false

    var coverage: String {
        if text.contains(where: { $0.length != nil }) { return "range" }
        if text.contains(where: { $0.size != nil }) { return "size" }
        return partial ? "?" : "none"
    }

    var summary: String {
        func flag(_ seen: Bool) -> String { seen ? "yes" : (partial ? "?" : "no") }
        return "\(partial ? "partial" : "sample") text=\(coverage) progress=\(flag(progress)) busy=\(flag(busy))"
    }

    // Elements are compared in traversal order. Reordering, scrolling or
    // resizing can cause changes even when the contents stay the same.
    func changes(since previous: Sample?) -> Set<String> {
        guard let old = previous, !old.partial, !partial else { return [] }
        var tags = Set<String>()
        if text.count != old.text.count {
            tags.insert("text-nodes")
        } else {
            for (a, b) in zip(old.text, text) {
                if let from = a.length, let to = b.length, from != to,
                    (a.location == nil) == (b.location == nil)
                {
                    tags.insert(to > from ? "range-up" : "range-down")
                }
                if let from = a.location, let to = b.location, from != to { tags.insert("range-shift") }
                if let from = a.size, let to = b.size, from != to { tags.insert("text-size") }
            }
        }
        if groups != old.groups { tags.insert("group") }
        if windows != old.windows { tags.insert("window") }
        if scrolls != old.scrolls { tags.insert("scroll") }
        if controls != old.controls { tags.insert("controls") }
        if fields != old.fields || others != old.others { tags.insert("structure") }
        return tags
    }
}

struct SessionMenu {
    private var start = false, stop = false, seenTask = false
    private var task: Bool?

    mutating func observe(_ title: String, enabled: Bool?) {
        switch title {
        case "Stop Skydive":
            task = seenTask ? nil : enabled
            seenTask = true
        case "Start Voice", "Start Voice Mode", "Start Listening": start = start || enabled == true
        case "Stop Voice", "Stop Voice Mode", "Stop Listening": stop = stop || enabled == true
        default: break
        }
    }

    var summary: String {
        let voice = start == stop ? "?" : (start ? "start" : "stop")
        let command = task.map { $0 ? "enabled" : "disabled" } ?? "?"
        return "voice=\(voice) task=\(command)"
    }
}
