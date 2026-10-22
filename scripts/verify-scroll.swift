import AppKit
import Darwin

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError(message) }
    print("PASS \(message)")
}

func frame(width: Int = 160, height: Int = 400, offset: Int, header: Int = 0, blank: Bool = false) -> CGImage {
    let count = width * height * 4
    let storage = mmap(nil, count, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)!
    precondition(storage != MAP_FAILED)
    memset(storage, 255, count)
    let pixels = storage.assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
        for x in 0..<width {
            let sourceY = y < header ? y : y + offset
            let seed = UInt64(sourceY + 1) &* 6364136223846793005 &+ UInt64(x + 1) &* 1442695040888963407
            let hash = (seed ^ (seed >> 29)) &* 0x9e3779b97f4a7c15
            let index = (y * width + x) * 4
            for c in 0..<3 { pixels[index + c] = blank ? 240 : UInt8(truncatingIfNeeded: hash >> (c * 8 + 16)) }
        }
    }
    let provider = CGDataProvider(dataInfo: nil, data: storage, size: count,
        releaseData: { _, data, count in munmap(UnsafeMutableRawPointer(mutating: data), count) })!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func bytes(_ image: CGImage) -> Data {
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Data(bytes: context.data!, count: image.width * image.height * 4)
}

func footprint() -> (UInt64, UInt64) {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    precondition(result == 0)
    return (info.ri_phys_footprint, info.ri_lifetime_max_phys_footprint)
}

@main struct VerifyScroll {
    static func main() {
        for header in [0, 44] {
            let stitcher = ScrollStitcher()
            for offset in [0, 271, 548, 803] {
                check(stitcher.append(frame(offset: offset, header: header)) == .appended, "append offset \(offset), header \(header)")
            }
            let result = stitcher.finish()!
            check(bytes(result) == bytes(frame(height: 1203, offset: 0)), "pixel exact sequence; sticky header appears once (\(header))")
            check(stitcher.strips.isEmpty && stitcher.height == 0, "finish releases strips")
        }
        let gray = ScrollGrayFrame(frame(offset: 0))!
        check(gray.downwardOffset(to: gray) == 0, "identical offset zero")
        let blank = ScrollStitcher()
        check(blank.append(frame(offset: 0, blank: true)) == .appended, "blank initial")
        // The bottom band is blank everywhere, but the image has changed above it.
        let changed = frame(offset: 1, blank: true)
        let context = CGContext(data: nil, width: 160, height: 400, bitsPerComponent: 8, bytesPerRow: 640,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(changed, in: CGRect(x: 0, y: 0, width: 160, height: 400))
        context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 300, width: 160, height: 20))
        check(blank.append(context.makeImage()!) == .ambiguous, "blank band ambiguity rejected")
        blank.clear()
        check(blank.strips.isEmpty && blank.height == 0, "cancel releases strips")

        dryRun(kind: "bottom")
        dryRun(kind: "limit")
        dryRun(kind: "disappear")
        dryRun(kind: "cancel")
        dryRun(kind: "ambiguous")
        dryRun(kind: "iterations")
        cancelInFlight()
        autoreleasepool {
            let stitcher = ScrollStitcher()
            var offset = 0
            while stitcher.height < ScrollStitcher.heightLimit {
                let result = autoreleasepool { stitcher.append(frame(width: 2400, height: 1200, offset: offset)) }
                check(result == .appended || result == .limit, "memory append \(offset)")
                offset += 850
            }
            let before = footprint()
            var final: CGImage? = stitcher.finish()
            check(final?.height == 30_000 && final?.width == 2400, "2400 × 30000 final")
            let composed = footprint()
            print("MEMORY before=\(before.0) composed=\(composed.0) peak=\(composed.1) bytes")
            weak let weakFinal = final
            final = nil
            check(stitcher.strips.isEmpty, "large compose releases strips")
            print("MEMORY finalReleased=\(weakFinal == nil)")
        }
        autoreleasepool {
            let cancelled = ScrollStitcher()
            for offset in stride(from: 0, through: 5100, by: 850) {
                _ = autoreleasepool { cancelled.append(frame(width: 2400, height: 1200, offset: offset)) }
            }
            weak let firstStrip = cancelled.strips.first
            let before = footprint().0
            cancelled.clear()
            check(firstStrip == nil && cancelled.strips.isEmpty && cancelled.height == 0, "cancel frees actual image references")
            print("MEMORY cancelBefore=\(before) cancelAfter=\(footprint().0)")
        }
        Thread.sleep(forTimeInterval: 1)
        _ = malloc_zone_pressure_relief(nil, 0)
        print("MEMORY released=\(footprint().0) peak=\(footprint().1) bytes")
    }

    static func cancelInFlight() {
        let captured = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        var reply: ((CGImage?) -> Void)?
        let session = ScrollCaptureSession(environment: .init(capture: { callback in
            reply = callback; captured.signal()
        }, targetIsValid: { true }, scroll: { fatalError("scroll after cancellation") }))
        session.onEnd = { result in
            guard case .cancelled = result else { fatalError("late capture completed") }
            ended.signal()
        }
        session.start()
        check(captured.wait(timeout: .now() + 2) == .success, "capture in flight")
        session.cancel()
        check(ended.wait(timeout: .now() + 2) == .success, "cancel does not wait for capture callback")
        reply?(frame(offset: 0))
        check(ended.wait(timeout: .now() + 0.1) == .timedOut, "late callback cannot deliver output")
    }

    static func dryRun(kind: String) {
        let done = DispatchSemaphore(value: 0)
        var step = 0
        var captures = 0
        var end: String?
        var paused = false
        let session = ScrollCaptureSession(environment: .init(capture: { reply in
            captures += 1
            reply(frame(height: kind == "limit" ? 1200 : kind == "iterations" ? 80 : 400,
                offset: kind == "bottom" ? min(step, 2) * 271 : step * (kind == "limit" ? 850 : kind == "iterations" ? 50 : 271),
                blank: kind == "ambiguous" && step > 0))
        }, targetIsValid: { kind != "disappear" || step < 1 }, scroll: {
            step += 1; return true
        }, probeInterval: 0.001, settleTimeout: 0.01))
        session.onUpdate = { _, _, isPaused in
            if kind == "cancel" { session.cancel() }
            if isPaused { paused = true; session.finish() }
        }
        session.onEnd = { result in
            switch result {
            case .completed(let image, _): end = kind == "limit" && image.height != 30_000 ? "wrong cap" : "completed"
            case .cancelled: end = "cancelled"
            case .aborted: end = "aborted"
            }
            done.signal()
        }
        session.start()
        check(done.wait(timeout: .now() + 30) == .success, "state machine \(kind) terminates")
        let expected = kind == "disappear" ? "aborted" : kind == "cancel" ? "cancelled" : "completed"
        check(end == expected, "state machine \(kind): \(end ?? "nil")")
        if kind == "iterations" { check(paused && step == 199, "200 iteration ceiling pauses") }
        if kind == "ambiguous" { check(paused && captures >= 7 && step == 1, "one stable retry then paused, no extra scroll") }
    }
}
