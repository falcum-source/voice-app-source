import Dispatch
import Foundation

// The parts of a stream's sound and picture queues that need nothing from iOS, so native/test/run_sound_track.swift
// runs them as they are on any machine.

/// How one sample of uncompressed sound is stored, read as a 16-bit value held as a float. USB microphones also come
/// as 24 and 32-bit whole numbers, which were silent on the stream when only 16-bit ones were read.
struct SoundSample {
    let bits: Int
    /// The room a sample takes (a 24-bit one comes packed in 3 bytes or in 4).
    let bytes: Int
    let floating: Bool
    let bigEndian: Bool
    /// A sample smaller than its room sits at the top of it.
    let alignedHigh: Bool

    init?(bits: Int, bytes: Int, floating: Bool, bigEndian: Bool, alignedHigh: Bool) {
        let known = floating ? bits == 32 && bytes == 4
            : (bits == 16 && bytes == 2) || (bits == 24 && (bytes == 3 || bytes == 4)) || (bits == 32 && bytes == 4)
        guard known else { return nil }
        self.bits = bits
        self.bytes = bytes
        self.floating = floating
        self.bigEndian = bigEndian
        self.alignedHigh = alignedHigh
    }

    func read(_ data: UnsafeRawPointer, at offset: Int) -> Float {
        var raw: UInt32 = 0
        for i in 0..<bytes {
            let byte = UInt32(data.load(fromByteOffset: offset + i, as: UInt8.self))
            raw |= byte << UInt32(8 * (bigEndian ? bytes - 1 - i : i))
        }
        if floating { return Float(bitPattern: raw) * 32768 }
        // Move the sample's sign to the top of the 32 bits, whatever its size.
        let shift = bytes == 4 && alignedHigh ? 0 : 32 - bits
        return Float(Int32(bitPattern: raw << UInt32(shift))) / 65536
    }
}

/// Stereo sound at any rate to 48 kHz, as one stream across packets.
struct SoundResampler {
    private static let half = 16
    private static let taps = half * 2
    private static let phases = 256

    let rate: Double
    private let kernel: [Float]
    // The frames still needed, left and right in turn. Empty before the first one, which then also stands in for the
    // ones before it (as the last one does for those after it in finish): sound next to nothing isn't a click.
    private var input: [Float] = []
    // Where the next sample out is, in frames of [input].
    private var at = Double(half - 1)

    init(rate: Double) {
        self.rate = rate
        // A windowed sinc for each of 256 places between two samples, and the next one's first.
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 {
                term *= (x / 2 / Double(k)) * (x / 2 / Double(k))
                sum += term
            }
            return sum
        }
        let cutoff = 0.95 * min(1, 48000 / rate), beta = 7.0
        var made = [Float]()
        made.reserveCapacity((Self.phases + 1) * Self.taps)
        for phase in 0...Self.phases {
            let f = Double(phase) / Double(Self.phases)
            let row = (0..<Self.taps).map { k -> Double in
                let x = Double(k - (Self.half - 1)) - f
                let edge = x / Double(Self.half)
                guard abs(edge) < 1 else { return 0 }
                let sinc = x == 0 ? 1 : sin(.pi * x * cutoff) / (.pi * x * cutoff)
                return sinc * bessel(beta * (1 - edge * edge).squareRoot())
            }
            let sum = row.reduce(0, +)
            made.append(contentsOf: row.map { Float($0 / sum) })
        }
        kernel = made
    }

    /// Sound taken in and not given out yet, in 48 kHz frames.
    var pending: Double { input.isEmpty ? 0 : (Double(input.count / 2) - at) * 48000 / rate }

    /// Takes in the frames from [first] on and adds what can be made of them to [output] (left and right in turn).
    /// [bend] runs it a hair faster or slower (1: as it is).
    mutating func add(left: [Float], right: [Float], from first: Int, bend: Double, to output: inout [Float]) {
        guard first < left.count else { return }
        input.reserveCapacity(input.count + (Self.half + left.count - first) * 2)
        if input.isEmpty {
            for _ in 1..<Self.half { input += [left[first], right[first]] }
        }
        for i in first..<left.count {
            input.append(left[i])
            input.append(right[i])
        }
        run(bend: bend, to: &output)
    }

    /// Gives out everything still inside, and starts afresh.
    mutating func finish(to output: inout [Float]) {
        guard !input.isEmpty else { return }
        let last = [input[input.count - 2], input[input.count - 1]]
        for _ in 0..<Self.half { input += last }
        run(bend: 1, to: &output)
        input.removeAll(keepingCapacity: true)
        at = Double(Self.half - 1)
    }

    private mutating func run(bend: Double, to output: inout [Float]) {
        let frames = input.count / 2
        let step = rate / 48000 * bend
        var t = at
        input.withUnsafeBufferPointer { source in
            kernel.withUnsafeBufferPointer { weights in
                while true {
                    let whole = Int(t)
                    guard whole + Self.half < frames else { break }
                    let f = t - Double(whole)
                    if f == 0 && step == 1 {
                        // Already at 48 kHz: as it came.
                        output.append(source[whole * 2])
                        output.append(source[whole * 2 + 1])
                    } else {
                        let place = f * Double(Self.phases)
                        let row = Int(place), mix = Float(place - Double(Int(place)))
                        let a = row * Self.taps, b = a + Self.taps
                        var x = (whole - (Self.half - 1)) * 2
                        var l: Float = 0, r: Float = 0
                        for k in 0..<Self.taps {
                            let w = weights[a + k] + (weights[b + k] - weights[a + k]) * mix
                            l += source[x] * w
                            r += source[x + 1] * w
                            x += 2
                        }
                        output.append(l)
                        output.append(r)
                    }
                    t += step
                }
            }
        }
        let passed = Int(t) - (Self.half - 1)
        if passed > 0 {
            input.removeFirst(passed * 2)
            t -= Double(passed)
        }
        at = t
    }
}

