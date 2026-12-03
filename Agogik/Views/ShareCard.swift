import SwiftUI
import AVFoundation
import AgogikCore

/// Geometry shared by the card renderer and the video playhead.
struct PlotMapper {
    var rect: CGRect
    var xRange: ClosedRange<Double>
    var yRange: ClosedRange<Double>

    func x(_ beat: Double) -> CGFloat {
        rect.minX + CGFloat((beat - xRange.lowerBound) / max(1e-9, xRange.upperBound - xRange.lowerBound)) * rect.width
    }
    func y(_ v: Double) -> CGFloat {
        rect.maxY - CGFloat((v - yRange.lowerBound) / max(1e-9, yRange.upperBound - yRange.lowerBound)) * rect.height
    }
}

/// Data for a social card: one performance against another, over a window of beats.
struct CardData {
    var title: String
    var composer: String
    var primaryName: String
    var primaryBPM: Double
    var otherName: String?
    var otherBPM: Double?
    var primary: [ChartPoint]
    var other: [ChartPoint]
    var deviations: [Deviation]
    var labels: [Int: String]
    var callout: String?
    var xRange: ClosedRange<Double>
    var yRange: ClosedRange<Double>

    static func make(piece: Piece, primary: PerformanceRecord, other: PerformanceRecord?, deviations: [Deviation],
                     window: ClosedRange<Int>? = nil) -> CardData {
        let pv = CurveBuilder.values(primary.curve, metric: .tempo, smooth: true)
        let ov = other.map { CurveBuilder.values($0.curve, metric: .tempo, smooth: true) } ?? [:]
        let keys = pv.keys.sorted()
        let lo = window?.lowerBound ?? keys.first ?? 0, hi = window?.upperBound ?? keys.last ?? 1
        let p = CurveBuilder.points(pv.filter { $0.key >= lo && $0.key <= hi })
        let o = CurveBuilder.points(ov.filter { $0.key >= lo && $0.key <= hi })
        let ys = (p + o).map(\.y).sorted()
        let ylo = ys.isEmpty ? 0 : ys[Int(Double(ys.count - 1) * 0.02)]
        let yhi = ys.isEmpty ? 1 : ys[Int(Double(ys.count - 1) * 0.98)]
        let pad = max(2, (yhi - ylo) * 0.15)
        let devs = deviations.filter { $0.toBeat >= lo && $0.fromBeat <= hi }
        var callout: String?
        if let d = devs.first {
            callout = "\(spanLabel(d.fromBeat, d.toBeat, in: primary.curve))  \(DeviationStyle.title(d.kind)) \(DeviationStyle.amount(d))"
        }
        return CardData(title: piece.displayTitle, composer: piece.composer, primaryName: primary.label,
                        primaryBPM: primary.curve.medianBPM, otherName: other?.label, otherBPM: other?.curve.medianBPM,
                        primary: p, other: o, deviations: devs, labels: measureLabels([primary.curve]), callout: callout,
                        xRange: Double(lo)...Double(max(hi, lo + 1)), yRange: (ylo - pad)...(yhi + pad))
    }
}

/// The picture posted to social media. Drawn with Canvas so the video can place its playhead exactly.
struct ShareCardView: View {
    var data: CardData
    var size: CGSize                  // in points
    var plotRect: CGRect { CGRect(x: 26, y: size.height * 0.34, width: size.width - 52, height: size.height * 0.42) }

    static let ink = Color(red: 0.11, green: 0.12, blue: 0.14)
    static let paper = Color.white
    static let otherColor = Color(red: 0.69, green: 0.32, blue: 0.87)   // the reference colour of the in-app chart
    static let youColor = Color(red: 0.0, green: 0.48, blue: 1.0)      // the accent colour of the in-app chart

