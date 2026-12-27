import XCTest

final class PreviewEvidenceTests: XCTestCase {
    private let hall = MapPoint(name:"Willow Hall",address:"8 Willow Hall, Forest, CA",latitude:37,longitude:-122)
    private let dock = MapPoint(name:"North Dock",address:"45 Lake St",latitude:37.12,longitude:-122)
    private func ocr(_ text:String,_ x:Int,_ y:Int) -> AgentRow { AgentRow(text,position:[x,y]) }
    private func ax(_ text:String,_ y:Int) -> AgentRow { AgentRow(text,position:[20,y,310,24]) }
    private func read(_ rows:[AgentRow],_ amount:String = "$23.49",single:Bool = false,
                      catalog:PickupCatalog? = nil) -> (reading:RideReading,site:PickupCatalog.Match?)? {
        RideReading.preview(rows:rows,route:.init(pickup:hall,dropoff:dock),product:"Everyday",
                            singleProduct:single,amount:amount,catalog:catalog)
    }

    func testRearrangedTilesAndSplitHeader() {
        let page = [ocr("$23.49",870,615),ocr("North Dock",705,356),ocr("→",510,350),
                    ocr("Express",200,490),ocr("$31.88",810,494),ocr("Everyday 4",245,608),
                    ocr("Willow Hall",274,348)]
        XCTAssertTrue(read(page)?.reading.matched == true)
        XCTAssertEqual(read(page.reversed())?.reading.amount,"$23.49")
        XCTAssertNil(read(page,"$31.88"))
        XCTAssertNil(read(page,"$23.40"))
    }

    func testExplicitRolesSurviveRepeatedMapLabels() {
        let rows = [ax("North Dock",82),ax("Willow Hall",165),ax("Pickup · Willow Hall",300),
                    ax("Destination: North Dock",350),ax("Everyday, 4 min, $23.49",520)]
        XCTAssertEqual(read(rows)?.reading.amount,"$23.49")
        XCTAssertNil(read(rows + [ax("Pickup: North Dock",400)]))
        XCTAssertNil(read(rows + [ax("North Dock → Willow Hall",400)]))
        XCTAssertNil(read([rows[0],rows[1],rows[4]]))
    }

    func testOnlyOrderedWholeHeader() {
        let start = ocr("Willow Hall",185,150), end = ocr("North Dock",710,147)
        let fare = ocr("Everyday · $23.49",530,400)
        XCTAssertNotNil(read([end,start,fare]))
        XCTAssertNil(read([start,ocr("North Dock",85,150),fare]))
        XCTAssertNil(read([start,ocr("North Dock East",710,150),fare]))
        XCTAssertNil(read([start,ocr("North Dock",710,240),fare]))
        XCTAssertNil(read([ocr("North Dock to Willow Hall",510,120),fare]))
    }

    func testScopedPickupNeedsCatalog() {
        let tenant = MapPoint(name:"Elm Studio",address:hall.address,latitude:37.0001,longitude:-122)
        let page = [ax("From Elm Studio to North Dock",120),ax("Everyday $23.49",340)]
        XCTAssertNil(read(page))
        XCTAssertEqual(read(page,catalog:.init(venue:hall,nearby:[tenant]))?.site?.name,tenant.name)
        XCTAssertNil(read(page,catalog:.init(venue:dock,nearby:[tenant])))
    }

    func testNoPromotionOfAmbiguousOrQualifiedPrices() {
        let route = ax("Willow Hall → North Dock",100), fare = ax("Everyday · $23.49",420)
        for label in ["Everyday XL · $23.49","Everyday average $23.49","Save $23.49","Everyday $23.49 off",
                      "Everyday $23.49–$29.49","Everyday $23.490","Everyday $123.49","Everyday $0.00"] {
            XCTAssertNil(read([route,ax(label,420)]),label)
        }
        for extra in ["Everyday $24.11","20% off","$29.49","Everyday $23.49","Original $25.00","Average $30.00"] {
            XCTAssertNil(read([route,fare,ax(extra,470)]),extra)
        }
        XCTAssertNil(read([route,ax("Everyday $0.00",420)],"$0.00"))
        XCTAssertNil(read([route,ax("Everyday",420),ax("$23.49",460)]))
        XCTAssertNil(read([route,ax("Everyday",420),ax("$23.49",420)]))
    }

    func testUniqueSingleProductPrice() {
        let rows = [ax("Willow Hall → North Dock",130),ax("$23.49",520)]
        XCTAssertNil(read(rows))
        XCTAssertEqual(read(rows,single:true)?.reading.amount,"$23.49")
        XCTAssertNil(read(rows + [ax("Balance $6.00",275)],single:true))
        XCTAssertNil(read([rows[0],ax("Credit · $23.49",520)],single:true))
    }
}
