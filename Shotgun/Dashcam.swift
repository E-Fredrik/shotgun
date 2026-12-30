@preconcurrency import AVFoundation
import AVKit
import SwiftUI

/// Which camera looks at the road.
nonisolated enum Lens: String, Codable, CaseIterable, Identifiable {
    case normal, wide, tele, cabin
    var id: Self { self }
    var name: String {
        switch self { case .normal: "Normal"; case .wide: "Wide angle"; case .tele: "Zoom"; case .cabin: "Cabin" }
    }
    var device: AVCaptureDevice? {
        switch self {
        case .normal: .default(.builtInWideAngleCamera, for: .video, position: .back)
        case .wide: .default(.builtInUltraWideCamera, for: .video, position: .back)
        case .tele: .default(.builtInTelephotoCamera, for: .video, position: .back)
        case .cabin: .default(.builtInWideAngleCamera, for: .video, position: .front)
        }
    }
    /// Those this iPhone has.
    static let here = allCases.filter { $0.device != nil }
}

/// One video file. Its name says everything, so it stays readable after it was sent somewhere: "2026-12-30 19.03.12 Hard braking 62 kmh.mov".
nonisolated struct Clip: Identifiable, Equatable {
    var url: URL
    var start: Date
    var why: String
    var bytes: Int
    var id: URL { url }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: date)
    }
    init?(_ url: URL, bytes: Int = 0) {
        let name = url.deletingPathExtension().lastPathComponent, f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        guard url.pathExtension == "mov", let date = f.date(from: String(name.prefix(19))) else { return nil }
        self.url = url; start = date; why = String(name.dropFirst(20)); self.bytes = bytes
    }

    /// A moment worth keeping needs what led to it and what came of it.
    struct Moment: Equatable { var at: Date; var why: String }
    static func holds(_ moment: Moment, start: Date, end: Date) -> Bool { start <= moment.at.addingTimeInterval(30) && end >= moment.at.addingTimeInterval(-90) }
    /// Which files of the loop have to go, the oldest first.
    static func surplus(_ all: [Clip], keep: Int) -> [Clip] { Array(all.sorted { $0.start > $1.start }.dropFirst(max(1, keep))) }
}