    var body: some View {
        let mapper = PlotMapper(rect: plotRect, xRange: data.xRange, yRange: data.yRange)
        ZStack(alignment: .topLeading) {
            ShareCardView.paper
            VStack(alignment: .leading, spacing: 6) {
                Text(data.composer.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(1.6)
                    .foregroundStyle(ShareCardView.ink.opacity(0.55))
                Text(data.title).font(.system(size: 25, weight: .regular, design: .serif))
                    .foregroundStyle(ShareCardView.ink).lineLimit(2).minimumScaleFactor(0.7)
                VStack(alignment: .leading, spacing: 4) {
                    legendRow(color: ShareCardView.youColor, name: data.primaryName, bpm: data.primaryBPM, bold: true)
                    if let o = data.otherName { legendRow(color: ShareCardView.otherColor, name: o, bpm: data.otherBPM ?? 0, bold: false) }
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, 26).padding(.top, size.height * 0.07)

            Canvas { ctx, _ in
                // deviation bands
                for d in data.deviations {
                    let x0 = mapper.x(Double(d.fromBeat) - 0.5), x1 = mapper.x(Double(d.toBeat) + 0.5)
                    let r = CGRect(x: max(plotRect.minX, x0), y: plotRect.minY, width: max(1, min(plotRect.maxX, x1) - max(plotRect.minX, x0)), height: plotRect.height)
                    ctx.fill(Path(r), with: .color(DeviationStyle.color(d.kind).opacity(0.12)))
                }
                // measure ticks
                for (beat, label) in data.labels where Double(beat) >= data.xRange.lowerBound && Double(beat) <= data.xRange.upperBound {
                    let x = mapper.x(Double(beat))
                    var p = Path(); p.move(to: CGPoint(x: x, y: plotRect.maxY)); p.addLine(to: CGPoint(x: x, y: plotRect.maxY + 4))
                    ctx.stroke(p, with: .color(ShareCardView.ink.opacity(0.25)), lineWidth: 0.6)
                    // label every eighth measure; repeat passes (31′) are not labelled again
                    if !label.contains("'"), let m = Int(label.filter(\.isNumber)), m % 8 == 1 {
                        ctx.draw(Text(label).font(.system(size: 8)).foregroundStyle(ShareCardView.ink.opacity(0.45)),
                                 at: CGPoint(x: x, y: plotRect.maxY + 11))
                    }
                }
                func line(_ pts: [ChartPoint]) -> Path {
                    var p = Path()
                    for (i, q) in pts.enumerated() {
                        let pt = CGPoint(x: mapper.x(q.x), y: min(plotRect.maxY, max(plotRect.minY, mapper.y(q.y))))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    return p
                }
                ctx.stroke(line(data.other), with: .color(ShareCardView.otherColor), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                ctx.stroke(line(data.primary), with: .color(ShareCardView.youColor), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }

            VStack(alignment: .leading, spacing: 4) {
                if let c = data.callout {
                    Text(c).font(.system(size: 13, weight: .semibold)).foregroundStyle(ShareCardView.ink)
                }
                HStack(spacing: 12) {
                    Label { Text("Rushed") } icon: { RoundedRectangle(cornerRadius: 2).fill(Color.red.opacity(0.35)).frame(width: 10, height: 10) }
                    Label { Text("Held back") } icon: { RoundedRectangle(cornerRadius: 2).fill(Color.blue.opacity(0.35)).frame(width: 10, height: 10) }
                }
                .font(.system(size: 10)).foregroundStyle(ShareCardView.ink.opacity(0.6))
            }
            .padding(.horizontal, 26)
            .offset(y: plotRect.maxY + 24)

            HStack(alignment: .lastTextBaseline) {
                Text("Tempo, beat by beat").font(.system(size: 10)).foregroundStyle(ShareCardView.ink.opacity(0.5))
                Spacer()
                Text("Agogik").font(.system(size: 12, weight: .semibold, design: .serif)).foregroundStyle(ShareCardView.ink.opacity(0.7))
            }
            .padding(.horizontal, 26)
            .offset(y: size.height - 34)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.layoutDirection, .leftToRight)
    }

    func legendRow(color: Color, name: String, bpm: Double, bold: Bool) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 18, height: bold ? 3 : 2)
            Text(name).font(.system(size: 14, weight: bold ? .semibold : .regular)).foregroundStyle(ShareCardView.ink)
            Text(String(format: "%.0f BPM", bpm)).font(.system(size: 12).monospacedDigit()).foregroundStyle(ShareCardView.ink.opacity(0.55))
        }
    }
}

@MainActor
enum CardRenderer {
    static func image(_ data: CardData, size: CGSize, scale: CGFloat = 3) -> UIImage? {
        let r = ImageRenderer(content: ShareCardView(data: data, size: size))
        r.scale = scale
        return r.uiImage
    }
}

/// Short vertical video: the card with a playhead moving in time with the performance's own audio.
enum VideoExporter {
    struct Job: @unchecked Sendable {
        var background: CGImage
        var mapper: PlotMapper            // in pixels
        var beatTimes: [(beat: Double, time: Double)]
        var values: [Int: Double]
        var start: Double
        var duration: Double
        var audioURL: URL
        var outputURL: URL
    }

    static func export(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let silent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        let w = job.background.width, h = job.background.height
        let writer = try AVAssetWriter(outputURL: silent, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let fps = 30
        let frames = Int(job.duration * Double(fps))
        for f in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            let t = job.start + Double(f) / Double(fps)
            guard let pool = adaptor.pixelBufferPool else { break }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb else { break }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.draw(job.background, in: CGRect(x: 0, y: 0, width: w, height: h))
                // CoreGraphics origin is bottom-left; the mapper is top-left
                let beat = beatAt(t, job.beatTimes)
                let x = job.mapper.x(beat)
                ctx.setStrokeColor(UIColor(white: 0.1, alpha: 0.55).cgColor)
                ctx.setLineWidth(3)
                ctx.move(to: CGPoint(x: x, y: CGFloat(h) - job.mapper.rect.minY))
                ctx.addLine(to: CGPoint(x: x, y: CGFloat(h) - job.mapper.rect.maxY))
                ctx.strokePath()
                if let v = job.values[Int(beat.rounded())] {
                    let y = CGFloat(h) - min(job.mapper.rect.maxY, max(job.mapper.rect.minY, job.mapper.y(v)))
                    ctx.setFillColor(UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1).cgColor)
                    ctx.fillEllipse(in: CGRect(x: x - 11, y: y - 11, width: 22, height: 22))
                    ctx.setFillColor(UIColor.white.cgColor)
                    ctx.fillEllipse(in: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
            if f % 15 == 0 { progress(0.8 * Double(f) / Double(max(1, frames))) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw AudioDecodeError.unreadable }

        // add the performance audio for the same span
        let comp = AVMutableComposition()
        let videoAsset = AVURLAsset(url: silent)
        let audioAsset = AVURLAsset(url: job.audioURL)
        let length = CMTime(seconds: job.duration, preferredTimescale: 600)
        if let vt = try await videoAsset.loadTracks(withMediaType: .video).first,
           let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: vt, at: .zero)
        }
        if let at = try await audioAsset.loadTracks(withMediaType: .audio).first,
           let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try ca.insertTimeRange(CMTimeRange(start: CMTime(seconds: job.start, preferredTimescale: 600), duration: length), of: at, at: .zero)
        }
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw AudioDecodeError.unreadable }
        try? FileManager.default.removeItem(at: job.outputURL)
        session.outputURL = job.outputURL
        session.outputFileType = .mp4
        await session.export()
        try? FileManager.default.removeItem(at: silent)
        guard session.status == .completed else { throw session.error ?? AudioDecodeError.unreadable }
        progress(1)
        return job.outputURL
    }

