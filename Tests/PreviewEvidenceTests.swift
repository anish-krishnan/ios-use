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

extension PreviewEvidenceTests {
    func testCurbWarningDoesNotExcuseMissingStopsOrConflictingRoute() throws {
        let route = RoutePreview(pickup:hall,dropoff:dock)
        let stamp = ScreenObservation(id:UUID(),task:UUID(),bundle:PhoneApp.waymo.bundle,capturedAt:.now,hasImage:true)
        func assess(_ pickup:String,issues:[String] = [],ids:[Int] = [0,1,2,3]) -> FareRow? {
            let claim = QuoteClaim(product:"Waymo",currency:"USD",pickup:hall.name,dropoff:dock.name,
                                   uncertainties:issues,region:[10,10,860,910],access:.curbUnclear)
            let page = AgentPage(app:"Waymo",rows:[ax(pickup + ", Pickup: Maple Road",20),ax("Elm Lane, 4 min walk",80),
                ax("North Dock, Dropoff: Lake St",130),ax("$14.28",280)],preview:true)
            return FareRow.assess(claim,amount:"$14.28",provider:.waymo,route:route,catalog:nil,task:stamp.task,
                                  observation:stamp,page:page,fresh:page,citing:ids,now:.now)
        }
        let fare = try XCTUnwrap(assess(hall.name))
        XCTAssertTrue(fare.eligible(for:route,now:.now))
        XCTAssertEqual(fare.screen?.access,.curbUnclear)
        XCTAssertTrue(fare.tripNote.localizedCaseInsensitiveContains("check the exact curb"))
        XCTAssertNil(assess("Current location"))
        XCTAssertNil(assess(hall.name,ids:[1,2,3]))
        XCTAssertNil(assess(hall.name,ids:[0,1,2]))
        XCTAssertNil(assess(hall.name,issues:["Requested exact curb is unclear"])?.amount)
    }

    func testPriorChooserRequiresFreshVisualVisitAndNoInterveningAction() {
        let request = QuoteRequest(product:"Standard",currency:"USD",pickup:hall.name,dropoff:dock.name,pickupAliases:[])
        let confirm = AgentRow("Choose",role:"button",navigation:"tap",locationOnly:true)
        let page = AgentPage(app:"Cab",rows:[AgentRow(hall.name),confirm],preview:true)
        let stamp = ScreenObservation(id:UUID(),task:UUID(),bundle:"example.cab",capturedAt:.now,hasImage:true)
        func next(_ age:TimeInterval = 2,task:UUID? = nil,bundle:String? = nil,visual:Bool = true) -> ScreenObservation {
            .init(id:UUID(),task:task ?? stamp.task,bundle:bundle ?? stamp.bundle,
                  capturedAt:stamp.capturedAt.addingTimeInterval(age),hasImage:visual)
        }
        let pixels = Data([1,2,3])
        for visual in [true,false] {
            var planner = GeneralAgent(goal:"Check fare",app:page.app,preview:true,hasImage:visual,quote:request)
            planner.didSend(confirm,on:page,at:stamp,image:pixels)
            XCTAssertEqual(planner.priorChooser(for:next()),visual ? pixels : nil)
            for other in [stamp,next(-1),next(61),next(task:UUID()),next(bundle:"other"),next(visual:false)] {
                XCTAssertNil(planner.priorChooser(for:other))
            }
            planner.didSend(AgentRow("Back",role:"button",navigation:"back"),on:page,at:next())
            XCTAssertNil(planner.priorChooser(for:next(4)))
        }
    }

