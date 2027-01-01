import Foundation

// Compiled with ios/Broadcast/SoundTrack.swift as it is (run_broadcast.sh).

// Says what went wrong in an optimised build too.
func check(_ right: Bool, _ what: @autoclosure () -> String = "", line: Int = #line) {
    guard !right else { return }
    print("run_sound_track.swift:\(line) failed \(what())")
    exit(1)
}

struct Dice {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 33) / Double(1 << 31)
    }
}

func tone(_ hz: Double, _ t: Double) -> Float { Float(10000 * sin(2 * .pi * hz * t)) }

/// The part of [sound] that isn't a steady tone of [hz], in dB below it.
func noise(_ sound: [Float], _ hz: Double) -> Double {
    var a = 0.0, b = 0.0
    for (i, x) in sound.enumerated() {
        a += Double(x) * sin(2 * .pi * hz * Double(i) / 48000)
        b += Double(x) * cos(2 * .pi * hz * Double(i) / 48000)
    }
    a *= 2 / Double(sound.count)
    b *= 2 / Double(sound.count)
    var rest = 0.0, all = 0.0
    for (i, x) in sound.enumerated() {
        let fit = a * sin(2 * .pi * hz * Double(i) / 48000) + b * cos(2 * .pi * hz * Double(i) / 48000)
        rest += (Double(x) - fit) * (Double(x) - fit)
        all += fit * fit
    }
    return 10 * log10(all / max(rest, 1e-9))
}

// Resampling: clean tones, and one stream whatever the packets are.
for (rate, hz, least) in [(44100.0, 1000.0, 70.0), (44100, 12000, 60), (32000, 5000, 65), (16000, 3000, 65), (96000, 10000, 65)] {
    var output = [[Float]]()
    for packet in [[1024], [160, 441, 1, 7, 999]] {
        var resampler = SoundResampler(rate: rate)
        var out = [Float](), at = 0, n = 0
        while at < Int(rate) {
            let frames = packet[n % packet.count]
            let samples = (at..<at + frames).map { tone(hz, Double($0) / rate) }
            resampler.add(left: samples, right: samples.map { -$0 }, from: 0, bend: 1, to: &out)
            at += frames
            n += 1
            check(abs(Double(out.count / 2) + resampler.pending - Double(at) * 48000 / rate) < 0.001)
        }
        output.append(stride(from: 0, to: 90000, by: 2).map { out[$0] })
        for i in 0..<45000 { check(out[i * 2] == -out[i * 2 + 1]) }
    }
    // A whole number of turns, away from the start.
    let middle = Array(output[0][4800..<43200])
    check(noise(middle, hz) > least, "\(rate) \(hz): \(noise(middle, hz)) dB")
    for i in 0..<45000 { check(abs(output[0][i] - output[1][i]) < 0.5) }
    // In its place: no delay.
    for i in 100..<1000 { check(abs(output[0][i] - tone(hz, Double(i) / 48000)) < 60) }
}

// 48 kHz goes through as it came.
do {
    var resampler = SoundResampler(rate: 48000), out = [Float]()
    let left = (0..<3000).map { Float($0) }, right = left.map { $0 + 0.5 }
    resampler.add(left: left, right: right, from: 0, bend: 1, to: &out)
    resampler.finish(to: &out)
    check(out.count == 6000)
    for i in 0..<3000 { check(out[i * 2] == left[i] && out[i * 2 + 1] == right[i]) }
}
print("Stream sound resampling passed")

/// A phone playing [sound] into a track, with the timer's turns every 20 ms: what came out, as one piece.
struct Phone {
    var track = SoundTrack()
    var out = [Float]()
    var first: Int64?
    var next: Int64?
    var now = 1000.0
    var turn = 1000.0
    /// The furthest a block came behind the clock.
    var behind = 0.0

    mutating func drain() {
        while let (sound, position) = track.next(now: now) {
            check(sound.count == 2048)
            if let next { check(position == next, "a block doesn't start where the last one ended") }
            if first == nil { first = position }
            next = position + 1024
            behind = max(behind, now - Double(position) / 48000)
            for i in stride(from: 0, to: 2048, by: 2) { out.append(sound[i]) }
        }
    }

    mutating func run(to time: Double) {
        while turn <= time {
            now = max(now, turn)
            drain()
            turn += 0.02
        }
        now = max(now, time)
    }

    mutating func hand(_ samples: [Float], rate: Double, time: Double) {
        track.add(left: samples, right: samples, rate: rate, time: time, now: now)
        drain()
    }

    /// What came out from [from] to [to] (seconds on the clock).
    func heard(_ from: Double, _ to: Double) -> ArraySlice<Float> {
        out[(Int(from * 48000) - Int(first!))..<(Int(to * 48000) - Int(first!))]
    }
}

