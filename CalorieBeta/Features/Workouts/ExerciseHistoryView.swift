import MyFitPlateCore
import SwiftUI
import AVKit
import UniformTypeIdentifiers

struct ExerciseHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    let exercise: RoutineExercise
    let routineID: String?
    @State private var scope = 0
    @State private var section = 0
#if DEBUG && targetEnvironment(simulator)
    @State private var sheetToken = UUID()

    private var observedSection: Binding<Int> {
        let original = $section
        let trace = ContactTrialTrace.shared
        guard trace.history else { return original }
        return Binding(get: { original.wrappedValue }, set: { value, transaction in
            trace.emit("write before=\(original.wrappedValue) requested=\(value) \(trace.native())")
            original.transaction(transaction).wrappedValue = value
            trace.emit("read=\(original.wrappedValue) \(trace.native())")
        })
    }
#else
    private var observedSection: Binding<Int> { $section }
#endif
    @State private var media: WorkoutInstructionMedia?
    @State private var mediaURL: URL?
    @State private var builtinMedia: WorkoutBuiltinInstructionMedia?
    @State private var builtinURL: URL?
    @State private var importing = false
    @State private var attribution = ""
    @State private var caption = ""
    @State private var permission = WorkoutInstructionMedia.Permission.ownerRecording
    @State private var permissionNotes = ""
    @State private var confirmsPermission = false
    @State private var mediaError: String?
    private let ownerID = DIContainer.shared.authService.currentUserID
    @StateObject private var viewModel: ExerciseHistoryViewModel

    init(exercise: RoutineExercise, routineID: String? = nil) {
        self.routineID = routineID
        self.exercise = exercise
        _viewModel = StateObject(wrappedValue: ExerciseHistoryViewModel(exercise: exercise))
    }

    init(exerciseName: String) { self.init(exercise: RoutineExercise(name: exerciseName)) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Exercise information", selection: observedSection) {
                        Text("History").tag(0)
                        Text("Technique").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("exercise_information_section")
                }
                if section == 1 {
                let guide = WorkoutTechniqueCatalog.guide(for: exercise)
                if let howTo = WorkoutTechniqueCatalog.briefCue(for: exercise) {
                    Section(guide == nil ? "How to perform" : "Quick cue") {
                        Text(howTo).appTextRole(.body).fontWeight(.semibold)
                            .accessibilityIdentifier("exercise_technique_cue")
#if DEBUG && targetEnvironment(simulator)
                            .onAppear {
                                if ContactTrialTrace.shared.history { ContactTrialTrace.shared.emit("cueAppeared") }
                            }
#endif
                        if let guide {
                            if guide.canonicalName != exercise.name {
                                Text(guide.canonicalName).appTextRole(.caption).foregroundStyle(.secondary)
                            }
                            Text(guide.variation).appTextRole(.secondary).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Section("Your technique") {
                        Text("Technique guidance isn't available for this exact variation. You can keep your own demonstration below.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let guide {
                    Section("Set up") {
                        TechniqueSteps(steps: guide.setup, identifier: "exercise_technique_setup")
                    }
                    Section("Perform the rep") {
                        TechniqueSteps(steps: guide.execution, identifier: "exercise_technique_execution")
                    }
                    Section {
                        DisclosureGroup {
                            ForEach(guide.corrections, id: \.self) { Text($0).foregroundStyle(.secondary) }
                        } label: {
                            Text("Common corrections").accessibilityIdentifier("exercise_technique_corrections")
                        }
                        Link(destination: guide.reference.url) {
                            HStack {
                                Text(guide.reference.title).appTextRole(.secondary)
                                Spacer(minLength: AppSpacing.compact)
                                Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                            }.frame(minHeight: 44)
                        }
                        .accessibilityLabel("Technique reference, \(guide.reference.title)")
                        .accessibilityHint("Opens the online reference.")
                        .accessibilityIdentifier("exercise_technique_reference")
                    } footer: {
                        Text("The technique cues and corrections are available offline.")
                    }
                }
                if let media, let mediaURL {
                    Section("Offline demonstration") {
                        VideoPlayer(player: AVPlayer(url: mediaURL)).frame(height: 240)
                            .accessibilityLabel("Account-owned demonstration for \(exercise.name). Caption transcript follows.")
                        Text(media.captionTranscript).textSelection(.enabled)
                        Text("\(media.attribution) · \(media.permission.title) · imported \(media.importedAt.formatted(date: .abbreviated, time: .omitted))")
                            .appTextRole(.caption).foregroundStyle(.secondary)
                    }
                }
                if mediaURL == nil, let builtinMedia, let builtinURL {
                    Section("Catalog demonstration · offline") {
                        CaptionedInstructionPlayer(url: builtinURL, assetID: builtinMedia.id)
                            .accessibilityLabel("\(exercise.name) demonstration. Caption transcript follows.")
                        Text(builtinMedia.captionTranscript).textSelection(.enabled)
                        Text("\(builtinMedia.author) · \(builtinMedia.licenseName) · asset v\(builtinMedia.version)")
                            .appTextRole(.caption).foregroundStyle(.secondary)
                        Link("Original source & creator", destination: builtinMedia.sourceURL).frame(minHeight: 44)
                        Link("License terms", destination: builtinMedia.licenseURL).frame(minHeight: 44)
                        Text("An instructional reference for this exact catalog variant. Use a suitable range and review your setup; it is not a record of your performance.")
                            .appTextRole(.caption).foregroundStyle(.secondary)
                    }.accessibilityIdentifier("exercise_catalog_demonstration")
                }
                Section {
                    DisclosureGroup(media == nil ? "Add your demonstration" : "Replace demonstration") {
                    Text("Import your own or licensed video (up to 30 MB). Stored videos play offline; any available text cues stay readable without a video.")
                        .appTextRole(.caption).foregroundStyle(.secondary)
                    TextField("Creator / attribution", text: $attribution)
                    Picker("Permission", selection: $permission) { ForEach(WorkoutInstructionMedia.Permission.allCases) { Text($0.title).tag($0) } }
                    TextField("License or permission note", text: $permissionNotes, axis: .vertical)
                    TextField("Caption / transcript shown below video", text: $caption, axis: .vertical).lineLimit(3...8)
                    Toggle("I have permission to store and view this recording", isOn: $confirmsPermission)
                    Button("Choose offline video") { importing = true }.frame(minHeight: 44)
                        .disabled(!confirmsPermission || attribution.trimmed.isEmpty || caption.trimmed.isEmpty)
                    }
                    if let mediaError { Text(mediaError).foregroundStyle(AppPalette.caution) }
                }
                } else {
                Section("Comparison setup") {
                    Text(WorkoutSetMath.contextLabel(exercise)).foregroundStyle(.secondary)
                    Picker("History scope", selection: $scope) {
                        Text("All compatible & reference").tag(0)
                        Text("Compatible setups only").tag(1)
                        if routineID != nil { Text("Same plan day").tag(2) }
                    }.accessibilityIdentifier("exercise_history_scope")
                }
                if viewModel.isLoading { ProgressView("Loading history") }
                if let error = viewModel.loadError {
                    Section { Text(error); Button("Retry", action: viewModel.fetchHistory) }
                }
                if !viewModel.isLoading && viewModel.history.isEmpty && viewModel.loadError == nil {
                    Text("No saved sets for this movement yet.").foregroundStyle(.secondary)
                }
                ForEach(viewModel.history.filter { scope == 0 || (scope == 1 ? $0.compatible : $0.routineID == routineID && $0.compatible) }) { session in
                    Section {
                        Text(WorkoutSetMath.contextLabel(session.exercise)).font(.caption).foregroundStyle(.secondary)
                        if !session.compatible { Text("Different or unknown setup · shown for reference").font(.caption).foregroundStyle(.secondary) }
                        ForEach(Array(session.sets.enumerated()), id: \.element.id) { index, set in
                            let unit = session.exercise.loadEquipment?.unit ?? .lb
                            HStack {
                                Text("Set \(index + 1) · \(set.resolvedSetType.rawValue)")
                                Spacer()
                                switch session.exercise.type {
                                case .strength:
                                    Text("\(unit.displayWeight(set.weight).formatted(.number.precision(.fractionLength(0...2)))) \(unit.rawValue) × \(set.reps) reps")
                                case .cardio:
                                    Text("\((set.distance ?? 0).formatted(.number.precision(.fractionLength(0...2)))) mi · \(set.durationInSeconds ?? 0) sec")
                                case .flexibility:
                                    Text("\(set.durationInSeconds ?? 0) sec")
                                }
                            }
                        }
                    } header: { Text("\(session.date.formatted(date: .abbreviated, time: .omitted)) · \(session.compatible ? "Compatible" : "Reference")") }
                }
                }
            }
            .appFormStyle()
            .buttonStyle(AppListButtonStyle())
            .navigationTitle(exercise.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("exercise_information_done")
                }
            }
            .onAppear(perform: loadMedia)
#if DEBUG && targetEnvironment(simulator)
            .onAppear {
                let trace = ContactTrialTrace.shared
                guard trace.history else { return }
                trace.identity(sheetToken)
                trace.emit("appeared index=\(section)")
                trace.observe()
            }
            .onChange(of: section) { _, index in
                guard ContactTrialTrace.shared.history else { return }
                ContactTrialTrace.shared.identity(sheetToken)
                ContactTrialTrace.shared.emit("stored index=\(index)")
            }
            .onDisappear {
                if ContactTrialTrace.shared.history { ContactTrialTrace.shared.emit("disappeared index=\(section)") }
            }
#endif
            .fileImporter(isPresented: $importing, allowedContentTypes: [.movie]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard let ownerID else { throw WorkoutBlockError.accountChanged }
                    let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                    guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                          let size = attributes.fileSize, (1...30_000_000).contains(size) else { throw WorkoutBlockError.invalid }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    media = try WorkoutInstructionMediaStore().importVideo(data, extension: url.pathExtension, exercise: exercise,
                        userID: ownerID, attribution: attribution, permission: permission, permissionNotes: permissionNotes, captionTranscript: caption)
                    loadMedia()
                } catch { mediaError = "The video could not be imported. Your existing guidance is kept. \(error.localizedDescription)" }
            }
        }
    }
    private func loadMedia() {
        if let manifest = Bundle.main.url(forResource: "WorkoutInstructionManifest", withExtension: "json"),
           let data = try? Data(contentsOf: manifest), let catalog = try? WorkoutBuiltinInstructionCatalog.decode(data),
           let item = catalog.media(for: exercise),
           let url = Bundle.main.url(forResource: item.resourceName, withExtension: item.fileExtension) {
            builtinMedia = item; builtinURL = url
        } else { builtinMedia = nil; builtinURL = nil }
        do {
            guard let ownerID else { return }
            media = try WorkoutInstructionMediaStore().media(for: exercise, userID: ownerID)
            if let media { mediaURL = try WorkoutInstructionMediaStore().fileURL(media, userID: ownerID) }
            mediaError = nil
        } catch { mediaError = "The stored video is unavailable. Text guidance and saved history remain usable."; mediaURL = nil }
    }
}