    func testSolReadsChangedLayoutWithCitationsAndDisambiguatesClassAndDiscount() throws {
        let route = RoutePreview(pickup:hall,dropoff:dock)
        let task = UUID(), now = Date()
        let observation = ScreenObservation(id:UUID(),task:task,bundle:PhoneApp.lyft.bundle,capturedAt:now,hasImage:false)
        var old = ax("$21.12",230)
        old.struckText = ["$21.12"]
        let page = AgentPage(app:"Lyft",rows:[ax("Wait & Save $8.02",20),ax("North Dock",90),ax("Standard",180),
                                                 old,ax("$14.32",260),ax("Willow Hall",410)],preview:true)
        func assess(_ amount:String, product:String = "Standard", currency:String = "USD", pickup:String = "Willow Hall",
                    issues:[String] = [], at:Date? = nil, ids:[Int] = [1,2,3,4,5], fresh:AgentPage? = nil) -> FareRow? {
            let claim = QuoteClaim(product:product,currency:currency,pickup:pickup,dropoff:dock.name,uncertainties:issues,region:[])
            return FareRow.assess(claim,amount:amount,provider:.lyft,route:route,catalog:nil,task:task,
                                  observation:observation,page:page,fresh:fresh ?? page,citing:ids,now:at ?? now)
        }
        let row = try XCTUnwrap(assess("$14.32"))
        XCTAssertTrue(row.isObservation)
        XCTAssertEqual(row.screen?.observation,observation)
        XCTAssertFalse(row.verified)
        XCTAssertTrue(row.eligible(for:route,now:now))
        XCTAssertFalse(row.eligible(for:.init(pickup:dock,dropoff:hall),now:now))
        XCTAssertNil(assess("$21.12"))
        XCTAssertNil(assess("$8.02",product:"Wait & Save",ids:[0,1,5]))
        XCTAssertNil(assess("$14.32",currency:"CAD"))
        XCTAssertNil(assess("$14.32",pickup:"Current location"))
        XCTAssertNil(assess("$14.32",ids:[1,2,3,5]))
        XCTAssertNil(assess("$14.32",ids:[1,2,4,5,77]))
        XCTAssertNil(assess("$14.32",at:now.addingTimeInterval(61)))
        var changed = page.rows
        changed[1] = ax("North Dock East",90)
        XCTAssertNil(assess("$14.32",fresh:.init(app:"Lyft",rows:changed,preview:true)))
        let unclear = try XCTUnwrap(assess("$14.32",issues:["Route obscured"]))
        XCTAssertFalse(unclear.eligible(for:route,now:now))
        XCTAssertNil(unclear.amount)
        let other = FareRow(provider:.uber,amount:"$16.03",verified:true,note:"Both stops verified",observed:now)
        let samples = FareSample.samples([other,row],task:task,route:route,now:now)
        let time = now.timeIntervalSinceReferenceDate
        XCTAssertEqual(FareSample.comparison(samples,for:[.uber,.lyft],now:time)?.winners,[.lyft])
        XCTAssertNil(FareSample.comparison(samples,for:[.uber,.lyft,.waymo],now:time))
        XCTAssertTrue(FareSample.samples([row],task:UUID(),route:route,now:now).isEmpty)
        XCTAssertTrue(FareSample.samples([row],task:task,route:route,now:now.addingTimeInterval(61)).isEmpty)
    }

    func testImageRegionIsAnObservationAndCannotOverrideIndependentPrice() throws {
        let route = RoutePreview(pickup:hall,dropoff:dock)
        let task = UUID(), now = Date()
        let page = AgentPage(app:"Lyft",rows:[ax("Willow Hall → North Dock",112),ax("Standard $12.55",565)],preview:true)
        func check(_ price:String, image:Bool = true, region:[Int] = [12,120,886,493],
                   rows:AgentPage? = nil, app:PhoneApp = .lyft, session:UUID? = nil) -> FareRow? {
            let stamp = ScreenObservation(id:UUID(),task:task,bundle:app.bundle,capturedAt:now,hasImage:image)
            let claim = QuoteClaim(product:"Standard",currency:"USD",pickup:hall.name,dropoff:dock.name,uncertainties:[],region:region)
            return FareRow.assess(claim,amount:price,provider:.lyft,route:route,catalog:nil,task:session ?? task,
                                  observation:stamp,page:rows ?? page,fresh:rows ?? page,citing:[],now:now)
        }
        XCTAssertTrue(try XCTUnwrap(check("$12.55")).verified)
        let conflict = try XCTUnwrap(check("$11.01"))
        XCTAssertNil(conflict.amount)
        XCTAssertFalse(conflict.eligible(for:route,now:now))
        XCTAssertNil(check("$12.55",image:false))
        XCTAssertNil(check("$12.55",region:[990,45,60,40]))
        XCTAssertNil(check("$12.55",app:.uber))
        XCTAssertNil(check("$12.55",session:UUID()))
        let empty = AgentPage(app:"Lyft",rows:[],preview:true)
        for _ in 0..<2 {
            let reading = try XCTUnwrap(check("$12.55",rows:empty))
            XCTAssertTrue(reading.isObservation)
            XCTAssertFalse(reading.verified)
        }
    }
}

extension PreviewEvidenceTests {
    func testImageOnlyChartIsAnObservationAndStaleRegionCannotCarryForward() async throws {
        struct Chart:ChatInference {
            let reference:String
            let strict:Bool
            func reply(_ form:OutputForm,instructions:String,input:String) async throws -> Data {
                let visual:[String:Any] = ["subject":"Longest bar","value":"South","region":[50,312,710,61]]
                if strict {
                    let tools = try SolActions(input:input)
                    var arguments = visual
                    arguments["observation"] = reference
                    return try tools.proposal(name:"finish_visual",arguments:JSONSerialization.data(withJSONObject:arguments))
                }
                let object:[String:Any] = ["action":"finish_visual","question":"","rows":[],"observation":reference,"visual":visual]
                return try JSONSerialization.data(withJSONObject:object)
            }
        }
        let stamp = ScreenObservation(id:UUID(),task:UUID(),bundle:"example.chart",capturedAt:.now,hasImage:true)
        let chart = AgentPage(app:"Chart",rows:[])
        for strict in [true,false] {
            var planner = GeneralAgent(goal:"Which bar is longest?",app:"Chart")
            let engine = Chart(reference:stamp.id.uuidString,strict:strict)
            let step = try await planner.decide(chart,using:engine,observation:stamp)
            XCTAssertEqual(step,.finish([]))
            let result = planner.observation(chart,citing:[],observation:stamp)
            XCTAssertEqual(result.facts.first?.screen?.region,[50,312,710,61])
            XCTAssertEqual(result.facts.first?.value,"South")
            XCTAssertEqual(result.outcome,.observed)
            XCTAssertEqual(result.receipt,.screen)
            let other = ScreenObservation(id:UUID(),task:stamp.task,bundle:stamp.bundle,capturedAt:.now,hasImage:true)
            XCTAssertTrue(planner.observation(chart,citing:[],observation:other).facts.isEmpty)
            do {
                let stale = try await planner.decide(chart,using:engine,observation:other)
                XCTAssertEqual(stale,.stop)
            } catch { XCTAssertTrue(error is LiveIssue) }
            var offline = GeneralAgent(goal:"Which bar is longest?",app:"Chart",hasImage:false)
            let denied = try await offline.decide(chart,using:engine,observation:stamp)
            XCTAssertEqual(denied,.stop)
        }
    }
}

