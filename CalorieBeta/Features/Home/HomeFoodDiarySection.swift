import SwiftUI
import MyFitPlateCore

struct DiaryMealJump: Equatable {
    let id = UUID()
    var mealID: UUID?
}

struct DiaryFoodLoggingTarget: Identifiable {
    let id = UUID()
    let day: DiaryDayContext
    let meal: String?
}

struct HomeFoodDiaryGroupedContent: View {
    @EnvironmentObject var dailyLogService: DailyLogService
    var meals: [Meal]
    var jump: DiaryMealJump?
    let dayContext: DiaryDayContext?
    var selectedDate: Date
    var onDeleteFood: (String) -> Void
    var onAddFood: (String) -> Void
    var onTransferFood: (FoodItem, DiaryTransferMode) -> Void
    var onCopyMeal: (Meal) -> Void

    var body: some View {
        DiaryMealGroups(meals: meals, selectedDate: selectedDate, jump: jump, rowID: \.element.id) { meal in
            Menu {
                Button("Copy meal", systemImage: "doc.on.doc") { onCopyMeal(meal) }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            .accessibilityLabel("Options for \(meal.name)")
            .accessibilityIdentifier("diary_meal_options_\(meal.name)")
            Button { onAddFood(meal.name) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                .buttonStyle(.plain)
                .accessibilityLabel("Add food to \(meal.name)")
                .accessibilityIdentifier("diary_add_\(meal.name)")
        } foodRow: { meal, food in
            HStack(alignment: .top, spacing: 4) {
                SwipeableFoodItemView(
                    initialFoodItem: food, dailyLog: $dailyLogService.currentDailyLog,
                    onDelete: onDeleteFood, onLogUpdated: {}, date: selectedDate, mealName: meal.name, dayContext: dayContext
                )
                Menu {
                    Button("Duplicate serving", systemImage: "plus.square.on.square") { onTransferFood(food, .copy) }
                    Button("Copy to day or meal…", systemImage: "doc.on.doc") { onTransferFood(food, .copy) }
                    Button("Move to day or meal…", systemImage: "arrow.right") { onTransferFood(food, .move) }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel("Copy or move \(food.name)")
                .accessibilityIdentifier("diary_food_options_\(food.id)")
            }
        }
    }
}

private struct DiaryMealGroups<RowID: Hashable, Actions: View, FoodRow: View>: View {
    let meals: [Meal]
    let selectedDate: Date
    var jump: DiaryMealJump?
    let rowID: KeyPath<EnumeratedSequence<[FoodItem]>.Element, RowID>
    @ViewBuilder let actions: (Meal) -> Actions
    @ViewBuilder let foodRow: (Meal, FoodItem) -> FoodRow
    @State private var collapsedMeals: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.group) {
            ForEach(meals.filter { !$0.foodItems.isEmpty }) { meal in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        mealHeading(meal)
                        actions(meal)
                    }
                    if !collapsedMeals.contains(meal.id) {
                        VStack(spacing: 0) {
                            ForEach(Array(meal.foodItems.enumerated()), id: rowID) { index, food in
                                foodRow(meal, food)
                                if index < meal.foodItems.count - 1 { Divider() }
                            }
                        }
                    }
                }
                .id(meal.id)
            }
        }
        .onChange(of: jump) { _, request in
            if let mealID = request?.mealID { collapsedMeals.remove(mealID) }
        }
        .onChange(of: selectedDate) { _, _ in collapsedMeals.removeAll() }
    }

    private func mealHeading(_ meal: Meal) -> some View {
        let collapsed = collapsedMeals.contains(meal.id)
        let count = meal.foodItems.count
        let calories = meal.foodItems.reduce(0) { $0 + $1.calories }
        return Button {
            if !collapsedMeals.insert(meal.id).inserted { collapsedMeals.remove(meal.id) }
        } label: {
            HStack(spacing: AppSpacing.row) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .appTextRole(.caption).foregroundStyle(.secondary).frame(width: 14)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meal.name).appTextRole(.sectionTitle)
                    Text("\(count.formatted()) \(count == 1 ? "item" : "items") · \(calories.rounded().formatted()) cal")
                        .appTextRole(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityIdentifier("diary_toggle_\(meal.name)")
    }
}

