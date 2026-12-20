import Foundation

public struct DeepSeekBalanceInfo: Codable, Equatable, Sendable {
    public var currency: String
    public var totalBalance: String
    public var grantedBalance: String?
    public var toppedUpBalance: String?

    public init(currency: String, totalBalance: String, grantedBalance: String? = nil, toppedUpBalance: String? = nil) {
        self.currency = currency
        self.totalBalance = totalBalance
        self.grantedBalance = grantedBalance
        self.toppedUpBalance = toppedUpBalance
    }

    private enum CodingKeys: String, CodingKey {
        case currency
        case totalBalance = "total_balance"
        case grantedBalance = "granted_balance"
        case toppedUpBalance = "topped_up_balance"
    }

    public var totalValue: Double { Double(totalBalance) ?? 0 }
}

public struct DeepSeekBalance: Codable, Equatable, Sendable {
    public var isAvailable: Bool
    public var balanceInfos: [DeepSeekBalanceInfo]

    public init(isAvailable: Bool, balanceInfos: [DeepSeekBalanceInfo]) {
        self.isAvailable = isAvailable
        self.balanceInfos = balanceInfos
    }

    public var primary: DeepSeekBalanceInfo? {
        balanceInfos.first(where: { $0.currency.uppercased() == "USD" }) ?? balanceInfos.first
    }

    private enum CodingKeys: String, CodingKey {
        case isAvailable = "is_available"
        case balanceInfos = "balance_infos"
    }
}

public struct MailAccount: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var email: String
    public var service: String?
    public var needsReconnect: Bool?

    public var id: String { name }

    private enum CodingKeys: String, CodingKey {
        case name, email, service
        case needsReconnect = "needs_reconnect"
    }
}