extension PreviewEvidenceTests {
    func testPreviousSelectionIsContextOnlyWithinThisVisit() async throws {
        struct Inspect:ChatInference {
            let count:Int
            func reply(_ form:OutputForm,instructions:String,input:String) async throws -> Data {
                let page = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(input.utf8)) as? [String:Any])
                let previous = page["priorSelections"] as? [[String:String]]
                XCTAssertEqual(previous?.count ?? 0,count)
                return Data(#"{"action":"stop","rows":[],"question":""}"#.utf8)
            }
        }
        let task = UUID()
        let request = QuoteRequest(product:"Standard",currency:"USD",pickup:hall.name,dropoff:dock.name,pickupAliases:[])
        var planner = GeneralAgent(goal:"Check fare",app:"Ride",preview:true,hasImage:false,quote:request)
        let stop = AgentRow(hall.name,role:"cell",navigation:"tap",binding:"pickupQuery")
        let page = AgentPage(app:"Ride",rows:[stop],preview:true)
        func stamp(_ session:UUID,_ seconds:Double = 0) -> ScreenObservation {
            ScreenObservation(id:UUID(),task:session,bundle:"example.cab",capturedAt:Date.now.addingTimeInterval(seconds),hasImage:false)
        }
        planner.didSend(stop,on:page,at:stamp(task))
        for (when,count) in [(stamp(task),1),(stamp(UUID()),0),(stamp(task,61),0)] {
            _ = try await planner.decide(page,using:Inspect(count:count),observation:when)
            XCTAssertNil(planner.fare)
        }
        planner.didSend(AgentRow("Back",role:"button",navigation:"back"),on:page,at:stamp(task))
        _ = try await planner.decide(page,using:Inspect(count:0),observation:stamp(task))
    }
}

extension PreviewEvidenceTests {
    func testTwoDifferentPricesWithIdenticalDescriptionsRemainUncertain() throws {
        let request = QuoteRequest(product:"Everyday",currency:"USD",pickup:hall.name,dropoff:dock.name,pickupAliases:[])
        let claim = QuoteClaim(product:"Everyday",currency:"USD",pickup:hall.name,dropoff:dock.name,uncertainties:[],region:[])
        let stamp = ScreenObservation(id:UUID(),task:UUID(),bundle:"example.ride",capturedAt:.now,hasImage:false)
        for extra in [["Everyday 4 min $22.50"],["Everyday 4 min","$22.50"]] {
            let texts = ["Willow Hall → North Dock","Everyday 4 min $19.30"] + extra
            let page = AgentPage(app:"New Ride",rows:texts.map { AgentRow($0) },preview:true)
            let estimate = try XCTUnwrap(request.read(claim,amount:"$19.30",observation:stamp,page:page,
                                                     fresh:page,citing:[0,1],singleProduct:false,now:.now))
            XCTAssertFalse(estimate.uncertainties.isEmpty)
        }
    }

    func testAReadCriterionIsNeitherLiteralInputNorRequiredScreenWording() async throws {
        struct Interpret:ChatInference {
            func reply(_ form:OutputForm,instructions:String,input:String) async throws -> Data {
                Data(#"{"action":"explore","query":"Clock","criteria":["Report whether the timer is running."],"constraints":["Check the existing 10m timer without changing it."],"sources":[]}"#.utf8)
            }
        }
        let clock = InstalledApp(name:"Clock",bundle:PhoneApp.clock.bundle)
        let plan = try await SolPlan.interpret("Is my 10m timer running in Clock?",using:Interpret(),allowed:[.clock]) { [clock] }
        guard case .explore(let request) = plan, case .task(let scope) = request.effect else { return XCTFail() }
        XCTAssertEqual(scope.criteria.count,2)
        XCTAssertTrue(scope.sources.isEmpty)
        XCTAssertFalse(request.effect.isTimer)
    }
}