    static func beatAt(_ t: Double, _ bt: [(beat: Double, time: Double)]) -> Double {
        guard let first = bt.first, let last = bt.last else { return 0 }
        if t <= first.time { return first.beat }
        if t >= last.time { return last.beat }
        var lo = 0, hi = bt.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if bt[m].time <= t { lo = m } else { hi = m } }
        let a = bt[lo], b = bt[hi]
        return a.beat + (t - a.time) / max(1e-6, b.time - a.time) * (b.beat - a.beat)
    }
}

/// Sheet that prepares the image and the video for posting.
struct ShareCardSheet: View {
    let piece: Piece
    let primary: PerformanceRecord
    let comparison: PerformanceRecord?
    let deviations: [Deviation]
    let metric: CurveMetric
    let audioURL: URL?
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var imageURL: URL?
    @State private var videoURL: URL?
    @State private var videoProgress: Double?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let img = image {
                        Image(uiImage: img).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                            .frame(maxHeight: 420)
                    } else {
                        ProgressView().frame(height: 300)
                    }
                    if let url = imageURL {
                        ShareLink(item: url) { Label("Share image", systemImage: "photo") .frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    if audioURL != nil {
                        if let v = videoURL {
                            ShareLink(item: v) { Label("Share video", systemImage: "video").frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered).controlSize(.large)
                        } else if let p = videoProgress {
                            ProgressView(value: p) { Text("Making the video…").font(.footnote) }
                        } else {
                            Button { Task { await makeVideo() } } label: {
                                Label("Make a 20-second video", systemImage: "video.badge.plus").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered).controlSize(.large)
                        }
                    }
                    Text("The video plays this performance's own recording. Share only recordings you have the right to post.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Could not complete", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .task { renderImage() }
        }
    }

    var safeName: String {
        (piece.displayTitle + " - " + primary.label).components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
    }

    func renderImage() {
        let data = CardData.make(piece: piece, primary: primary, other: comparison, deviations: deviations)
        guard let img = CardRenderer.image(data, size: CGSize(width: 360, height: 450)), let png = img.pngData() else { return }
        image = img
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safeName + ".png")
        try? png.write(to: url)
        imageURL = url
    }

