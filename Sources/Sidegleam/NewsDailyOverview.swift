import SwiftUI

struct DailyOverviewPlan: Equatable {
    let settings: NewsAISettings
    let hour: Int
    let chinese: Bool
    var includeSnippets = false

    var valid: Bool {
        settings.enabled && (0...23).contains(hour) && !settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (try? NewsAISettings.validatedEndpoint(settings.endpoint)) != nil
    }
}