/// The camera itself. Everything happens on its own queue. No microphone: that would turn the music down and switch the car's Bluetooth to call sound.
nonisolated final class CameraEngine: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "dashcam", qos: .utility)
    private let folder: URL
    /// A finished file, or why there is none.
    private let finished: @Sendable (URL, Date) -> Void
    private let failed: @Sendable (String) -> Void
    private var wanted = false, previewing = false, lens = Lens.normal, small = false
    private var ready: (lens: Lens, small: Bool)?
    private var turn: AVCaptureDevice.RotationCoordinator?
    private var began = Date.now, misses = 0

    init(folder: URL, finished: @escaping @Sendable (URL, Date) -> Void, failed: @escaping @Sendable (String) -> Void) {
        self.folder = folder; self.finished = finished; self.failed = failed
        super.init()
        session.automaticallyConfiguresApplicationAudioSession = false
        let centre = NotificationCenter.default
        // iOS takes the camera away behind other apps and gives it back.
        centre.addObserver(self, selector: #selector(back), name: AVCaptureSession.interruptionEndedNotification, object: session)
        centre.addObserver(self, selector: #selector(back), name: AVCaptureSession.runtimeErrorNotification, object: session)
    }

    func record(_ on: Bool, lens: Lens, small: Bool) {
        queue.async { [self] in
            self.lens = lens; self.small = small; wanted = on; misses = 0
            let other = ready.map { $0.lens != lens || $0.small != small } ?? true
            // The end of the running file starts the next one, with the new camera.
            if output.isRecording { if !on || other { output.stopRecording() } } else { apply() }
        }
    }
    /// Shows the picture on the Dashcam page, also without recording.
    func preview(_ on: Bool, lens: Lens) {
        queue.async { [self] in previewing = on; self.lens = lens; if !output.isRecording { apply() } else if ready?.lens != lens { output.stopRecording() } }
    }
    /// Closes the running file now, so a moment is on the disk at once.
    func cut() { queue.async { [self] in if output.isRecording { output.stopRecording() } } }

    @objc private func back() { queue.async { [self] in if !output.isRecording { apply() } } }

    private func apply() {
        guard wanted || previewing else { if session.isRunning { session.stopRunning() }; return }
        if ready?.lens != lens || ready?.small != small { guard setUp() else { wanted = false; failed("This camera could not be started"); return } }
        if !session.isRunning { session.startRunning() }
        // Behind another app it does not run. iOS tells when it is back.
        if wanted, session.isRunning, !session.isInterrupted { begin() }
    }

    private func setUp() -> Bool {
        guard let device = lens.device ?? Lens.normal.device, let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.sessionPreset = .high
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        if !session.outputs.contains(output) { guard session.canAddOutput(output) else { return false }; session.addOutput(output) }
        let size: AVCaptureSession.Preset = small ? .hd1280x720 : .hd1920x1080
        if session.canSetSessionPreset(size) { session.sessionPreset = size }
        if let line = output.connection(with: .video) {
            if output.availableVideoCodecTypes.contains(.hevc) { output.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: line) }
            // Smoothing the picture costs battery and cuts its edges off.
            if line.isVideoStabilizationSupported { line.preferredVideoStabilizationMode = .off }
        }
        // A file is readable up to the last seconds even when the phone dies.
        output.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        output.maxRecordedDuration = CMTime(seconds: 60, preferredTimescale: 600)
        turn = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        ready = (lens, small)
        return true
    }

    private func begin() {
        guard !output.isRecording else { return }
        if let line = output.connection(with: .video), let angle = turn?.videoRotationAngleForHorizonLevelCapture, line.isVideoRotationAngleSupported(angle) { line.videoRotationAngle = angle }
        began = .now
        output.startRecording(to: folder.appending(path: Clip.stamp(began) + ".mov"), recordingDelegate: self)
    }

    func fileOutput(_ o: AVCaptureFileOutput, didFinishRecordingTo url: URL, from: [AVCaptureConnection], error: (any Error)?) {
        queue.async { [self] in
            // A full minute counts as an error for iOS, with a note that the file is good.
            let good = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
            let start = began
            if good { misses = 0; finished(url, start) }
            else {
                misses += 1
                // The part before a break is mostly still good.
                if Date.now.timeIntervalSince(start) > 6 { finished(url, start) } else { try? FileManager.default.removeItem(at: url) }
            }
            if misses >= 4 { wanted = false; failed("The camera stopped. Try again"); apply(); return }
            // Two files must not get the same name.
            queue.asyncAfter(deadline: .now() + (misses > 0 ? 2 : Date.now.timeIntervalSince(start) < 1.1 ? 1.1 : 0)) { [self] in if !output.isRecording { apply() } }
        }
    }
}

/// Records the road in a loop and keeps what mattered.
@MainActor @Observable final class Dashcam {
    private(set) var recording = false
    private(set) var trouble: String?
    private(set) var loop: [Clip] = []
    private(set) var saved: [Clip] = []
    /// Shows for a moment that something was kept.
    private(set) var justSaved = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private let loopFolder: URL
    @ObservationIgnored private let savedFolder: URL
    @ObservationIgnored private var engine: CameraEngine!
    @ObservationIgnored private var moments: [Clip.Moment] = []
    @ObservationIgnored private var byItself = false
    @ObservationIgnored private var movedAt = Date.distantPast
    /// Stopped by hand on this drive: it does not start again by itself before the next one.
    @ObservationIgnored private var declined = false
    @ObservationIgnored private var hot = false
    @ObservationIgnored private var small = false
    var session: AVCaptureSession { engine.session }

    init(settings: Settings, nav: NavModel) {
        self.settings = settings; self.nav = nav
        var root = URL.applicationSupportDirectory.appending(path: "Dashcam")
        loopFolder = root.appending(path: "Loop"); savedFolder = root.appending(path: "Saved")
        for f in [loopFolder, savedFolder] { try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        var plain = URLResourceValues(); plain.isExcludedFromBackup = true
        try? root.setResourceValues(plain)
        engine = CameraEngine(folder: loopFolder) { [weak self] url, start in Task { @MainActor in self?.done(url, start) } }
            failed: { [weak self] why in Task { @MainActor in self?.recording = false; self?.trouble = why } }
        list()
    }

    // MARK: Buttons

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { trouble = "Shotgun may not use the camera. Allow it in the iOS Settings"; return }
        guard free() > 1_500_000_000 else { trouble = "Less than 1.5 GB free. Make room first"; return }
        trouble = nil; hot = false; declined = false; recording = true
        engine.record(true, lens: settings.lens, small: small)
    }
    func stop() { recording = false; byItself = false; declined = true; engine.record(false, lens: settings.lens, small: small) }
    func use(_ lens: Lens) { settings.lens = lens; if recording { engine.record(true, lens: lens, small: small) } else { engine.preview(true, lens: lens) } }
    func preview(_ on: Bool) async {
        if on { guard await AVCaptureDevice.requestAccess(for: .video) else { trouble = "Shotgun may not use the camera. Allow it in the iOS Settings"; return } }
        engine.preview(on, lens: settings.lens)
    }

