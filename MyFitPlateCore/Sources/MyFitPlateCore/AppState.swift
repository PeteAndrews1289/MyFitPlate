import SwiftUI
import OSLog

@MainActor
public class AppState: ObservableObject {

    @Published public var isUserLoggedIn: Bool = false
    @Published public var isDarkModeEnabled: Bool = false {
        didSet {
            if !isApplyingRemoteDarkModePreference {
                saveDarkModePreference()
            }
        }
    }
    @Published public var selectedTab: Int = 0
    @Published public var pendingChatPrompt: String? = nil
    @Published public var pendingTrainingFuelTarget: TrainingFuelTarget? = nil
    @Published public private(set) var pendingRunFuelReview: RunFuelReviewRequest?
    @Published public private(set) var pendingMealPlannerDestination: MealPlannerDestination?
    
    private var authStateHandle: Any?
    private var activeUserID: String?
    private var recordedLoginUserID: String?
    private var isApplyingRemoteDarkModePreference = false

    public init() {
        if AppRuntime.isUITesting() {
            self.isUserLoggedIn = true
            return
        }
        
        authStateHandle = DIContainer.shared.authService.observeAuthState { [weak self] userID in
            Task { @MainActor in
                guard let self = self else { return }
                if self.activeUserID != userID {
                    self.recordedLoginUserID = nil
                    TTSManager.shared.stopSpeaking()
                    AccountReminderCoordinator.shared.activateAccount(userID)
                    self.pendingChatPrompt = nil
                    self.pendingRunFuelReview = nil
                    self.pendingMealPlannerDestination = nil
                    self.pendingTrainingFuelTarget = nil
                }
                self.activeUserID = userID
                if let userID = userID {
                    self.isUserLoggedIn = true
                    self.identifyReleaseHealthUser(userID)
                    self.loadDarkModePreference(userID: userID)
                } else {
                    self.isUserLoggedIn = false
                    self.pendingTrainingFuelTarget = nil
                    self.identifyReleaseHealthUser(nil)
                }
            }
        }
    }

    public func setUserLoggedIn(_ loggedIn: Bool) {
        isUserLoggedIn = loggedIn
    }

    @discardableResult
    public func openMealPlanner(_ destination: MealPlannerDestination, now: Date = Date()) -> Bool {
        guard destination.isAvailable(to: DIContainer.shared.authService.currentUserID, now: now) else { return false }
        pendingMealPlannerDestination = destination
        selectedTab = 3
        return true
    }

    public func takeMealPlannerDestination(now: Date = Date()) -> MealPlannerDestination? {
        guard let destination = pendingMealPlannerDestination else { return nil }
        pendingMealPlannerDestination = nil
        return destination.isAvailable(to: DIContainer.shared.authService.currentUserID, now: now) ? destination : nil
    }
    
    @discardableResult
    public func openRunFuelReview(_ request: RunFuelReviewRequest) -> Bool {
        guard request.ownerID == DIContainer.shared.authService.currentUserID, !request.day.isFuture() else { return false }
        pendingRunFuelReview = request
        selectedTab = 0
        return true
    }

    public func clearRunFuelReview(id: String) {
        if pendingRunFuelReview?.id == id { pendingRunFuelReview = nil }
    }

    private func loadDarkModePreference(userID: String) {
        Task {
            do {
                let darkMode = try await DIContainer.shared.databaseService.loadDarkModePreference(userID: userID)
                guard activeUserID == userID,
                      DIContainer.shared.authService.currentUserID == userID else { return }
                if isDarkModeEnabled != darkMode {
                    isApplyingRemoteDarkModePreference = true
                    isDarkModeEnabled = darkMode
                    isApplyingRemoteDarkModePreference = false
                }
            } catch {
                guard activeUserID == userID,
                      DIContainer.shared.authService.currentUserID == userID else { return }
                AppLog.app.error("Failed to load dark mode preference: \(error.localizedDescription, privacy: .public)")
                self.recordNonFatal(error, area: .database, operation: "load_dark_mode_preference")
                if isDarkModeEnabled {
                    isApplyingRemoteDarkModePreference = true
                    isDarkModeEnabled = false
                    isApplyingRemoteDarkModePreference = false
                }
            }
        }
    }

    private func saveDarkModePreference() {
        guard let userID = activeUserID,
              DIContainer.shared.authService.currentUserID == userID else { return }
        let isEnabled = self.isDarkModeEnabled
        Task {
            do {
                try await DIContainer.shared.databaseService.saveDarkModePreference(userID: userID, isEnabled: isEnabled)
            } catch {
                AppLog.app.error("Failed to save dark mode preference: \(error.localizedDescription, privacy: .public)")
                self.recordNonFatal(error, area: .database, operation: "save_dark_mode_preference")
            }
        }
    }

    /// A login timestamp must never be the first local write to an unknown profile.
    public func accountProfileDidLoad(userID: String) {
        guard activeUserID == userID, DIContainer.shared.authService.currentUserID == userID,
              recordedLoginUserID != userID else { return }
        recordedLoginUserID = userID
        Task {
            guard activeUserID == userID, DIContainer.shared.authService.currentUserID == userID else { return }
            do {
                try await DIContainer.shared.databaseService.recordLastLogin(userID: userID)
            } catch {
                guard activeUserID == userID, DIContainer.shared.authService.currentUserID == userID else { return }
                AppLog.app.error("Failed to record last login: \(error.localizedDescription, privacy: .public)")
                self.recordNonFatal(error, area: .database, operation: "record_last_login")
            }
        }
    }

    public func signOut() {
        let userID = DIContainer.shared.authService.currentUserID
        do {
            try DIContainer.shared.authService.signOut()
            if let userID {
                TTSManager.shared.clearCachedSpeech(for: userID)
            }
            // A quiz answered on this device belongs to the account that finished it, never to the
            // next person who signs in here.
            AccountSetupCoordinator.shared.store.clearAll()
            AppReviewPromptQueue.shared.clearPending()
            EcosystemSyncManager.shared.clearAccountWidgetData()
            identifyReleaseHealthUser(nil)
        } catch {
            AppLog.app.error("Failed to sign out: \(error.localizedDescription, privacy: .public)")
            recordNonFatal(error, area: .authentication, operation: "sign_out")
        }
    }

    private func identifyReleaseHealthUser(_ userID: String?) {
        guard let crashManager = DIContainer.shared.crashManager,
              let analyticsManager = DIContainer.shared.analyticsManager else { return }
        ReleaseHealth.identifyUser(
            userID: userID,
            crashManager: crashManager,
            analyticsManager: analyticsManager
        )
    }

    private func recordNonFatal(_ error: Error, area: ReleaseHealthArea, operation: String) {
        guard let crashManager = DIContainer.shared.crashManager else { return }
        ReleaseHealth.recordNonFatal(
            error,
            area: area,
            operation: operation,
            crashManager: crashManager,
            analyticsManager: DIContainer.shared.analyticsManager
        )
    }
}