struct HomeFoodDiarySection: View {
    @EnvironmentObject var dailyLogService: DailyLogService
    @Binding var foodLoggingTarget: DiaryFoodLoggingTarget?
    let onAddFood: (String?) -> Void
    let jump: DiaryMealJump?
    @State private var savingDayStatus = false
    @State private var dayStatusError: String?
    @State private var transferReview: TransferReview?
    @State private var pendingTransfer: DiaryTransferSession?
    @State private var showingTransferHistory = false
    @State private var transferMessage: String?
    private struct TransferReview: Identifiable { let id = UUID(); let session: DiaryTransferSession }

    var currentLogForDisplay: DailyLog?
    let dayContext: DiaryDayContext?
    var selectedDate: Date
    var isDailyLogSpotlightActive: Bool

    @Binding var showingAddExerciseView: Bool
    @Binding var selectedExerciseForDetail: LoggedExercise?
    @Binding var showingWorkoutDetail: Bool

    var onDeleteFood: (String) -> Void
    var onDeleteExercise: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Meals").appTextRole(.sectionTitle)
                    .accessibilityIdentifier("diary_meals_heading")
                Spacer()
                Menu {
                    Button("Copy this day", systemImage: "doc.on.doc") { beginTransfer(mode: .copy) }
                        .disabled(currentLogForDisplay?.meals.flatMap(\.foodItems).isEmpty != false)
                    Button("Select foods to copy", systemImage: "checklist") { beginTransfer(mode: .copy, selectAll: false) }
                        .disabled(currentLogForDisplay?.meals.flatMap(\.foodItems).isEmpty != false)
                    Button("Food changes", systemImage: "clock.arrow.circlepath") { showingTransferHistory = true }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel("Daily food options").accessibilityIdentifier("diary_day_options")
                Button {
                    onAddFood(nil)
                } label: {
                    Image(systemName: "plus.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Add food to this day")
                .accessibilityIdentifier("diary_add_food")
            }

            if let pendingTransfer, pendingTransfer.checkpoint != nil || pendingTransfer.isUnreadable {
                Button {
                    transferReview = TransferReview(session: pendingTransfer)
                } label: {
                    Label(pendingTransfer.receipt != nil ? "Finish saved food change" : "Resume food transfer", systemImage: "arrow.left.arrow.right")
                        .appTextRole(.secondary).frame(minHeight: 44)
                }.accessibilityIdentifier("diary_transfer_resume")
            }
            if let transferMessage { Text(transferMessage).appTextRole(.secondary).foregroundStyle(AppPalette.caution) }
            if let currentLogForDisplay {
                if currentLogForDisplay.meals.allSatisfy({ $0.foodItems.isEmpty }) {
                    EmptyDailyLogView(onAddFood: { onAddFood($0) })
                }
                HomeFoodDiaryGroupedContent(meals: currentLogForDisplay.meals, jump: jump, dayContext: dayContext, selectedDate: selectedDate,
                    onDeleteFood: onDeleteFood, onAddFood: onAddFood, onTransferFood: { food, mode in beginTransfer(mode: mode, foodIDs: [food.id]) },
                    onCopyMeal: { meal in beginTransfer(mode: .copy, foodIDs: meal.foodItems.map(\.id)) })

                let dedupedExercises = (currentLogForDisplay.exercises ?? []).dedupedAgainstHealthKit()
                if !dedupedExercises.isEmpty {
                    Divider().padding(.vertical, 8)
                    HomeActivityWidget(exercises: dedupedExercises, showingAddExerciseView: $showingAddExerciseView, selectedExerciseForDetail: $selectedExerciseForDetail, showingWorkoutDetail: $showingWorkoutDetail, onDeleteExercise: onDeleteExercise)
                }
            }
            if currentLogForDisplay == nil {
                Text("No entries loaded for this day.").appTextRole(.secondary).foregroundStyle(.secondary)
            }
            if Calendar.current.startOfDay(for: selectedDate) <= Calendar.current.startOfDay(for: Date()), let log = currentLogForDisplay {
                Divider()
                Menu {
                    ForEach(NutritionDayStatus.allCases, id: \.self) { status in
                        Button(status.title) { saveDayStatus(status) }
                    }
                } label: {
                    HStack {
                        Image(systemName: NutritionDayEvidence.status(of: log) == .complete ? "checkmark.circle" : "circle.dashed")
                        Text(savingDayStatus ? "Saving review…" : "Day: \(NutritionDayEvidence.status(of: log).title)")
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .appTextRole(.secondary)
                    .frame(minHeight: 44)
                }
                .disabled(savingDayStatus)
                .accessibilityIdentifier("nutrition_day_review")
                Text("Fully logged means everything you ate is included. Only those days inform coaching averages.")
                    .appTextRole(.caption).foregroundStyle(.secondary)
                if let dayStatusError { Text(dayStatusError).appTextRole(.caption).foregroundStyle(AppPalette.critical) }
            }
        }
        .frame(maxWidth: 520)
        .padding(.vertical, AppSpacing.compact)
        .featureSpotlight(isActive: isDailyLogSpotlightActive)
        .sheet(item: $foodLoggingTarget) { target in
            if let active = dailyLogService.activelyViewedDayContext,
               active.userID == target.day.userID, active.dayKey == target.day.dayKey,
               active.isOwned(by: DIContainer.shared.authService.currentUserID) {
                FoodSearchView(dailyLog: $dailyLogService.currentDailyLog, searchContext: "diary", selectedMeal: target.meal)
            } else {
                VStack(spacing: AppSpacing.row) {
                    Text("The selected diary has changed.").appTextRole(.control)
                    Button("Return to diary") { foodLoggingTarget = nil }
                }
            }
        }
        .sheet(item: $transferReview, onDismiss: loadPendingTransfer) { review in
            DiaryTransferReviewView(session: review.session)
        }
        .sheet(isPresented: $showingTransferHistory, onDismiss: loadPendingTransfer) {
            if let owner = DIContainer.shared.authService.currentUserID { DiaryTransferHistoryView(userID: owner) }
        }
        .task(id: dailyLogService.activelyViewedDayContext?.userID) { loadPendingTransfer() }
        .onReceive(NotificationCenter.default.publisher(for: DiaryTransferReviewView.didClose)) { note in
            if note.userInfo?["userID"] as? String == DIContainer.shared.authService.currentUserID { loadPendingTransfer() }
        }
    }