/// A stream's sound as one unbroken 48 kHz track, whatever iOS hands over: blocks of 1024 frames, each starting
/// exactly where the one before ended.
///
/// The packets' own times wobble, their rate can change (a USB microphone plugged in), they can come late, and there
/// can be none at all while nothing plays. Passed on as they came, HaishinKit put a few silent samples (a click)
/// wherever a time was a little ahead and told the stream's server about a new kind of sound at every other rate; and
/// your voice, which goes out with the phone's sound, was only heard while something played. Here small differences
/// are taken up by running a hair faster or slower, and real holes are filled with silence of the right length.
struct SoundTrack {
    static let rate = 48000.0
    static let block = 1024
    /// How long to wait for the phone's sound before silence goes out in its place: at first, and at most (it grows
    /// when sound turns out to come later than that).
    private static let firstWait = 0.2, longestWait = 1.5
    /// A packet this far from where the one before ended (60 ms) is a hole or a repeat, not a wobble.
    private static let apart = 2880.0
    private static let fade = 96

    /// Where the next block starts, in 48 kHz frames of iOS's clock.
    private(set) var position: Int64 = 0
    private(set) var wait = firstWait
    private var started = false
    private var ready: [Float] = []
    private var resampler: SoundResampler?
    // Silence went out up to here because nothing had come.
    private var filled = Int64.min
    private var drift = 0.0, wobble = 0.0, bend = 1.0
    private var rising = 0
    private var last: (Float, Float) = (0, 0)

    // For the stream's report.
    private var holes = 0, repeats = 0, silent = 0, blocks = 0, slowest = 0.0

    private var end: Double { Double(position) + Double(ready.count / 2) + (resampler?.pending ?? 0) }

    /// A packet of the phone's sound (16-bit values held as floats) that starts at [time], handed over at [now]
    /// (seconds on iOS's clock).
    mutating func add(left: [Float], right: [Float], rate: Double, time: Double, now: Double) {
        guard !left.isEmpty, left.count == right.count, rate >= 8000, rate <= 192_000, now.isFinite else { return }
        let length = Double(left.count) / rate
        // A time that can't be right: as if it was heard just now.
        let heard = time.isFinite && abs(now - time - length) < Self.longestWait ? time : now - length
        slowest = max(slowest, now - heard - length)
        let start = heard * Self.rate
        if !started {
            started = true
            position = Int64(start.rounded())
        }
        if resampler?.rate != rate {
            resampler?.finish(to: &ready)
            resampler = SoundResampler(rate: rate)
        }
        if start < Double(filled) {
            // It came after silence went out in its place: wait as long as it took from now on.
            wait = max(wait, min(Self.longestWait, now - heard + 0.05))
        }
        let error = start - end
        wobble += (min(Self.apart * 2, abs(error - drift)) - wobble) * 0.05
        let limit = max(Self.apart, min(Self.apart * 4, wobble * 6))
        var first = 0
        if error > limit {
            holes += 1
            resampler?.finish(to: &ready)
            quiet(Int((start - end).rounded()))
            settle()
        } else if error < -limit {
            repeats += 1
            first = min(left.count, Int((-error * rate / Self.rate).rounded()))
            resampler?.finish(to: &ready)
            settle()
            if first == left.count { return }
        } else {
            drift += (error - drift) * 0.05
            // 10 ms off: run 0.1% faster or slower (not heard) until it's right again.
            if drift > 480 { bend = 0.999 } else if drift < -480 { bend = 1.001 } else if abs(drift) < 48 { bend = 1 }
        }
        let from = ready.count
        resampler?.add(left: left, right: right, from: first, bend: bend, to: &ready)
        var i = from
        while rising > 0, i < ready.count {
            let gain = 1 - Float(rising) / Float(Self.fade)
            ready[i] *= gain
            ready[i + 1] *= gain
            rising -= 1
            i += 2
        }
        if ready.count >= 2 { last = (ready[ready.count - 2], ready[ready.count - 1]) }
    }