private struct TechniqueSteps: View {
    let steps: [String]
    let identifier: String

    var body: some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .top, spacing: 12) {
                Text("\(index + 1)").appTextRole(.secondary).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 16)
                Text(step).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(identifier)_\(index + 1)")
        }
    }
}

@MainActor
final class ExerciseHistoryViewModel: ObservableObject {
    struct ExerciseHistorySession: Identifiable {
        let id: String
        let date: Date
        let routineID: String
        let sets: [CompletedSet]
        let exercise: RoutineExercise
        let compatible: Bool
    }
    @Published var history: [ExerciseHistorySession] = []
    @Published var isLoading = false
    @Published var loadError: String?
    private let exercise: RoutineExercise
    private var generation = UUID()
    private var loadedOwner: String?
    private let currentUserID: @MainActor () -> String?
    private let fetchCompleteHistory: @MainActor (String) async throws -> [WorkoutSessionLog]

    init(exercise: RoutineExercise, automaticallyLoads: Bool = true,
         currentUserID: @escaping @MainActor () -> String? = { DIContainer.shared.authService.currentUserID },
         fetchCompleteHistory: @escaping @MainActor (String) async throws -> [WorkoutSessionLog] = {
             try await DIContainer.shared.workoutRepository.fetchCompleteWorkoutHistory(userID: $0)
         }) {
        self.exercise = exercise; self.currentUserID = currentUserID
        self.fetchCompleteHistory = fetchCompleteHistory
        if automaticallyLoads { fetchHistory() }
    }