    /// Keeps the last minute and a half and the next half minute.
    func keep(_ why: String) {
        guard recording else { return }
        let speed = nav.speed.map { " \($0) kmh" } ?? ""
        moments = (moments + [.init(at: .now, why: why + speed)]).suffix(20)
        for clip in closed { sort(clip, end: ended(clip.url)) }
        list()
        justSaved = true
        Task { try? await Task.sleep(for: .seconds(3)); justSaved = false }
    }
    /// After a crash the phone may not last until the minute is full.
    func secure(_ why: String) { keep(why); if recording { engine.cut() } }
    func delete(_ clip: Clip) { try? FileManager.default.removeItem(at: clip.url); list() }

    // MARK: By itself

    /// Runs while the app is on screen.
    func watch() async {
        while !Task.isCancelled {
            let speed = nav.speed ?? 0
            if speed >= 8 { movedAt = .now }
            let still = Date.now.timeIntervalSince(movedAt)
            if still > 600 { declined = false }
            if settings.dashcamAlone, !recording, !declined, !hot, speed >= 15, AVCaptureDevice.authorizationStatus(for: .video) == .authorized { await start(); byItself = recording }
            // Three minutes is longer than a red light.
            if recording, byItself, still > 180 { stop(); declined = false }
            coolDown()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// The sun on the windscreen, the map and the camera together make a phone hot. A smaller picture first, then a break.
    private func coolDown() {
        let heat = ProcessInfo.processInfo.thermalState
        if recording {
            if heat == .critical { hot = true; recording = false; trouble = "The iPhone is too hot. Recording goes on when it has cooled down"; engine.record(false, lens: settings.lens, small: small) }
            else if (heat == .serious) != small, heat == .serious || heat == .nominal { small = heat == .serious; engine.record(true, lens: settings.lens, small: small) }
        } else if hot, heat == .nominal || heat == .fair { hot = false; let was = byItself; Task { await start(); byItself = was } }
    }

    // MARK: Files

    private func done(_ url: URL, _ start: Date) {
        if let clip = Clip(url) { sort(clip, end: .now) }
        for old in Clip.surplus(files(loopFolder), keep: settings.dashcamMinutes) { try? FileManager.default.removeItem(at: old.url) }
        if recording, free() < 1_000_000_000 {
            for old in Clip.surplus(files(loopFolder), keep: 3) { try? FileManager.default.removeItem(at: old.url) }
            if free() < 1_000_000_000 { stop(); trouble = "The iPhone is full, so recording stopped" }
        }
        list()
    }
    /// Moves a file out of the loop when it holds a moment worth keeping.
    private func sort(_ clip: Clip, end: Date) {
        guard let moment = moments.first(where: { Clip.holds($0, start: clip.start, end: end) }) else { return }
        try? FileManager.default.moveItem(at: clip.url, to: savedFolder.appending(path: "\(Clip.stamp(clip.start)) \(moment.why).mov"))
    }
    /// The newest one is still being written while it records.
    private var closed: [Clip] { Array(files(loopFolder).dropFirst(recording ? 1 : 0)) }
    private func ended(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
    private func files(_ folder: URL) -> [Clip] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .compactMap { Clip($0, bytes: (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }.sorted { $0.start > $1.start }
    }
    func list() { loop = closed; saved = files(savedFolder) }
    private func free() -> Int64 { (try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max }
}

// MARK: Views

/// On the map while it records: a tap keeps the last minutes.
struct DashcamButton: View {
    let size: CGFloat
    @Environment(Dashcam.self) private var cam
    var body: some View {
        if cam.recording {
            Button { cam.keep("Saved by hand") } label: {
                Image(systemName: cam.justSaved ? "checkmark" : "record.circle").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(cam.justSaved ? .green : .red)
                    .contentTransition(.symbolEffect(.replace)).frame(width: size, height: size).glass(size / 2, strong: true)
            }
            .buttonStyle(Press()).sensoryFeedback(.success, trigger: cam.justSaved) { _, now in now }
            .accessibilityLabel("Save the last minutes of the dashcam").accessibilityValue(cam.justSaved ? "Saved" : "Recording")
        }
    }
}

private struct CameraView: UIViewRepresentable {
    let session: AVCaptureSession
    let lens: Lens
    final class Screen: UIView {
        var turn: AVCaptureDevice.RotationCoordinator?
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var picture: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let angle = turn?.videoRotationAngleForHorizonLevelPreview, let line = picture.connection, line.isVideoRotationAngleSupported(angle) else { return }
            line.videoRotationAngle = angle
        }
    }
    func makeUIView(context: Context) -> Screen { let v = Screen(); v.picture.session = session; v.picture.videoGravity = .resizeAspect; return v }
    func updateUIView(_ v: Screen, context: Context) {
        v.turn = lens.device.map { AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: v.picture) }
        // The new camera takes a moment, and only then the picture can be turned.
        Task { for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(400)); v.setNeedsLayout() } }
    }
}

struct DashcamPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(Dashcam.self) private var cam
    @State private var playing: Clip?

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            List {
                Section {
                    CameraView(session: cam.session, lens: settings.lens).frame(height: 220).listRowInsets(EdgeInsets()).background(.black)
                        .overlay(alignment: .topLeading) { if cam.recording { Label("Recording", systemImage: "record.circle").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7).background(.red, in: .capsule).padding(10) } }
                        .accessibilityLabel("What the camera sees")
                    Picker("Camera", selection: Binding { settings.lens } set: { cam.use($0) }) { ForEach(Lens.here) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                    Button { if cam.recording { cam.stop() } else { Task { await cam.start() } } } label: {
                        Text(cam.recording ? "Stop recording" : "Record").font(.system(size: 19, weight: .bold)).foregroundStyle(cam.recording ? .red : .blue).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    if let why = cam.trouble { Text(why).font(.system(size: 17, weight: .semibold)) }
                } footer: { Text("Place the phone so the camera on its back sees the road. The camera you pick here is used from now on.") }
                Section {
                    Toggle("Record every drive", isOn: Binding { settings.dashcamAlone } set: { on in settings.dashcamAlone = on; if on { Task { _ = await AVCaptureDevice.requestAccess(for: .video) } } })
                    Picker("Keep the last", selection: $settings.dashcamMinutes) { ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) min").tag($0) } }
                } footer: { Text("Older video is recorded over. Hard braking, a swerve or a knock keeps the minutes around it, and so does a tap on the red button on the map. iOS allows the camera only while Shotgun is on the screen. There is no sound, so your music plays on. Recording warms the phone and uses more battery, so keep it on the charger.") }
                clips("Saved", cam.saved, empty: "Nothing saved yet.")
                clips("Last minutes", cam.loop, empty: "Nothing recorded yet.")
            }
            .navigationTitle("Dashcam").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(item: $playing) { ClipPage(clip: $0) }
        }
        .task { await cam.preview(true) }
        .onAppear { cam.list() }
        .onDisappear { Task { await cam.preview(false) } }
    }

    private func clips(_ title: String, _ all: [Clip], empty: String) -> some View {
        Section {
            if all.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(all) { clip in
                HStack(spacing: 12) {
                    Button { playing = clip } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill").font(.system(size: 30)).foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.why.isEmpty ? clip.start.formatted(date: .omitted, time: .shortened) : clip.why.replacingOccurrences(of: "kmh", with: "km/h")).font(.system(size: 17, weight: .semibold))
                                Text(clip.start.formatted(date: .abbreviated, time: .standard) + " · " + clip.bytes.formatted(.byteCount(style: .file))).font(.system(size: 14)).foregroundStyle(.secondary)
                            }
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 48).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    ShareLink(item: clip.url) { Image(systemName: "square.and.arrow.up").font(.system(size: 20)).frame(width: 48, height: 48) }.buttonStyle(.borderless).accessibilityLabel("Share this clip")
                }
                .swipeActions { Button("Delete", role: .destructive) { cam.delete(clip) } }
            }
        } header: { Text(all.isEmpty ? title : "\(title), \(all.reduce(0) { $0 + $1.bytes }.formatted(.byteCount(style: .file)))") }
    }
}

private struct ClipPage: View {
    let clip: Clip
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player).ignoresSafeArea()
            .overlay(alignment: .topTrailing) { RoundButton("Close", "xmark") { dismiss() }.padding(16) }
            .onAppear { let new = AVPlayer(url: clip.url); new.isMuted = true; player = new; new.play() }
            .onDisappear { player?.pause() }
    }
}
