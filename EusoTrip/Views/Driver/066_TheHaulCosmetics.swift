import SwiftUI

// MARK: - Screen wrapper

struct TheHaulCosmeticsScreen: View {
    let theme: Theme.Palette

    var body: some View {
        Shell(theme: theme) {
            DriverHaulHubBody(held: .cosmetics)
        } nav: { driverMeHubNav() }
    }
}

#Preview("066 · The Haul Cosmetics · Night") {
    TheHaulCosmeticsScreen(theme: Theme.dark)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}

#Preview("066 · The Haul Cosmetics · Afternoon") {
    TheHaulCosmeticsScreen(theme: Theme.light)
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.light)
}