    /// The next block, if it's there or has been waited for long enough; nil when there's nothing to send yet.
    mutating func next(now: Double) -> (sound: [Float], position: Int64)? {
        guard now.isFinite else { return nil }
        let due = (now - wait) * Self.rate
        if !started {
            // Nothing has played yet: the track starts without it.
            started = true
            position = Int64(due.rounded())
        }
        let size = Self.block * 2
        if ready.count < size {
            guard due >= Double(position) + Double(Self.block) else { return nil }
            resampler?.finish(to: &ready)
            if ready.count < size {
                quiet(Self.block - ready.count / 2)
                filled = position + Int64(Self.block)
                silent += 1
            }
            settle()
        }
        blocks += 1
        defer {
            ready.removeFirst(size)
            position += Int64(Self.block)
        }
        return (Array(ready[0..<size]), position)
    }

    /// Silence, with the sound before it let down gently instead of cut off.
    private mutating func quiet(_ frames: Int) {
        guard frames > 0 else { return }
        if ready.count >= 2 { last = (ready[ready.count - 2], ready[ready.count - 1]) }
        for i in 0..<frames {
            let gain = max(0, 1 - Float(i + 1) / Float(Self.fade))
            ready.append(last.0 * gain)
            ready.append(last.1 * gain)
        }
        last = (0, 0)
    }

    /// After a hole or a repeat: the sound comes back in gently, and where it is counts from there.
    private mutating func settle() {
        rising = Self.fade
        drift = 0
        bend = 1
    }

    /// What happened since the last call.
    mutating func report() -> String {
        defer { holes = 0; repeats = 0; silent = 0; blocks = 0; slowest = 0 }
        return String(format: "sound blocks %d, silent %d, holes %d, repeats %d, came after %.0f ms at most, waits %.0f ms",
                      blocks, silent, holes, repeats, slowest * 1000, wait * 1000)
    }
}

/// Work on the newest item only, off the caller's thread: one being worked on and one waiting, which a newer one
/// replaces. ReplayKit hands over pictures and sound in turn, so a picture drawn while it waited held up the sound
/// behind it: on a busy iPad the stream's sound broke up, most of all while something extra was drawn.
final class NewestOnly<Item> {
    private let queue: DispatchQueue
    private let work: (Item) -> Void
    private let lock = NSLock()
    private var waiting: Item?
    private var busy = false
    private var closed = false
    private var replaced = 0

    init(label: String, work: @escaping (Item) -> Void) {
        queue = DispatchQueue(label: label, qos: .userInitiated, autoreleaseFrequency: .workItem)
        self.work = work
    }

    func add(_ item: Item) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        if waiting != nil { replaced += 1 }
        waiting = item
        if !busy {
            busy = true
            queue.async { self.run() }
        }
    }

    private func run() {
        lock.lock()
        let item = waiting
        waiting = nil
        if item == nil { busy = false }
        lock.unlock()
        guard let item else { return }
        work(item)
        // One at a time, so each leaves nothing behind before the next.
        queue.async { self.run() }
    }

    /// How many were replaced by a newer one since the last call.
    func takeReplaced() -> Int {
        lock.lock()
        defer { replaced = 0; lock.unlock() }
        return replaced
    }

    /// Nothing is worked on after this returns.
    func close() {
        lock.lock()
        closed = true
        waiting = nil
        lock.unlock()
        queue.sync {}
    }
}