    func fetchHistory() { Task { await load() } }

    func load() async {
        guard let owner = currentUserID() else {
            generation = UUID(); loadedOwner = nil; history = []; isLoading = false; loadError = nil; return
        }
        if loadedOwner != owner { history = []; loadedOwner = owner }
        isLoading = true; loadError = nil
        let request = UUID(); generation = request
        defer { if generation == request { isLoading = false } }
        do {
            // Legacy names use the same confirmed, complete history contract as catalog identities.
            let logs = try await fetchCompleteHistory(owner)
            guard generation == request else { return }
            guard currentUserID() == owner else { history = []; loadedOwner = nil; return }
            history = WorkoutSetMath.uniqueSessions(logs).flatMap { log in
                log.completedExercises.enumerated().compactMap { index, completed -> ExerciseHistorySession? in
                    guard WorkoutMovementCatalog.matches(exercise, completed.exercise) || WorkoutSetMath.normalizedName(completed.exerciseName) == WorkoutSetMath.normalizedName(exercise.name) else { return nil }
                    return ExerciseHistorySession(id: "\(log.id ?? String(log.date.timeIntervalSince1970)))-\(index)", date: log.date, routineID: log.routineID,
                        sets: completed.sets, exercise: completed.exercise,
                        compatible: WorkoutMovementCatalog.matches(exercise, completed.exercise) && StrengthEquipment.historyCompatible(current: exercise.loadEquipment, previous: completed.exercise.loadEquipment))
                }
            }
        } catch {
            guard generation == request else { return }
            guard currentUserID() == owner else { history = []; loadedOwner = nil; return }
            loadError = "Complete history could not refresh. Previously confirmed sets are kept; cached or partial data is not treated as complete."
        }
    }

}