    private func loadPendingTransfer() {
        guard let owner = DIContainer.shared.authService.currentUserID else {
            pendingTransfer = nil; transferReview = nil; return
        }
        if let review = transferReview, review.session.userID != owner { transferReview = nil }
        guard transferReview == nil else { return }
        pendingTransfer = DiaryTransferSession(userID: owner)
    }

    private func beginTransfer(mode: DiaryTransferMode, foodIDs: [String]? = nil, selectAll: Bool = true) {
        guard let owner = DIContainer.shared.authService.currentUserID, let log = currentLogForDisplay,
              let source = dailyLogService.diaryDayContext(for: owner, date: selectedDate, existingLog: log) else { return }
        do {
            var draft = try DiaryTransferDraft(source: source, destination: source, sourceLog: log, mode: mode, foodIDs: foodIDs)
            if !selectAll { for index in draft.entries.indices { draft.entries[index].isIncluded = false } }
            let session = DiaryTransferSession(userID: owner, draft: draft)
            pendingTransfer = session
            transferReview = TransferReview(session: session)
            transferMessage = nil
        } catch { transferMessage = error.localizedDescription }
    }

    private func saveDayStatus(_ status: NutritionDayStatus) {
        guard !savingDayStatus, let userID = DIContainer.shared.authService.currentUserID, let reviewedLog = currentLogForDisplay else { return }
        savingDayStatus = true
        dayStatusError = nil
        let reviewedDate = selectedDate
        dailyLogService.setNutritionDayStatus(status, for: userID, date: reviewedDate, reviewedLog: reviewedLog) { success in
            guard DIContainer.shared.authService.currentUserID == userID else { return }
            savingDayStatus = false
            if !success { dayStatusError = "Review wasn't saved. Try again." }
        }
    }
}

struct EmptyDailyLogView: View {
    let onAddFood: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose a meal to log your first food for this day.")
                .appTextRole(.secondary).foregroundStyle(.secondary)
                .padding(.bottom, AppSpacing.compact)
            ForEach(["Breakfast", "Lunch", "Dinner", "Snacks"], id: \.self) { meal in
                Divider()
                Button { onAddFood(meal) } label: {
                    HStack {
                        Text(meal).appTextRole(.control)
                        Spacer()
                        Image(systemName: "plus").foregroundStyle(AppPalette.brandText)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add food to " + meal)
                .accessibilityIdentifier("diary_add_" + meal)
            }
        }
    }
}

