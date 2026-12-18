import Foundation

var tests = 0
func simulate(_ label: String, expected: Int, hz: Double, motion: (Double) -> Double?) {
    var sut = DoubleNod()
    var count = 0
    for i in 0 ..< Int(hz * 4.0) {
        let t = Double(i) / hz
        if let x = motion(t) {
            let rads = (x + 1.4 * sin(t * 19) + 27) * Double.pi / 180
            if sut.sample(pitch: rads, at: t) { count += 1 }
        }
    }
    precondition(count == expected, "\(label) @\(hz): \(count), expected \(expected)")
    tests += 1
}

func nod(_ t: Double, _ start: Double, _ amplitude: Double = 19) -> Double {
    guard (start ... (start + 0.34)).contains(t) else { return 0 }
    return amplitude * sin((t-start) * .pi / 0.34)
}

for hz in [20.0, 25.0, 40.0, 50.0, 60.0, 100.0] {
    var probe = DoubleNod()
    precondition(!probe.hasSamples && !probe.settled)
    for i in 0...Int(hz * 0.4) {
        let t = Double(i) / hz
        _ = probe.sample(pitch: 0.3, at: t)
        precondition(probe.hasSamples && probe.settled == (t >= 0.25))
    }
    _ = probe.sample(pitch: 0.3, at: 1)
    precondition(probe.hasSamples && !probe.settled)
    tests += 1
    simulate("overshoot", expected: 1, hz:hz) { nod($0, 0.5) - nod($0, 0.875) + nod($0, 1.25) }
    simulate("inverted overshoot", expected: 1, hz:hz) { -nod($0, 0.5) + nod($0, 0.875) - nod($0, 1.25) }
    simulate("two", expected: 1, hz:hz) { nod($0, 0.5) + nod($0, 0.94) }
    simulate("inverted", expected: 1, hz:hz) { -nod($0, 0.7) - nod($0, 1.1) }
    simulate("idle", expected:0, hz:hz) { _ in 0.0 }
    simulate("one", expected:0, hz:hz) { nod($0,0.5) }
    simulate("too small", expected:0, hz:hz) { nod($0,0.5,9) + nod($0,0.95,9) }
    simulate("too slow", expected:0, hz:hz) { nod($0,0.5) + nod($0,1.8) }
    simulate("opposite", expected:0, hz:hz) { nod($0,0.5) - nod($0,0.95) }
    simulate("slow look", expected:0, hz:hz) { 25 * sin($0 * 1.7) }
    simulate("gap", expected:0, hz:hz) { (0.85...1.1).contains($0) ? nil : nod($0,0.5) + nod($0,1.17) }
    simulate("look down", expected:0, hz:hz) { (0.7...2.5).contains($0) ? 19 : 0 }
}
print("Passed \(tests) synthetic double nod tests.")