    /// 20 s around the clearest difference (or the opening).
    func window() -> (start: Double, beats: ClosedRange<Int>) {
        let beats = primary.curve.beats
        let total = (beats.last?.time ?? 0)
        var start = max(0, (beats.first?.time ?? 0) - 0.3)
        if let d = deviations.first, let b = beats.first(where: { $0.index == d.fromBeat }) {
            start = max(0, min(b.time - 6, total - 20))
        }
        let end = start + 20
        let inWin = beats.filter { $0.time >= start && $0.time <= end }
        let lo = inWin.first?.index ?? 0, hi = inWin.last?.index ?? 1
        return (start, lo...max(hi, lo + 1))
    }

    func makeVideo() async {
        guard let audio = audioURL else { return }
        videoProgress = 0
        let w = window()
        let data = CardData.make(piece: piece, primary: primary, other: comparison, deviations: deviations, window: w.beats)
        let size = CGSize(width: 360, height: 640)
        guard let img = CardRenderer.image(data, size: size)?.cgImage else { videoProgress = nil; return }
        let scale = CGFloat(img.width) / size.width
        let rect = ShareCardView(data: data, size: size).plotRect
        let mapper = PlotMapper(rect: CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale),
                                xRange: data.xRange, yRange: data.yRange)
        let pts = Dictionary(uniqueKeysWithValues: data.primary.map { (Int($0.x), $0.y) })
        let bt = primary.curve.beats.map { (beat: Double($0.index), time: $0.time) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(safeName + ".mp4")
        let total = primary.curve.beats.last?.time ?? 20
        let job = VideoExporter.Job(background: img, mapper: mapper, beatTimes: bt, values: pts, start: w.start,
                                    duration: min(20, max(3, total - w.start)), audioURL: audio, outputURL: out)
        do {
            let url = try await VideoExporter.export(job) { p in Task { @MainActor in videoProgress = p } }
            videoURL = url
            videoProgress = nil
        } catch {
            videoProgress = nil
            errorMessage = error.localizedDescription
        }
    }
}