/// The biggest jump between neighbours: a 440 Hz tone of 10000 moves 576 a sample at most, a click far more.
func jump(_ sound: ArraySlice<Float>) -> Float {
    zip(sound, sound.dropFirst()).map { abs($0 - $1) }.max() ?? 0
}

// Ten minutes of packets whose times wobble, on a sound clock that runs 80 millionths fast: no clicks, no holes, and
// never more than 15 ms from where it belongs.
for (rate, off) in [(44100.0, 1.00008), (48000, 0.99992)] {
    var phone = Phone(), dice = Dice(state: 7)
    var n = 0
    while n < Int(rate) * 600 / 1024 {
        let real = 1000 + Double(n * 1024) / (rate * off)
        phone.run(to: real + 1024 / rate + 0.03 + dice.next() * 0.03)
        let samples = (0..<1024).map { tone(440, Double(n * 1024 + $0) / rate) }
        phone.hand(samples, rate: rate, time: real + (dice.next() - 0.5) * 0.004)
        n += 1
        if n == 10 { // after the silence before the first packet
            _ = phone.track.report()
            phone.behind = 0
        }
    }
    let report = phone.track.report()
    check(report.contains("holes 0, repeats 0") && report.contains("silent 0"), report)
    check(jump(phone.out[...]) < 620, "\(jump(phone.out[...]))")
    // Count the turns of the tone to see where its end came out.
    let turns = zip(phone.out, phone.out.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
    let played = Double(turns) / 440, real = (Double(phone.next!) / 48000 - 1000) * off
    check(abs(played - real) < 0.015, "\(played) \(real)")
    check(phone.behind < 0.2)
}
print("Stream sound clock drift and wobble passed")

// Nothing playing: silence goes out all the same (your voice is mixed into it), a fixed time behind the clock.
do {
    var phone = Phone()
    phone.run(to: 1010)
    check(phone.out.count > 9 * 48000 && phone.out.allSatisfy { $0 == 0 })
    check(phone.behind < 0.2 + 1024 / 48000.0 + 0.021)
    // A game starts: its sound is where it belongs, without a click, and later packets follow on.
    for n in 0..<400 {
        let time = 1010 + Double(n * 1024) / 44100
        phone.run(to: time + 0.06)
        phone.hand((0..<1024).map { tone(440, Double(n * 1024 + $0) / 44100) }, rate: 44100, time: time)
    }
    for i in 200..<4000 {
        let want = tone(440, Double(i) / 48000)
        check(abs(phone.out[Int(1010 * 48000) - Int(phone.first!) + i] - want) < 200)
    }
    check(jump(phone.heard(1009, 1018)) < 620)
    let report = phone.track.report()
    check(report.contains("holes 1, repeats 0"), report)
    // It stops, and starts again a second later.
    phone.run(to: 1020.3)
    check(phone.heard(1019.5, 1020).allSatisfy { $0 == 0 })
    phone.hand((0..<1024).map { _ in 5000 }, rate: 44100, time: 1020.25)
    phone.run(to: 1021)
    check(phone.heard(1020.24, 1020.2499).allSatisfy { $0 == 0 })
    check(abs(phone.heard(1020.26, 1020.261).first! - 5000) < 5)
    check(jump(phone.heard(1018.2, 1020.7)) < 620)
}

// Everything comes 320 ms late: one hole, then it waits long enough and nothing is missing.
do {
    var phone = Phone()
    for n in 0..<800 {
        let time = 1000 + Double(n * 1024) / 48000
        phone.run(to: time + 0.32)
        phone.hand((0..<1024).map { tone(440, Double(n * 1024 + $0) / 48000) }, rate: 48000, time: time)
    }
    check(phone.track.wait > 0.32 && phone.track.wait < 0.4, "\(phone.track.wait)")
    check(jump(phone.heard(1002, 1016)) < 620)
    check(phone.heard(1002, 1016).filter { $0 == 0 }.count < 48000 * 14 / 1000)
}

// ReplayKit held up for 300 ms (a busy iPad), then everything at once, over and over: whole from the second time on.
do {
    var phone = Phone()
    var held = [(Double, [Float])]()
    for n in 0..<1400 {
        let time = 1000 + Double(n * 1024) / 48000
        phone.run(to: time + 0.04)
        held.append((time, (0..<1024).map { tone(440, Double(n * 1024 + $0) / 48000) }))
        if n % 100 < 14 && n > 100 { continue }
        for (time, sound) in held { phone.hand(sound, rate: 48000, time: time) }
        held = []
    }
    _ = phone.track.report()
    check(jump(phone.heard(1006, 1029)) < 620)
    check(phone.heard(1006, 1029).filter { $0 == 0 }.count < 48000 * 23 / 1000)
}

// A microphone plugged in turns the phone's sound to another rate: the track stays 48 kHz and whole.
do {
    var phone = Phone()
    var time = 1000.0
    for rate in [44100.0, 48000, 16000, 24000, 44100] {
        for _ in 0..<100 {
            phone.run(to: time + 0.05)
            phone.hand((0..<480).map { tone(440, time - 1000 + Double($0) / rate) }, rate: rate, time: time)
            time += 480 / rate
        }
        if time < 1002 { _ = phone.track.report() } // the silence before the first packet
    }
    let report = phone.track.report()
    check(report.contains("holes 0, repeats 0") && report.contains("silent 0"), report)
    check(jump(phone.heard(1000.1, time - 0.3)) < 2500)
}

// Times that can't be right, and packets that can't be read.
do {
    var phone = Phone()
    for n in 0..<300 {
        phone.run(to: 1000 + Double(n * 1024) / 48000)
        phone.hand([Float](repeating: 1000, count: 1024), rate: 48000, time: n % 2 == 0 ? .nan : 5)
    }
    check(phone.heard(1001, 1005).filter { $0 == 1000 }.count > 4 * 48000 * 9 / 10)
    phone.track.add(left: [], right: [], rate: 48000, time: 1, now: 1)
    phone.track.add(left: [1], right: [1], rate: 0, time: 1, now: 1)
    phone.track.add(left: [1], right: [1], rate: 48000, time: 1, now: .nan)
    check(phone.track.next(now: .nan) == nil)
}
print("Stream sound silence, late packets and rate changes passed")

// Every way a microphone stores a sample.
func read(_ bytes: [UInt8], bits: Int, floating: Bool = false, big: Bool = false, high: Bool = false) -> Float? {
    guard let format = SoundSample(bits: bits, bytes: bytes.count, floating: floating, bigEndian: big, alignedHigh: high) else { return nil }
    // Away from the start of the buffer, where nothing is lined up.
    return ([0xee] + bytes).withUnsafeBytes { format.read($0.baseAddress!, at: 1) }
}
for value: Int32 in [0, 1, -1, 1234, -1234, 32767, -32768] {
    let wide = UInt32(bitPattern: value << 16)
    let b = (0..<4).map { UInt8(truncatingIfNeeded: wide >> (8 * $0)) } // little end first
    let want = Float(value)
    check(read([b[2], b[3]], bits: 16) == want && read([b[3], b[2]], bits: 16, big: true) == want)
    check(read([b[1], b[2], b[3]], bits: 24) == want && read([b[3], b[2], b[1]], bits: 24, big: true) == want)
    check(read(b, bits: 32) == want && read(b.reversed(), bits: 32, big: true) == want)
    check(read([0, b[1], b[2], b[3]], bits: 24, high: true) == want)
    check(read([b[1], b[2], b[3], value < 0 ? 0xff : 0], bits: 24) == want)
    let float = (Float(value) / 32768).bitPattern
    let f = (0..<4).map { UInt8(truncatingIfNeeded: float >> (8 * $0)) }
    check(read(f, bits: 32, floating: true) == want && read(f.reversed(), bits: 32, floating: true, big: true) == want)
}
check(read([0], bits: 8) == nil && read([0, 0, 0, 0], bits: 16, floating: true) == nil)
print("Microphone sample formats passed")

// One picture drawn, one waiting, the newest wins, and nothing after it's closed.
do {
    let lock = NSLock(), started = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0)
    var drawn = [Int]()
    let pictures = NewestOnly<Int>(label: "test") { n in
        started.signal()
        go.wait()
        lock.lock()
        drawn.append(n)
        lock.unlock()
    }
    pictures.add(1)
    started.wait()
    let began = Date()
    for n in 2...50 { pictures.add(n) }
    check(Date().timeIntervalSince(began) < 0.5, "handing over a picture waited for the drawing")
    go.signal()
    started.wait()
    go.signal()
    while true {
        lock.lock()
        let n = drawn.count
        lock.unlock()
        if n == 2 { break }
        usleep(1000)
    }
    check(drawn == [1, 50] && pictures.takeReplaced() == 48 && pictures.takeReplaced() == 0)
    pictures.add(51)
    started.wait()
    pictures.add(52)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { go.signal() }
    pictures.close()
    check(drawn == [1, 50, 51])
    pictures.add(53)
    usleep(20000)
    check(drawn == [1, 50, 51])
}
print("Newest picture only passed")
