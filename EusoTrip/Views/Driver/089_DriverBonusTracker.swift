import SwiftUI

// MARK: - Wire models

struct RewardsSummary: Decodable, Hashable {
    let points: Int
    let tier: String
    let nextTier: String
    let pointsToNextTier: Int
    let lifetimeEarnings: Int
    let totalEarned: Int
    let redeemed: Int
    let tierProgress: Int?
}

struct RewardBadge: Decodable, Hashable, Identifiable {
    let id: String
    let code: String?
    let name: String
    let description: String?
    let category: String?
    let tier: String?
    let xpValue: Int?
    let isRare: Bool?
    let earned: Bool?
}

struct EarnedBadge: Decodable, Hashable, Identifiable {
    let id: Int
    var stringId: String { String(id) }
    let badgeId: Int?
    let earnedAt: String?
    let badgeName: String?
    let badgeCategory: String?
    let badgeTier: String?
    let xpValue: Int?
}

// MARK: - Screen

struct DriverBonusTrackerScreen: View {
    let theme: Theme.Palette

    var body: some View {
        Shell(theme: theme) { DriverHaulHubBody(held: .bonus) } nav: { driverMeHubNav() }
    }
}

#Preview("089 · Bonus · Dark") {
    DriverBonusTrackerScreen(theme: Theme.dark)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}

#Preview("089 · Bonus · Light") {
    DriverBonusTrackerScreen(theme: Theme.light)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.light)
}
