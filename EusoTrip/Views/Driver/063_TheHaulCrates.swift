import SwiftUI

// MARK: - Screen wrapper

struct TheHaulCratesScreen: View {
    let theme: Theme.Palette

    var body: some View {
        Shell(theme: theme) {
            DriverHaulHubBody(held: .crates)
        } nav: { driverMeHubNav() }
    }
}

#Preview("063 · The Haul Crates · Night") {
    TheHaulCratesScreen(theme: Theme.dark)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}

#Preview("063 · The Haul Crates · Afternoon") {
    TheHaulCratesScreen(theme: Theme.light)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.light)
}