/// Playback descriptions are separate, versioned local content; original videos remain unmodified.
private struct InstructionCaption: Decodable {
    let start: Double
    let end: Double
    let text: String
}
private struct InstructionCaptionCatalog: Decodable {
    let version: Int
    let clips: [String: [InstructionCaption]]
}
private struct CaptionedInstructionPlayer: View {
    @State private var player: AVPlayer
    @State private var showsCaptions = true
    private let cues: [InstructionCaption]
    init(url: URL, assetID: String) {
        _player = State(initialValue: AVPlayer(url: url))
        if let url = Bundle.main.url(forResource: "WorkoutInstructionCaptions", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let catalog = try? JSONDecoder().decode(InstructionCaptionCatalog.self, from: data), catalog.version == 1 {
            cues = (catalog.clips[assetID] ?? []).filter { $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start && !$0.text.isEmpty }
        } else { cues = [] }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VideoPlayer(player: player).frame(height: 240).accessibilityIdentifier("exercise_demo_player")
            if !cues.isEmpty {
                Toggle("Movement captions", isOn: $showsCaptions).appTextRole(.caption)
                    .accessibilityIdentifier("exercise_demo_captions_toggle")
                if showsCaptions {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        let seconds = player.currentTime().seconds
                        Text(cues.first { seconds >= $0.start && seconds < $0.end }?.text ?? "Play the clip to follow the movement. Full description below.")
                            .appTextRole(.secondary).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilityIdentifier("exercise_demo_current_caption")
                    }
                }
                Text("Descriptions follow the visible movement. Full description and source credit remain below.")
                    .appTextRole(.caption).foregroundStyle(.secondary)
            }
        }.onDisappear { player.pause() }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Local synthetic fixture only. No recognition, real accounts, field contents or global event hooks.
@MainActor
final class ContactTrialTrace: NSObject {
    static let shared = ContactTrialTrace()
    private let trial: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard ["-ui-testing", "-screenshot-mode", "workout-player", "-ui-testing-reset-workout-draft",
               "-ui-testing-reset-equipment"].allSatisfy(args.contains) else { return nil }
        guard let i = args.firstIndex(of: "-screenshot-screen"), args.indices.contains(i + 1),
              args[i + 1] == "workout-player", args.contains("-pr11-geometry-26") != args.contains("-pr11-commands-26") else { return nil }
        if args.contains("-pr11-geometry-26"), args.contains("-ui-testing-reset-editor-drafts") { return "T" }
        if args.contains("-pr11-commands-26"), args.contains("UICTContentSizeCategoryAccessibilityXXXL") { return "K" }
        return nil
    }()
    var history: Bool { trial == "T" }
    var keyboard: Bool { trial == "K" }
    static func field(_ field: StrengthSetInput.Field?) -> String {
        switch field {
        case .weight: return "load"
        case .reps: return "reps"
        case nil: return "none"
        }
    }
    static func command(_ name: String, _ captured: StrengthSetInput, _ current: StrengthSetInput?) {
        guard shared.keyboard else { return }
        shared.emit("\(name) captured=\(field(captured.field)) live=\(field(current?.field)) sameSet=\(captured.setID == current?.setID)")
    }
    func native() -> String {
        guard let control = picker, control.window != nil else { return "noLivePicker" }
        return "native=\(control.selectedSegmentIndex) tracking=\(control.isTracking) inside=\(control.isTouchInside)"
    }
    private var token: UUID?
    func identity(_ candidate: UUID) {
        if token != candidate {
            emit(token == nil ? "initial state" : "state replaced")
            token = candidate
        }
    }
    private func scroll(_ control: UISegmentedControl) -> String {
        var ancestor = control.superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                return "offset=\(scroll.contentOffset.y) tracking=\(scroll.isTracking) drag=\(scroll.isDragging) decel=\(scroll.isDecelerating)"
            }
            ancestor = current.superview
        }
        return "noScroll"
    }
    private let session = UUID().uuidString
    private var rows: [String] = []
    private weak var picker: UISegmentedControl?
    private let observer = PassiveContact(target: nil, action: nil)

    func emit(_ event: String) {
        guard let trial, rows.count < 220 else { return }
        let time = ProcessInfo.processInfo.systemUptime
        rows.append("\(time) wall=\(Date().timeIntervalSince1970) \(event)")
        let count = rows.count
        Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard self.rows.count == count else { return }
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("pr11-contact26-\(trial)-\(session)-\(count).json")
            if let bytes = try? JSONEncoder().encode(self.rows) {
                try? bytes.write(to: path, options: .withoutOverwriting)
            }
        }
    }

    private let labels = NSMapTable<AnyObject, NSNumber>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private var sequence = 0
    private func tag(_ value: AnyObject?) -> String {
        guard let value else { return "-" }
        if let existing = labels.object(forKey: value) { return existing.stringValue }
        sequence += 1
        labels.setObject(NSNumber(value: sequence), forKey: value)
        return String(sequence)
    }

    private weak var fieldView: UITextField?
    private var listening = false
    private var keyboardFrame: CGRect?
    private var reportedVisible = false
    func listen() {
        guard keyboard, !listening else { return }
        listening = true
        for name in [UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification,
                     UIResponder.keyboardDidShowNotification, UIResponder.keyboardDidHideNotification,
                     UIResponder.keyboardDidChangeFrameNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(notified(_:)), name: name, object: nil)
        }
        emit("listening viewerEnabled=\(UILargeContentViewerInteraction.isEnabled)")
    }
    @objc private func notified(_ note: Notification) {
        if let field = note.object as? UITextField {
            let entering = note.name == UITextField.textDidBeginEditingNotification
            if entering { fieldView = field }
            emit("editing enter=\(entering) field=\(tag(field)) key=\(field.keyboardType.rawValue) first=\(field.isFirstResponder)")
            if !entering && fieldView === field { fieldView = nil }
        } else {
            keyboardFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            if note.name == UIResponder.keyboardDidShowNotification { reportedVisible = true }
            if note.name == UIResponder.keyboardDidHideNotification { reportedVisible = false }
            emit("keyboard event=\(note.name.rawValue) \(responder())")
        }
    }
    func responder() -> String {
        "responder=\(tag(fieldView)) first=\(fieldView?.isFirstResponder == true) key=\(fieldView?.keyboardType.rawValue ?? -1) shown=\(reportedVisible) keyboardFrame=\(String(describing: keyboardFrame))"
    }

    private weak var marker: ContactAnchor?
    private var lastHost = ""
    private let viewers = NSHashTable<UIGestureRecognizer>.weakObjects()
    private func hierarchy(_ start: UIView?) -> String {
        var view = start
        var result = [String]()
        while let item = view, result.count < 32 {
            result.append("\(type(of: item))#\(tag(item))")
            view = item.superview
        }
        return result.joined(separator: "/")
    }
    private func watchViewer(_ start: UIView?) {
        var view = start
        while let item = view {
            for interaction in item.interactions.compactMap({ $0 as? UILargeContentViewerInteraction }) {
                let gesture = interaction.gestureRecognizerForExclusionRelationship
                if !viewers.contains(gesture) {
                    viewers.add(gesture)
                    gesture.addTarget(self, action: #selector(viewerSignal(_:)))
                    emit("viewerObserver view=\(tag(item)) gesture=\(tag(gesture))")
                }
            }
            view = item.superview
        }
    }
    @objc private func viewerSignal(_ gesture: UIGestureRecognizer) {
        emit("viewerSignal gesture=\(tag(gesture)) state=\(gesture.state.rawValue)")
    }
    func accessory(_ anchor: ContactAnchor) {
        guard keyboard else { return }
        guard let window = anchor.window else {
            if marker === anchor {
                marker = nil
                lastHost = ""
                emit("accessoryDetached")
            }
            return
        }
        marker = anchor
        install(window)
        let host = "window=\(tag(window)) rect=\(anchor.convert(anchor.bounds, to: window)) ready=\(observer.view === window) host=\(hierarchy(anchor))"
        if lastHost != host {
            lastHost = host
            emit("accessory \(host)")
            watchViewer(anchor)
        }
    }

    private func install(_ window: UIWindow) {
        guard observer.view !== window else { return }
        observer.view?.removeGestureRecognizer(observer)
        observer.cancelsTouchesInView = false
        observer.delaysTouchesBegan = false
        observer.delaysTouchesEnded = false
        window.addGestureRecognizer(observer)
        emit("probeReady window=\(tag(window)) attached=\(observer.view === window) key=\(window.isKeyWindow)")
    }
    func observe() {
        guard history else { return }
        Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows where window.isKeyWindow {
                    self.install(window)
                    if let control = self.findPicker(window) { self.attach(control) } else { self.emit("lookupMiss") }
                }
            }
        }
    }
    private func controlState(_ control: UISegmentedControl, _ window: UIWindow) -> String {
        "picker=\(tag(control)) frame=\(control.convert(control.bounds, to: window)) \(native()) \(scroll(control))"
    }
    func contact(_ phase: String, touch: UITouch) -> Bool {
        guard let window = touch.window, window === observer.view else { return false }
        let point = touch.location(in: window)
        let stamp = touch.timestamp
        let callback = ProcessInfo.processInfo.systemUptime
        var details: String
        if history {
            guard let control = picker?.window === window ? picker : findPicker(window) else {
                emit("noPickerAtTouch")
                return false
            }
            let frame = control.convert(control.bounds, to: window)
            if phase == "down", !frame.insetBy(dx: -8, dy: -12).contains(point) { return false }
            attach(control)
            details = "routed=\(touch.view?.isDescendant(of: control) == true) \(controlState(control, window))"
            if phase == "down" {
                Task { @MainActor [weak control, weak window] in
                    do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                    guard let control, let window else { return self.emit("pickerReleased") }
                    let same = control.window === window && self.findPicker(window) === control
                    self.emit("settled sameControl=\(same) \(self.controlState(control, window))")
                }
            }
        } else {
            guard keyboard, let marker, marker.window === window else { return false }
            let frame = marker.convert(marker.bounds, to: window)
            if phase == "down", !frame.insetBy(dx: -4, dy: -4).contains(point) { return false }
            if phase == "down" { watchViewer(touch.view) }
            details = "bar=\(frame) matchedWindow=\(marker.window === window) \(responder())"
        }
        let screen = window.convert(point, to: window.screen.coordinateSpace)
        let gestures = (touch.gestureRecognizers ?? []).prefix(32).map {
            "\(type(of: $0))#\(tag($0))=\($0.state.rawValue)\(viewers.contains($0) ? "-viewer" : "")"
        }.joined(separator: ",")
        emit("contact \(phase) touch=\(tag(touch)) stamp=\(stamp) callback=\(callback) window=\(tag(window)) point=\(point) screen=\(screen) \(details) recipient=\(hierarchy(touch.view)) gestures=\(gestures)")
        return true
    }

    private func findPicker(_ view: UIView) -> UISegmentedControl? {
        if let control = view as? UISegmentedControl, control.numberOfSegments == 2,
           control.titleForSegment(at: 1) == "Technique" || control.accessibilityIdentifier == "exercise_information_section" {
            return control
        }
        for child in view.subviews {
            if let control = findPicker(child) { return control }
        }
        return nil
    }

    private func attach(_ control: UISegmentedControl) {
        guard picker !== control else { return }
        picker?.removeTarget(self, action: nil, for: .allEvents)
        picker = control
        control.addTarget(self, action: #selector(down(_:)), for: .touchDown)
        control.addTarget(self, action: #selector(changed(_:)), for: .valueChanged)
        control.addTarget(self, action: #selector(up(_:)), for: .touchUpInside)
        control.addTarget(self, action: #selector(cancelled(_:)), for: .touchCancel)
        emit("attached picker=\(tag(control)) index=\(control.selectedSegmentIndex) nativeTracking=\(control.isTracking)")
    }

    @objc private func down(_ control: UISegmentedControl) { emit("touchDown \(scroll(control)) index=\(control.selectedSegmentIndex) nativeTracking=\(control.isTracking)") }
    @objc private func changed(_ control: UISegmentedControl) { emit("valueChanged index=\(control.selectedSegmentIndex) nativeTracking=\(control.isTracking)") }
    @objc private func up(_ control: UISegmentedControl) { emit("touchUpInside index=\(control.selectedSegmentIndex) nativeTracking=\(control.isTracking)") }
    @objc private func cancelled(_ control: UISegmentedControl) { emit("cancel index=\(control.selectedSegmentIndex) nativeTracking=\(control.isTracking)") }

}

/// Never recognize or arbitrate. Only track one synthetic toolbar or picker touch.
private final class PassiveContact: UIGestureRecognizer {
    private weak var tracked: UITouch?
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first, ContactTrialTrace.shared.contact("down", touch: touch) else {
            state = .failed
            return
        }
        tracked = touch
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked, touches.contains(tracked) { _ = ContactTrialTrace.shared.contact("up", touch: tracked) }
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked, touches.contains(tracked) { _ = ContactTrialTrace.shared.contact("cancel", touch: tracked) }
        state = .failed
    }
    override func reset() {
        super.reset()
        tracked = nil
    }
}

final class ContactAnchor: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        ContactTrialTrace.shared.accessory(self)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        ContactTrialTrace.shared.accessory(self)
    }
}
struct AccessoryMarker: UIViewRepresentable {
    func makeUIView(context: Context) -> ContactAnchor {
        let anchor = ContactAnchor()
        anchor.isUserInteractionEnabled = false
        anchor.accessibilityElementsHidden = true
        return anchor
    }
    func updateUIView(_ uiView: ContactAnchor, context: Context) {}
}
#endif
