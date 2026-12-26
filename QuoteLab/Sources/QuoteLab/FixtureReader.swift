import Foundation

/// An invented accessibility hierarchy for offline tests. Identifiers are
/// synthetic. Real providers would each need a separately validated adapter.
struct Node {
    enum Role { case window, group, text, button, alert }
    var role: Role
    var id: String
    var label: String
    var children: [Node]

    init(_ role: Role, _ id: String, _ label: String = "", _ children: [Node] = []) {
        self.role = role
        self.id = id
        self.label = label
        self.children = children
    }

    private func text(_ id: String, optional: Bool = false) throws(Stop) -> String {
        let fields = children.filter { $0.id == id }
        if optional && fields.isEmpty { return "" }
        guard fields.count == 1, let item = fields.first, item.role == .text,
              item.children.isEmpty, !item.label.isEmpty else { throw .ambiguous }
        return item.label
    }

    private var hasOverlay: Bool {
        role == .alert || children.contains(where: { $0.role == .window || $0.hasOverlay })
    }

    func parse(provider: Provider, observed: Date) throws(Stop) -> Screen {
        guard role == .window, id == "demo.\(provider.rawValue).offers", !hasOverlay else { throw .blocked }
        let trip = try Trip(pickup: text("from"), destination: text("to"))
        var offers = [Offer]()
        for child in children {
            switch (child.role, child.id) {
            case (.text, "from"), (.text, "to"): continue
            case (.button, _) where child.children.isEmpty: continue
            case (.group, "ride"):
                guard child.children.allSatisfy({
                    $0.role == .text && ["class", "currency", "price", "pickup"].contains($0.id)
                }) else { throw .blocked }
                let eta = try child.text("pickup", optional: true)
                let item = try Offer(service: child.text("class"), currency: child.text("currency"),
                                     price: child.text("price"), pickupTime: eta.isEmpty ? nil : eta)
                offers.append(item)
            default: throw .blocked
            }
        }
        guard !offers.isEmpty else { throw .ambiguous }
        let layout = Screen.Layout(foreground: provider, page: .offers, trip: trip, offers: offers)
        return Screen(layout: layout, observed: observed)
    }
}
