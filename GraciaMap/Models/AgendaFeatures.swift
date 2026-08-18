import Foundation

enum AgendaFeatures {
    static let planner: Bool = {
        #if AGENDA_PLANNER
        true
        #else
        false
        #endif
    }()

    static let notifications: Bool = {
        #if AGENDA_NOTIFICATIONS
        true
        #else
        false
        #endif
    }()

    static let foundationModels: Bool = {
        #if AGENDA_FOUNDATION_MODELS
        true
        #else
        false
        #endif
    }()
}
