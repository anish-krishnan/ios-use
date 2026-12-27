import Foundation

// Shared by the real driver and the native AX fixtures. The proposal addresses
// a row in the last observation. Every subsequent step uses a new native row ID.
enum DirectInput {
    // Stable state after an uncertain event can describe what is visible,
    // never prove causality or authorize another dispatch.
    static func observedValue(on page:AgentPage,original:AgentRow,grant:Interaction.Grant) -> PhoneResult.Fact? {
        let rows = page.rows.filter { grant.matches($0) && $0.role == original.role &&
            $0.label == original.label && $0.nativeID == original.nativeID }
        guard rows.count == 1, let row = rows.first else { return nil }
        switch grant {
        case .entry(let field,let text) where row.matched:
            return .init(page.app,text,subject:field ?? "Search",verification:.observed)
        case .picker(let label,let n) where row.current == n:
            return .init(page.app,String(n),subject:label ?? "Picker",verification:.observed)
        default: return nil
        }
    }

    static func run(page:AgentPage,index:Int,grant:Interaction.Grant,replace:Bool,
                    bind:() async throws -> ToolOutcome,
                    read:() async throws -> AgentPage?,
                    send:(Int) async throws -> ToolOutcome) async throws -> ToolOutcome {
        guard page.rows.indices.contains(index), !page.preview else { return .denied }
        let original = page.rows[index]
        switch grant {
        case .entry: guard original.hasValue == replace else { return .denied }
        case .picker, .tap: guard !replace else { return .denied }
        }
        try Task.checkCancellation()
        let status = try await bind()
        guard status == .verified else { return status }
        var focused = false, cleared = false, written = false
        // At most focus, clear, type and a final read. A picker is a single
        // checked driver call which verifies each intermediate wheel movement.
        do {
            for _ in 0..<4 {
                try Task.checkCancellation()
                guard let next = try await read(), next.app == page.app, !next.preview else {
                    return written || cleared ? .uncertain : .blocked
                }
                let ids = next.rows.indices.filter {
                    let row = next.rows[$0]
                    return grant.matches(row) && row.role == original.role && row.label == original.label &&
                        row.nativeID == original.nativeID && row.enabled
                }
                guard ids.count == 1, let id = ids.first else { return written || cleared ? .uncertain : .stale }
                let row = next.rows[id]
                let target:Int
                switch grant {
                case .entry:
                    if row.matched { return .verified }
                    if written { return .uncertain }
                    guard row.hasValue == (replace && !cleared),
                          cleared || row.localValue == original.localValue else { return cleared ? .uncertain : .stale }
                    if !row.focused {
                        guard !cleared, !focused, row.navigation == "focus" else { return cleared ? .uncertain : .noEffect }
                        target = id
                    } else if row.hasValue {
                        let clears = next.rows.indices.filter {
                            let item = next.rows[$0]
                            return item.navigation == "clearField" && item.enabled && grant.matches(item)
                        }
                        guard replace, !cleared, clears.count == 1, let clear = clears.first else { return .denied }
                        target = clear
                    } else {
                        guard row.navigation == "type" else { return cleared ? .uncertain : .denied }
                        target = id
                    }
                case .picker:
                    if row.current == row.desired, row.current != nil { return .verified }
                    guard !written, row.current == original.current, row.navigation == "adjust" else {
                        return written ? .uncertain : .stale
                    }
                    target = id
                case .tap:
                    guard row.navigation == "tap" else { return .denied }
                    return try await send(id)
                }
                try Task.checkCancellation()
                let outcome = try await send(target)
                guard outcome == .sent || outcome == .verified else { return cleared ? .uncertain : outcome }
                switch next.rows[target].navigation {
                case "focus": focused = true
                case "clearField": cleared = true
                default: written = true
                }
            }
        } catch {
            if written || cleared { return .uncertain }
            throw error
        }
        return .uncertain
    }
}