struct NutritionDayReviewList: View {
    private struct BatchPresentation: Identifiable {
        let id = UUID()
        let review: NutritionDayBatchReview
    }

    @EnvironmentObject private var dailyLogService: DailyLogService
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var logs: [DailyLog] = []
    @State private var ownerID = DIContainer.shared.authService.currentUserID
    @State private var loading = true
    @State private var savingDates: Set<Date> = []
    @State private var message: String?
    @State private var endingDay = Date()
    @State private var dayCount = 21
    @State private var loadID = UUID()
    @State private var selectedDates: Set<String> = []
    @State private var batchReview: BatchPresentation?
    @State private var pendingBatch: NutritionDayBatchReview?
    @State private var batchReadError = false

    private var windowKey: String { "\(dayCount):\(Calendar.current.startOfDay(for: endingDay).timeIntervalSince1970)" }
    private var currentOwner: Bool { ownerID != nil && ownerID == DIContainer.shared.authService.currentUserID }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Review the food first, then confirm days where everything you ate is included. Partial, changed and unreviewed days stay out of coaching averages.")
                        .appTextRole(.secondary)
                    Picker("Days shown", selection: $dayCount) {
                        Text("Coaching window · 21").tag(21)
                        Text("30 days").tag(30)
                    }.accessibilityIdentifier("review_day_range")
                    DatePicker("Ending", selection: $endingDay, in: ...Date(), displayedComponents: .date)
                        .accessibilityIdentifier("review_day_ending")
                    HStack {
                        Button("Earlier", systemImage: "chevron.left") { movePage(-dayCount) }
                            .accessibilityIdentifier("review_days_earlier")
                        Spacer()
                        Button("Later", systemImage: "chevron.right") { movePage(dayCount) }
                            .disabled(Calendar.current.isDateInToday(endingDay))
                            .accessibilityIdentifier("review_days_later")
                    }.buttonStyle(.borderless)
                    if let first = logs.last, let last = logs.first {
                        Text("\(NutritionDayReviewRules.displayDate(first).formatted(date: .abbreviated, time: .omitted)) – \(NutritionDayReviewRules.displayDate(last).formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("review_days_scope")
                    }
                }.disabled(!savingDates.isEmpty)
                if loading { ProgressView("Loading food logs") }
                if let pendingBatch {
                    Section {
                        Button("Continue unfinished review · \(pendingBatch.unresolvedCount) dates") {
                            batchReview = BatchPresentation(review: pendingBatch)
                        }.accessibilityIdentifier("review_days_resume")
                        Text("Saved dates are kept. Finish this review before selecting another group.").font(.caption)
                    }
                }
                if !selectedDates.isEmpty {
                    Section {
                        Button("Review \(selectedDates.count) selected days") {
                            guard let ownerID else { return }
                            do {
                                let review = try NutritionDayBatchReview(ownerID: ownerID, status: .complete,
                                    logs: logs.filter { selectedDates.contains(NutritionDayReviewRules.key($0) ?? "") })
                                batchReview = BatchPresentation(review: review)
                            } catch { message = error.localizedDescription }
                        }.disabled(pendingBatch != nil || batchReadError).accessibilityIdentifier("review_days_selected")
                        Button("Clear selection") { selectedDates = [] }
                    }
                }
                if let message {
                    Section {
                        Text(message).foregroundStyle(.secondary).accessibilityIdentifier("review_days_message")
                        Button("Refresh saved days") { Task { await load() } }.disabled(!savingDates.isEmpty)
                    }
                }
                Section {
                    ForEach(Array(logs.enumerated()), id: \.element.id) { index, log in
                        HStack(spacing: 12) {
                            Button {
                                guard let key = NutritionDayReviewRules.key(log) else { return }
                                if selectedDates.contains(key) { selectedDates.remove(key) } else { selectedDates.insert(key) }
                            } label: {
                                Image(systemName: selectedDates.contains(NutritionDayReviewRules.key(log) ?? "") ? "checkmark.circle.fill" : "circle")
                                    .frame(width: 32, height: 44)
                            }.buttonStyle(.borderless).disabled(loading || !savingDates.isEmpty)
                                .accessibilityLabel("Select \(NutritionDayReviewRules.displayDate(log).formatted(date: .abbreviated, time: .omitted))")
                                .accessibilityIdentifier("review_day_select_\(index)")
                            NavigationLink {
                                NutritionReviewDayDetail(
                                    log: logs.first(where: { $0.id == log.id }) ?? log,
                                    saving: savingDates.contains(log.date),
                                    onReview: { status in save(status, reviewedLog: log) }
                                )
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(NutritionDayReviewRules.displayDate(log).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                    Text("\(log.totalCalories().formatted(.number.precision(.fractionLength(0)))) cal · \(log.meals.flatMap(\.foodItems).count) foods")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let explanation = reviewExplanation(log) {
                                        Text(explanation).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.frame(minHeight: 44)
                            }.accessibilityIdentifier("review_day_detail_\(index)")
                            Menu {
                                ForEach(NutritionDayStatus.allCases, id: \.self) { status in
                                    Button(status.title) { save(status, reviewedLog: log) }
                                        .accessibilityIdentifier("review_status_\(status.rawValue)")
                                }
                            } label: {
                                Text(savingDates.contains(log.date) ? "Saving…" : NutritionDayEvidence.status(of: log).title)
                                    .font(.subheadline).frame(minHeight: 44)
                            }.disabled(savingDates.contains(log.date) || loading)
                                .accessibilityIdentifier("review_day_\(index)")
                        }
                    }
                } footer: {
                    Text("Missing days are unknown, not zero-intake days. A food's accuracy badge does not establish that the whole day is complete. Older declarations without a captured intake revision are retained and labeled.")
                }
            }
            .appFormStyle()
            .navigationTitle("Food-log days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(!savingDates.isEmpty) } }
            .task(id: windowKey) { await load() }
            .sheet(item: $batchReview, onDismiss: { Task { await load() } }) { presentation in
                NutritionBatchReviewView(initial: presentation.review)
            }
        }
        .opacity(currentOwner ? 1 : 0).allowsHitTesting(currentOwner).accessibilityHidden(!currentOwner)
        .interactiveDismissDisabled(!savingDates.isEmpty)
        .onReceive(appState.$isUserLoggedIn) { _ in
            guard !currentOwner else { return }
            loadID = UUID(); logs = []; message = nil; dismiss()
        }
    }

