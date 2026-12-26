import MapKit

// Explicit opt-in regression for a known public landmark. No phone input.
@main enum BuildingCheck {
    @MainActor static func main() async throws {
        let result = try await MKLocalSearch(request:.init(naturalLanguageQuery:"Ferry Building, San Francisco")).start()
        let points = result.mapItems.compactMap { item -> MapPoint? in
            guard let name=item.name,let address=item.address?.fullAddress else {return nil}
            let c=item.location.coordinate
            return MapPoint(name:name,address:address,latitude:c.latitude,longitude:c.longitude)
        }
        guard let venue=MapPoint.resolve("Ferry Building, San Francisco",candidates:points),
              venue.isFerryBuilding, let catalog=try await PickupCatalog.lookup(at:venue),
              let index=catalog.entries.firstIndex(where:{$0.label=="tsar nicoulai caviar"}) else {
            print("Public pickup did not match unambiguously. No ranking.")
            exit(1)
        }
        let alternate = catalog.entries[index]
        guard alternate.meters > 0 && Double(alternate.meters) <= PickupCatalog.radius else {exit(1)}
        print("Same building verified via public Maps query.", alternate.name, alternate.meters,"meters from pin.")
    }
}
