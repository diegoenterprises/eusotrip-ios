import SwiftUI

public struct TheHaulRedemptionShopView: View {
    public init() {}
    public var body: some View { HaulRewardsTab() }
}

// MARK: - Identifiable conformance for sheet(item:)

extension HaulCheckoutReceipt: Identifiable {
    public var id: Int {
        if let first = rewardIds.first { return first }
        return abs("\(itemsRedeemed)-\(totalCost)-\(remainingBalance)-\(receipt.map(\.id).joined(separator: ","))".hashValue)
    }
}

// MARK: - Previews

#Preview("The Haul · Shop · Dark") {
    NavigationStack { TheHaulRedemptionShopView() }
        .preferredColorScheme(.dark)
}

#Preview("The Haul · Shop · Light") {
    NavigationStack { TheHaulRedemptionShopView() }
        .preferredColorScheme(.light)
}