    private func movePage(_ amount: Int) {
        selectedDates = []
        let next = Calendar.current.date(byAdding: .day, value: amount, to: endingDay) ?? endingDay
        endingDay = min(next, Date())
    }
    @MainActor private func load() async {
        guard let userID = ownerID, currentOwner else { loading = false; return }
        do {
            let saved = try EditorDraftStore().load(NutritionDayBatchReview.self, userID: userID, scope: NutritionDayBatchReview.scope)?.value
            pendingBatch = saved.flatMap { $0.ownerID == userID && $0.unresolvedCount > 0 ? $0 : nil }
            batchReadError = false
        } catch { batchReadError = true; message = "Your previous group review couldn't be read. It has been kept; individual day reviews remain available." }
        let request = UUID(); loadID = request
        let count = dayCount, end = min(Calendar.current.startOfDay(for: endingDay), Calendar.current.startOfDay(for: Date()))
        let start = Calendar.current.date(byAdding: .day, value: 1 - count, to: end) ?? end
        let exclusiveEnd = Calendar.current.date(byAdding: .day, value: 1, to: end) ?? end
        loading = true
        let result = await dailyLogService.fetchDailyHistory(for: userID, startDate: start.addingTimeInterval(-172_800), endDate: exclusiveEnd.addingTimeInterval(172_800))
        guard request == loadID, currentOwner, !Task.isCancelled else { return }
        loading = false
        switch result {
        case .failure:
            logs = []; message = "Could not load this range. Your saved food and reviews are unchanged."
        case .success(let values):
            logs = NutritionDayReviewRules.page(values, through: end, count: count)
        }
    }
    private func save(_ status: NutritionDayStatus, reviewedLog: DailyLog) {
        guard let ownerID, currentOwner, !savingDates.contains(reviewedLog.date), !loading else { return }
        savingDates.insert(reviewedLog.date); message = nil
        dailyLogService.setNutritionDayStatus(status, for: ownerID, date: reviewedLog.date, reviewedLog: reviewedLog) { success in
            savingDates.remove(reviewedLog.date)
            guard currentOwner else { return }
            message = success ? "Review saved. Coaching uses confirmed saved evidence." : "The review could not be confirmed, or this day's food changed. Refresh and inspect the current day before retrying."
            Task { await load() }
        }
    }
    private func reviewExplanation(_ log: DailyLog) -> String? {
        if let receipt = log.nutritionDayReview, !NutritionDayReviewRules.isCurrent(receipt, in: log) { return "Changed since review" }
        if log.nutritionDayReview == nil, log.nutritionDayStatus != nil { return "Earlier review · intake revision unknown" }
        if log.meals.flatMap(\.foodItems).isEmpty { return "No recorded food · intake unknown" }
        return nil
    }
}

struct NutritionReviewDayDetail: View {
    let log: DailyLog
    var saving = false
    var onReview: ((NutritionDayStatus) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.section) {
                dayHeader
                Divider()
                if log.meals.allSatisfy({ $0.foodItems.isEmpty }) {
                    Text(NutritionDayEvidence.status(of: log) == .complete ? "No food entries for this day." : "No food entries for this day. Intake is unknown.")
                        .appTextRole(.body).foregroundStyle(.secondary)
                        .accessibilityIdentifier("diary_review_empty")
                } else {
                    // Preserve each recorded serving even if a legacy snapshot repeats a food ID.
                    DiaryMealGroups(meals: log.meals, selectedDate: log.date, rowID: \.offset) { _ in
                        EmptyView()
                    } foodRow: { _, food in
                        DiaryFoodRow(food: food)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("diary_food_\(food.id)")
                    }
                }
                if let onReview { reviewActions(onReview) }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, AppSpacing.screenHorizontal)
            .padding(.vertical, AppSpacing.group)
            .frame(maxWidth: .infinity)
        }
        .background(AppPalette.canvas)
        .navigationTitle(onReview == nil ? "Food diary" : "Review this day")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var dayHeader: some View {
        let date = NutritionDayReviewRules.displayDate(log)
        let fullDate = date.formatted(date: .complete, time: .omitted)
        return VStack(alignment: .leading, spacing: AppSpacing.compact) {
            ViewThatFits(in: .horizontal) {
                Text(fullDate).fixedSize()
                Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()))
            }
            .appTextRole(.screenTitle)
            .accessibilityLabel(fullDate)
            .accessibilityIdentifier("diary_review_full_date")
            if log.meals.contains(where: { !$0.foodItems.isEmpty }) {
                Text("\(log.totalCalories().rounded().formatted()) cal · \(log.totalMacros().protein.rounded().formatted()) g protein")
                    .appTextRole(.body).fontWeight(.semibold).monospacedDigit()
                    .accessibilityIdentifier("diary_review_totals")
            }
            let status = NutritionDayEvidence.status(of: log)
            Label(status.title, systemImage: status == .complete ? "checkmark.circle" : "circle.dashed")
                .appTextRole(.secondary).foregroundStyle(.secondary)
            if let review = log.nutritionDayReview {
                Text("Reviewed \(review.reviewedAt.formatted(date: .abbreviated, time: .shortened))")
                    .appTextRole(.caption).foregroundStyle(.secondary)
                if !NutritionDayReviewRules.isCurrent(review, in: log) {
                    Text("Food changed after this review. Check the entries before confirming again.")
                        .appTextRole(.secondary).foregroundStyle(AppPalette.caution)
                }
            }
        }
    }

    private func reviewActions(_ onReview: @escaping (NutritionDayStatus) -> Void) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
            Divider()
            Text("Day review").appTextRole(.sectionTitle)
            ForEach(NutritionDayStatus.allCases, id: \.self) { status in
                Button {
                    onReview(status)
                } label: {
                    Text(status == .complete ? "Everything I ate is included" : status.title)
                        .appTextRole(.control)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(saving)
            }
            Text("This review applies to the whole day. Nutrients without a recorded value stay unknown.")
                .appTextRole(.caption).foregroundStyle(.secondary)
        }
    }
}
