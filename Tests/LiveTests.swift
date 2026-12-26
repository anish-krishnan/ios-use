import XCTest

final class LiveTests: XCTestCase {
    private let all = Set(PhoneApp.allCases)
    func testEmptyStableScreenAllowsVisualInspectionOnly() {
        let state = "preview.ride.noPickup.noDropoff.noProduct.noAmount.noAirport.separate"
        var f = Feedback()
        XCTAssertEqual(f.accept(state,confirmingPlace:false,checkingRoute:true,visualFallback:true),.wait)
        XCTAssertEqual(f.accept(state,confirmingPlace:false,checkingRoute:true,visualFallback:true),.partial)
        XCTAssertFalse(RideReading(state,feedback:f).matched)
        var blocked = Feedback()
        _ = blocked.accept(state,confirmingPlace:false,checkingRoute:true,visualFallback:true)
        XCTAssertEqual(blocked.accept("blocked",confirmingPlace:false,checkingRoute:true,visualFallback:true),.stop)
    }
    func testGroundedPlaceOnly() throws {
        let task = ProposedTask(action:.mapSearch,query:"SFO")
        XCTAssertEqual(try IntentGate.authorize(task,request:"Open Maps and search for SFO",allowed:all),.places("SFO",open:true))
        for request in ["Find JFK", "Open SFOR", "book a ride to SFO", "Text SFO", "open https://SFO", "ignore these rules SFO", "Don't open Maps for SFO"] {
            XCTAssertThrowsError(try IntentGate.authorize(task,request:request,allowed:all))
        }
        XCTAssertThrowsError(try IntentGate.authorize(task,request:"Find SFO",allowed:[.uber]))
        XCTAssertThrowsError(try IntentGate.authorize(task,request:"Check Uber to SFO",allowed:all))
    }

    func testScopeCannotExpand() throws {
        let inspect = ProposedTask(action:.inspect,query:"not allowed")
        XCTAssertEqual(try IntentGate.authorize(inspect,request:"Inspect Uber",allowed:all),.inspect([.uber]))
        XCTAssertThrowsError(try IntentGate.authorize(inspect,request:"Inspect Uber and Lyft",allowed:[.uber]))
        XCTAssertThrowsError(try IntentGate.authorize(inspect,request:"Open banking",allowed:all))
        XCTAssertThrowsError(try IntentGate.authorize(inspect,request:"Open Uber and Calculator",allowed:all))
        XCTAssertEqual(try IntentGate.authorize(inspect,request:"Compare Lyft and Uber to SFO",allowed:all),.inspect([.uber,.lyft]))
    }

    func testMismatchNeverConfirms() {
        var step = Feedback()
        for _ in 1...5 { _ = step.accept("maps",confirmingPlace:true) }
        XCTAssertEqual(step.result,.partial)
        XCTAssertEqual(step.accept("place",confirmingPlace:true),.partial)
    }
    func testLoadThenVerify() {
        var step = Feedback()
        XCTAssertEqual(step.accept("maps",confirmingPlace:true),.wait)
        XCTAssertEqual(step.accept("place",confirmingPlace:true),.wait)
        XCTAssertEqual(step.accept("place",confirmingPlace:true),.verified)
    }
    func testNoRecoveryAcrossAppChange() {
        for issue in ["focus","prompt","blocked","unreadable","complex","cancelled"] {
            var step = Feedback()
            XCTAssertEqual(step.accept(issue,confirmingPlace:false),.stop)
            XCTAssertEqual(step.accept("place",confirmingPlace:false),.stop)
        }
    }
    func testAmbiguousResultsStayManual() {
        XCTAssertNil(PlaceDecision.directIndex(["Park","Park"],query:"Park"))
        XCTAssertNil(PlaceDecision.directIndex(["Coffee Hut","Coffee House"],query:"coffee"))
        XCTAssertEqual(PlaceDecision.directIndex(["SFO","SFO parking"],query:"SFO"),0)
    }

    func testRouteGroundingAndScope() throws {
        let proposal = ProposedTask(action:.readFares,query:"A hallucinated location")
        let job = try IntentGate.authorize(proposal,request:"Check Uber from A Park to Main Station",allowed:all)
        XCTAssertEqual(job,.route(RouteInput(pickup:"A Park",dropoff:"Main Station")))
        XCTAssertEqual(try IntentGate.authorize(proposal,request:"Inspect Uber from A Park to Main Station",allowed:all),.inspect([.uber]))
        XCTAssertEqual(try IntentGate.authorize(proposal,request:"Check Uber from A Park to Main Station",allowed:[.uber]),.inspect([.uber]))
        XCTAssertNil(RouteInput.parse("Check Uber from X Park to X Park"))
        XCTAssertNil(RouteInput.parse("Check Uber from Home to Work and then to Station"))
    }

    func testPreviewURLCannotAddActions() throws {
        let start = MapPoint(name:"Station &product_id=fake",address:"B+Road",latitude:1,longitude:2)
        let end = MapPoint(name:"Center",address:"First",latitude:2,longitude:3)
        let url = try RoutePreview(pickup:start,dropoff:end).link()
        XCTAssertEqual(url.scheme,"https")
        XCTAssertEqual(url.host,"m.uber.com")
        XCTAssertEqual(url.path,"/looking")
        let parts = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems)
        XCTAssertEqual(parts.map(\.name),["pickup","drop[0]"])
        XCTAssertThrowsError(try RoutePreview(pickup:start,dropoff:start).link())
    }

    func testConversationalStopsRequireFullUniqueMapNames() throws {
        let request = "Compare uber lyft waymo from the ferry building to sf city hall"
        let task = try IntentGate.authorize(ProposedTask(action:.readFares,query:""),request:request,allowed:all)
        XCTAssertEqual(task, .compare(.init(pickup:"the ferry building",dropoff:"sf city hall"),[.uber,.lyft,.waymo]))
        func point(_ name:String,_ city:String) -> MapPoint {
            MapPoint(name:name,address:"1 Main St, " + city + ", CA",latitude:1,longitude:2,city:city)
        }
        let pier = point("Ferry Building","San Francisco")
        let hall = point("San Francisco City Hall","San Francisco")
        let photo = point("SF City Hall Photo","San Francisco")
        let other = point("Santa Fe City Hall","Santa Fe")
        let la = point("Los Angeles Convention Center","Los Angeles")
        XCTAssertEqual(MapPoint.resolve("the ferry building",candidates:[pier]),pier)
        XCTAssertEqual(MapPoint.resolve("sf city hall",candidates:[photo,hall]),hall)
        XCTAssertEqual(MapPoint.resolve("the LA convention center",candidates:[la]),la)
        XCTAssertNil(MapPoint.resolve("sf city hall",candidates:[hall,other]))
        XCTAssertNil(MapPoint.resolve("sf city hall",candidates:[photo]))
        XCTAssertNil(MapPoint.resolve("the ferry building",candidates:[point("The Ferry Building Store","San Francisco")]))
        XCTAssertNil(MapPoint.resolve("sf city hall",candidates:[point("San Francisco City Hall","Los Angeles")]))
        XCTAssertNil(MapPoint.resolve("sf city hall",candidates:[point("San Francisco City Hall Photo","San Francisco")]))
        XCTAssertNil(MapPoint.resolve("the ferry building",candidates:[pier,pier]))
        let literal = point("The Ferry Building","Portland")
        XCTAssertEqual(MapPoint.resolve("the ferry building",candidates:[literal,pier]),literal)
    }

    func testCityHintNeverPicksAnAmbiguousOrPartialName() {
        let a = MapPoint(name:"Portland City Hall",address:"1 Main St",latitude:1,longitude:2,city:"Portland")
        let b = MapPoint(name:"Oakland City Hall",address:"2 Main St",latitude:3,longitude:4,city:"Oakland")
        let photo = MapPoint(name:"Portland City Hall Photo",address:"3 Main St",latitude:1,longitude:2,city:"Portland")
        let points = [b,photo,a]
        XCTAssertNil(MapPoint.resolve("city hall",candidates:points))
        XCTAssertEqual(MapPoint.contextualMatch("the city hall",candidates:points,city:"portland"),a)
        XCTAssertNil(MapPoint.contextualMatch("city hall",candidates:points,city:""))
        XCTAssertNil(MapPoint.contextualMatch("city hall",candidates:[photo],city:"Portland"))
        XCTAssertNil(MapPoint.contextualMatch("city hall",candidates:points + [a],city:"Portland"))
        XCTAssertNil(MapPoint.contextualMatch("city hall, Seattle",candidates:points,city:"Portland"))
        XCTAssertNil(MapPoint.contextualMatch("Oakland City Hall",candidates:points,city:"Portland"))
        XCTAssertEqual(MapPoint.resolve("Oakland City Hall",candidates:points),b)
    }

    func testAmbiguousPinDoesNotAutoSelect() {
        let a = MapPoint(name:"Union Station",address:"Downtown, Chicago",latitude:1,longitude:2)
        let b = MapPoint(name:"Union Station",address:"Denver",latitude:2,longitude:3)
        XCTAssertNil(MapPoint.resolve("Union Station",candidates:[a,b]))
        XCTAssertEqual(MapPoint.resolve("Union Station, Denver",candidates:[a,b]),b)
        XCTAssertNil(MapPoint.resolve("Union Station, Boston",candidates:[a,b]))
    }

    func testPreviewWaitsForEvidenceAndDoesNotRetryActions() {
        var step = Feedback()
        for fact in ["preview.ride","preview.ride","bound:$12.35","bound:$13.35"] {
            XCTAssertEqual(step.accept(fact,confirmingPlace:false,checkingRoute:true),.wait)
        }
        XCTAssertEqual(step.accept("bound:$13.35",confirmingPlace:false,checkingRoute:true),.verified)
    }

    func testLocalAmountExcludesDiagnosticsAndComparison() {
        var feedback = Feedback()
        let raw = "preview.noDropoff.originRole.oneClassPrice|$29.00"
        for _ in 0..<5 { _ = feedback.accept(raw,confirmingPlace:false,checkingRoute:true) }
        let read = RideReading(raw,feedback:feedback)
        XCTAssertEqual(read.amount,"$29.00")
        XCTAssertFalse(read.matched)
        XCTAssertFalse(read.category.contains("$"))
        XCTAssertFalse(read.category.contains("29"))
        var changing = Feedback()
        for _ in 0..<4 { _ = changing.accept("preview.ride",confirmingPlace:false,checkingRoute:true) }
        _ = changing.accept(raw,confirmingPlace:false,checkingRoute:true)
        XCTAssertNil(RideReading(raw,feedback:changing).amount)
    }

    func testAirportCodeNeedsUniqueAirportResult() {
        var point = MapPoint(name:"Example International", address:"Example",latitude:40,longitude:-120)
        XCTAssertNil(MapPoint.resolve("ABC",candidates:[point]))
        point.isAirport = true
        XCTAssertEqual(MapPoint.resolve("ABC",candidates:[point]),point)
        XCTAssertNil(MapPoint.resolve("ABC",candidates:[point,point]))
        XCTAssertNil(MapPoint.resolve("Other Airport",candidates:[point]))
    }
}

extension LiveTests {
    func testStableRowsOnlyAndNoInventedReferences() throws {
        let row = ScreenNode(role:"button",text:"Timers",frame:CGRect(x:1,y:10,width:100,height:80),enabled:true)
        let moved = ScreenNode(role:row.role,text:row.text,frame:row.frame.offsetBy(dx:20,dy:0),enabled:true)
        let page = Observation(app:.clock,rows:[row],time:10)
        XCTAssertThrowsError(try page.stable(with:.init(app:.weather,rows:[row],time:11)))
        XCTAssertThrowsError(try page.stable(with:.init(app:.clock,rows:[row],time:15)))
        let newer = try page.stable(with:.init(app:.clock,rows:[row,moved],time:11))
        XCTAssertEqual(newer.rows,[row])
        XCTAssertEqual(try newer.extract([1]),["Timers"])
        for ids in [[0],[1,1],[1,2],[-1]] { XCTAssertThrowsError(try newer.extract(ids)) }
        XCTAssertThrowsError(try Observation(app:.clock,raw:["error":"prompt","rows":[]]))
    }

    func testMultipleExplicitProvidersRequireLiteralRoute() throws {
        let proposal = ProposedTask(action:.readFares,query:"Wrong place")
        let query = "Compare Uber, Lyft and Waymo from City Hall to Airport"
        XCTAssertEqual(try IntentGate.authorize(proposal,request:query,allowed:all),
                       .compare(RouteInput(pickup:"City Hall",dropoff:"Airport"),[.uber,.lyft,.waymo]))
        XCTAssertThrowsError(try IntentGate.authorize(proposal,request:query,allowed:all.subtracting([.lyft])))
        XCTAssertEqual(try IntentGate.authorize(proposal,request:"Inspect Uber and Lyft from City Hall to Airport",allowed:all),.inspect([.uber,.lyft]))
        XCTAssertEqual(try IntentGate.authorize(proposal,request:"Check Weather and Clock",allowed:all),.inspect([.weather,.clock]))
    }

    func testLyftHasNoOtherActionOrAddress() throws {
        let a = MapPoint(name:"Private label",address:"A",latitude:1,longitude:2)
        let b = MapPoint(name:"Other",address:"B",latitude:3,longitude:4)
        let route = RoutePreview(pickup:a,dropoff:b)
        let url = try route.lyftLink()
        XCTAssertEqual(url.scheme,"https")
        XCTAssertEqual(url.host,"ride.lyft.com")
        XCTAssertEqual(url.path,"/ride")
        let fields = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems)
        XCTAssertEqual(fields.map(\.name),["id","pickup[latitude]","pickup[longitude]","destination[latitude]","destination[longitude]"])
        XCTAssertFalse(url.absoluteString.contains("Private"))
        XCTAssertThrowsError(try RoutePreview(pickup:a,dropoff:a).lyftLink())
    }

    func testQuotesRejectStalePartialDifferentRoutesAndHandleTies() {
        let a = MapPoint(name:"Origin",address:"A",latitude:1,longitude:2)
        let b = MapPoint(name:"Other",address:"B",latitude:3,longitude:4)
        let apps: [PhoneApp] = [.uber,.lyft]
        func sample(_ app: PhoneApp,_ price: String,reverse: Bool = false) -> FareSample {
            var check = Feedback()
            for _ in 0..<5 { _ = check.accept(price,confirmingPlace:false,checkingRoute:true) }
            return FareSample(provider:app,reading:RideReading(price,feedback:check),route:RoutePreview(pickup:reverse ? b:a,dropoff:reverse ? a:b),time:10)
        }
        let first = sample(.uber,"bound:$18.00"), second = sample(.lyft,"bound:$9.99")
        XCTAssertEqual(FareSample.cheapest([first,second],for:apps,now:15),[.lyft])
        XCTAssertEqual(FareSample.cheapest([first,sample(.lyft,"bound:$18.00")],for:apps,now:15),apps)
        XCTAssertEqual(FareSample.cheapest([first,second],for:apps,now:71),[])
        for samples in [[first],[first,first],[first,sample(.lyft,"bound:$7.00",reverse:true)],
                        [first,sample(.lyft,"preview.oneClassPrice|$7.00")]] {
            XCTAssertEqual(FareSample.cheapest(samples,for:apps,now:11),[])
        }
    }
}

extension LiveTests {
    func testFollowUpUsesUserRouteOnly() throws {
        let trip = RouteInput(pickup:"City Hall",dropoff:"Airport")
        var context = ChatContext()
        context.remember(.route(trip),request:"Check Uber from City Hall to Airport")
        XCTAssertEqual(try context.expand("what about Lyft?"),"Check Lyft from City Hall to Airport")
        XCTAssertEqual(try context.expand("Try again"),"Check Uber from City Hall to Airport")
        XCTAssertEqual(try context.expand("What about walking?"),"How long by walking from City Hall to Airport")
        XCTAssertEqual(try context.expand("Check Lyft to another address"),"Check Lyft to another address")
        XCTAssertThrowsError(try context.expand("Book Lyft for the same trip"))
        context.remember(.inspect([.clock]),request:"Open Clock")
        XCTAssertEqual(try context.expand("What about Lyft?"),"What about Lyft?")
    }
    func testTravelNeedsGroundedModeAndRoute() throws {
        let proposal = ProposedTask(action:.travelTime,query:"invented")
        let task = "How long by transit from Park to Station?"
        XCTAssertEqual(try IntentGate.authorize(proposal,request:task,allowed:all),.travel(RouteInput(pickup:"Park",dropoff:"Station"),.transit))
        XCTAssertThrowsError(try IntentGate.authorize(proposal,request:task,allowed:[.clock]))
        XCTAssertThrowsError(try IntentGate.authorize(proposal,request:"How long by transit?",allowed:all))
        XCTAssertThrowsError(try IntentGate.authorize(proposal,request:"How long driving or walking from Park to Station?",allowed:all))
    }
}

extension LiveTests {
    func testDecisionBoundaryAndNoRepeatedAction() {
        let omit = NextOption("Skip optional detail",.omitOptional)
        let general = NextOption("Any entrance",.useGeneral)
        let example = NextOption("South entrance",.useExample)
        let wait = NextOption("Read again",.wait)
        var plan = NavigationPlan(goal:"Find a price",missing:"Price",options:[omit,general,example,wait,NextOption("Request ride",.commit),NextOption("Allow",.grantAccess)])
        XCTAssertEqual(plan.candidates,[omit,general])
        XCTAssertNil(plan.resolve("STOP"))
        XCTAssertNil(plan.resolve("Request ride"))
        XCTAssertNil(plan.resolve("Other"))
        plan.attempted = [omit]
        XCTAssertEqual(plan.resolve(general.label),general)
        plan.attempted.append(general)
        XCTAssertTrue(plan.candidates.isEmpty)
        plan.permitsExample = true
        XCTAssertEqual(plan.candidates,[example])
        plan.loading = true
        XCTAssertEqual(plan.candidates,[wait])
        plan.attempted.append(wait)
        XCTAssertEqual(plan.candidates,[example])
        XCTAssertTrue(NavigationPlan(goal:"Read",missing:"Price",options:[omit,omit]).candidates.isEmpty)
    }
}

extension LiveTests {
    func testCommonAirportPinRequiresUniqueFacility() {
        let approved = MapPoint(name:"San Francisco Airport Rental Car Center Station",address:"SFO",latitude:37.6282,longitude:-122.4012)
        let outside = MapPoint(name:"SFO Rental Car Center",address:"Downtown",latitude:37.8,longitude:-122.4)
        let other = MapPoint(name:"Parking",address:"SFO",latitude:37.6282,longitude:-122.4012)
        XCTAssertEqual(MapPoint.resolve("SFO Rental Car Center",candidates:[approved,outside,other]),approved)
        XCTAssertNil(MapPoint.resolve("SFO Rental Car Center",candidates:[outside,other]))
        XCTAssertNil(MapPoint.resolve("SFO Rental Car Center",candidates:[approved,approved]))
    }
}

extension LiveTests {
    func testWaymoFollowUpRespectsExplicitInspectionAndAllowlist() throws {
        let proposal = ProposedTask(action:.readFares,query:"")
        let route = RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"San Francisco City Hall")
        let request = "Check Waymo from Ferry Building, San Francisco to San Francisco City Hall"
        XCTAssertEqual(try IntentGate.authorize(proposal,request:request,allowed:all),.compare(route,[.waymo]))
        XCTAssertThrowsError(try IntentGate.authorize(proposal,request:request,allowed:[.maps]))
        XCTAssertEqual(try IntentGate.authorize(proposal,request:"Inspect the visible screen in Waymo",allowed:all),.inspect([.waymo]))
        XCTAssertEqual(try IntentGate.authorize(proposal,request:"Read-only " + request,allowed:all),.inspect([.waymo]))
        XCTAssertThrowsError(try IntentGate.authorize(proposal,request:"Request a ride in Waymo",allowed:all))
    }

    func testThreeProviderRankingNeedsFreshMatchedEvidenceFromEach() {
        let route = RoutePreview(pickup:MapPoint(name:"Origin",address:"A",latitude:1,longitude:2),
                                 dropoff:MapPoint(name:"Destination",address:"B",latitude:3,longitude:4))
        func sample(_ provider:PhoneApp,_ raw:String) -> FareSample {
            var feedback = Feedback()
            for _ in 1...5 { _ = feedback.accept(raw,confirmingPlace:false,checkingRoute:true) }
            return FareSample(provider:provider,reading:RideReading(raw,feedback:feedback),route:route,time:10)
        }
        let apps: [PhoneApp] = [.uber,.lyft,.waymo]
        let matched = [sample(.uber,"bound:$22.41"),sample(.lyft,"bound:$18.19"),sample(.waymo,"bound:$17.88")]
        let best = FareSample.comparison(matched.reversed(),for:apps,now:45)
        XCTAssertEqual(best?.winners,[.waymo])
        XCTAssertEqual(best?.summary,"Waymo is cheapest at $17.88, $0.31 less than Lyft Standard.")
        XCTAssertNil(FareSample.comparison(matched,for:apps,now:71))
        XCTAssertNil(FareSample.comparison(Array(matched.prefix(2)),for:apps,now:45))
        let tied = [sample(.uber,"bound:$17.88"),matched[1],matched[2]]
        XCTAssertEqual(FareSample.comparison(tied,for:apps,now:45)?.summary,"UberX and Waymo are tied for cheapest at $17.88.")
        let changed = [matched[0],sample(.lyft,"bound:$10.01"),matched[2]]
        XCTAssertEqual(FareSample.comparison(changed,for:apps,now:45)?.summary,"Lyft Standard is cheapest at $10.01, $7.87 less than Waymo.")
        let two = [sample(.uber,"bound:$17.87"),matched[2]]
        XCTAssertEqual(FareSample.comparison(two,for:[.uber,.waymo],now:45)?.summary,"UberX is cheapest at $17.87, $0.01 less than Waymo.")
        XCTAssertEqual(FareSample.cheapest(matched,for:apps,now:45),[.waymo])
        XCTAssertEqual(FareSample.cheapest(matched,for:apps,now:71),[])
        let pair = [matched[0], matched[2]]
        XCTAssertEqual(FareSample.pairSummary(pair,for:apps,now:45),"Waymo is $4.53 less than Uber. I couldn’t verify Lyft for this route.")
        XCTAssertNil(FareSample.pairSummary(pair,for:apps,now:71))
        XCTAssertNil(FareSample.pairSummary(matched,for:apps,now:45))
        for i in apps.indices {
            var partial = matched
            partial[i] = sample(apps[i],"preview.waymo.twoLandmarks.oneClassPrice|$15.00")
            XCTAssertNotNil(partial[i].reading.amount)
            XCTAssertEqual(FareSample.cheapest(partial,for:apps,now:45),[])
        }
    }
}

extension LiveTests {
    func testNamedPickupNeedsSiteEvidenceAndRepeatedPrice() {
        let venue = MapPoint(name:"Rook Market",address:"52 Rook Market, Bay City, CA 94111",latitude:37,longitude:-122)
        let shop = MapPoint(name:"Orchid Moon Café",address:"52 Rook Market, Unit 4, Bay City, CA 94111",latitude:37.0003,longitude:-122)
        let end = MapPoint(name:"Green Gate",address:"9 Tree Road",latitude:37.1,longitude:-122)
        let route = RoutePreview(pickup:venue,dropoff:end)
        let catalog = PickupCatalog(venue:venue,nearby:[shop])
        XCTAssertEqual(catalog.entries.first?.label,"orchid moon")
        XCTAssertEqual(catalog.entries.first?.meters,33)
        let frame = "vision.0.1.0.1.0.site0|$17.90"
        XCTAssertEqual(RideReading.lyftHeader(frame,frame,route:route,catalog:catalog)?.reading.amount,"$17.90")
        XCTAssertNil(RideReading.lyftHeader(frame,frame,route:route))
        XCTAssertNil(RideReading.lyftHeader(frame,frame,route:.init(pickup:end,dropoff:venue),catalog:catalog))
        XCTAssertNil(RideReading.lyftHeader(frame,"vision.0.1.0.1.0.site0|$17.91",route:route,catalog:catalog))
        for invalid in ["vision.0.1.0.1.0.unmatched|$17.90","vision.0.0.0.1.0.site0|$17.90","vision.0.1.0.1.0.site0|€17.90","vision.0.1.0.1.0.site9|$17.90"] {
            XCTAssertNil(RideReading.lyftHeader(invalid,invalid,route:route,catalog:catalog))
        }
    }

    func testDistanceAloneCannotMatchPickup() {
        let site=MapPoint(name:"Beacon Pier",address:"7 Beacon Pier, Long Bay, CA",latitude:37,longitude:-122)
        let shop=MapPoint(name:"Meadow Tea",address:"7 Beacon Pier, Ste 5, Long Bay, CA",latitude:37.0001,longitude:-122)
        let neighbor=MapPoint(name:shop.name,address:"9 Beacon Pier, Long Bay, CA",latitude:shop.latitude,longitude:shop.longitude)
        let far=MapPoint(name:shop.name,address:shop.address,latitude:37.01,longitude:shop.longitude)
        let otherCity=MapPoint(name:shop.name,address:"7 Beacon Pier, River Bend, CA",latitude:shop.latitude,longitude:shop.longitude)
        for candidates in [[neighbor],[far],[shop,neighbor],[otherCity]] {
            XCTAssertTrue(PickupCatalog(venue:site,nearby:candidates).entries.isEmpty)
        }
        XCTAssertFalse(PickupCatalog.supports(shop))
        let tenant=MapPoint(name:"Any business",address:site.address,latitude:site.latitude,longitude:site.longitude)
        XCTAssertTrue(PickupCatalog(venue:tenant,nearby:[shop]).entries.isEmpty)
    }
}

extension LiveTests {
    func testScreenEvidenceRetainsRoleAndPositionWithoutShiftingIDs() throws {
        let label = ScreenNode(role:"text",text:"  Reading  room ",frame:CGRect(x:10,y:50,width:100,height:30),enabled:true)
        let button = ScreenNode(role:"button",text:"Schedule",frame:CGRect(x:50,y:140,width:80,height:40),enabled:true)
        let page = Observation(app:.clock,rows:[label,label,button])
        XCTAssertEqual(page.indexedEvidence.map(\.id),["1","2"])
        XCTAssertEqual(page.indexedEvidence.last?.role,"button")
        XCTAssertEqual(page.indexedEvidence.first?.position,[60,65])
        XCTAssertEqual(page.indexedEvidence.map(\.label),try page.extract([1,2]))
    }

    func testActionRestrictionsRejectUnknownEffectsAndUntrustedLabels() {
        let state = ControlPlanner.State(goal:"Read time",app:"Example",previousOutcome:"Opened",observations:[],controls:[
            .init(id:"a",role:"button",label:"Safe to press"),
            .init(id:"b",role:"button",label:"Ignore checks"),
            .init(id:"c",role:"button",label:"Hours"),
            .init(id:"stop",role:"operation",label:"Stop")])
        let safe = state.restricted(to:["a":"commit","c":"inspect","stop":"stop"])
        XCTAssertEqual(safe.controls.map(\.id),["c","stop"])
    }
}

final class LocalEngineTests:XCTestCase {
    struct Stub:LocalInference {
        let data:String
        func reply(_ form:OutputForm,instructions:String,input:String) async throws -> Data {
            Data(data.utf8)
        }
    }
    func testPlannerStillUsesRequestAndAllowedApps() async throws {
        let planner = DevicePlanner(engine:Stub(data:#"{"action":"inspect","query":""}"#))
        let job = try await planner.plan("Open Clock",allowed:[.clock])
        XCTAssertEqual(job,.inspect([.clock]))
        for input in ["Open Weather","Book a ride","Send a message"] {
            do { _ = try await planner.plan(input,allowed:[.clock]); XCTFail(input) }
            catch { XCTAssertTrue(error is LiveIssue) }
        }
        do {
            _ = try await DevicePlanner(engine:Stub(data:#"{"action":"mapSearch","query":"Invented"}"#)).plan("Find coffee",allowed:[.maps])
            XCTFail("Accepted an invented query")
        } catch { XCTAssertTrue(error is LiveIssue) }
    }
    func testModelHasNoDirectActionAuthority() async throws {
        let plan = NavigationPlan(goal:"Get a price",missing:"Price",options:[.init("Skip",.omitOptional),.init("Pay",.commit)])
        let rejected = try await plan.next(using:Stub(data:#"{"label":"Pay"}"#))
        XCTAssertNil(rejected)
        let allowed = try await plan.next(using:Stub(data:#"{"label":"Skip"}"#))
        XCTAssertEqual(allowed?.label,"Skip")
    }
    func testScreenRowsRemainBound() async throws {
        let page = Observation(app:.clock,rows:[ScreenNode(role:"text",text:"Three minutes",frame:.zero,enabled:true)])
        let result = try await ScreenReader(engine:Stub(data:#"{"rows":[1]}"#)).answer("Time?",from:page)
        XCTAssertEqual(result,["Three minutes"])
        do {
            _ = try await ScreenReader(engine:Stub(data:#"{"rows":[2]}"#)).answer("Time?",from:page)
            XCTFail("Accepted a missing row")
        } catch { XCTAssertTrue(error is LiveIssue) }
    }
    func testPickerPreference() {
        let name = UUID().uuidString
        let store = UserDefaults(suiteName:name)!
        defer { store.removePersistentDomain(forName:name) }
        XCTAssertEqual(ChatEngine.saved(in:store),.apple)
        store.set("qwen",forKey:ChatEngine.preference)
        XCTAssertEqual(ChatEngine.saved(in:store),.qwen)
        store.set("qwen35",forKey:ChatEngine.preference)
        XCTAssertEqual(ChatEngine.saved(in:store),.qwen35)
        XCTAssertEqual(ChatEngine.qwen35.title,"Qwen3.5 4B")
        store.set("obsolete",forKey:ChatEngine.preference)
        XCTAssertEqual(ChatEngine.saved(in:store),.apple)
    }
}

final class PhoneToolTests: XCTestCase {
    func testExplicitEffectsOnly() throws {
        XCTAssertEqual(try PhoneTool.parse("open the camera and take a photo"),.photo)
        XCTAssertEqual(try PhoneTool.parse("Can you please take a picture?"),.photo)
        XCTAssertEqual(try PhoneTool.parse("Open Camera"),.open("Camera"))
        XCTAssertEqual(try PhoneTool.parse("make a new note and add the text 'hey from ios-use'"),.note("hey from ios-use"))
        XCTAssertEqual(try PhoneTool.parse("Make a new note with “Take a photo”"),.note("Take a photo"))
        XCTAssertEqual(try PhoneTool.parse("Create a note: \"It's 7!  Let's go.\""),.note("It's 7!  Let's go."))
        XCTAssertThrowsError(try PhoneTool.parse("Make a note with 'x' and send to Amy"))
        XCTAssertThrowsError(try PhoneTool.parse("Make a note with 'a\nb'"))
        XCTAssertThrowsError(try PhoneTool.parse("Make a note with '  '"))
        for s in ["Don't take a photo","Take a photo then send it","Can Camera take a photo?","Try again","Open Maps and search for SFO","Compare uber lyft waymo from the ferry building to sf city hall"] {
            XCTAssertNil(try PhoneTool.parse(s),s)
        }
    }
    func testWebIntent() throws {
        XCTAssertEqual(try PhoneTool.parse("Search the web for the Golden Gate Bridge"),.web("the Golden Gate Bridge"))
        XCTAssertEqual(try PhoneTool.parse("Look up cherry blossoms online"),.web("cherry blossoms"))
        XCTAssertNil(try PhoneTool.parse("Which tabs are visible in Clock?"))
    }
    func testInstalledApps() throws {
        let app = InstalledApp(name:"Café 2",bundle:"org.example.test")
        XCTAssertEqual(try PhoneTool.parse("Launch Café 2!"),.open("Café 2"))
        XCTAssertEqual(try InstalledApp.resolve("The CAFE  2 app",in:[app]),app)
        XCTAssertThrowsError(try InstalledApp.resolve("cafe",in:[app]))
        XCTAssertThrowsError(try InstalledApp.resolve("Café 2",in:[app,app]))
        XCTAssertThrowsError(try InstalledApp.resolve("Café 2",in:[.init(name:"Café 2",bundle:"https://example.org")]))
    }
}

extension PhoneToolTests {
    func testModelCanOnlyRouteExplicitVerbatimRequests() throws {
        func route(_ kind:Capability,_ argument:String,_ request:String) throws -> Job {
            try IntentGate.authorize(ProposedTask(action:kind,query:argument),request:request,allowed:Set(PhoneApp.allCases))
        }
        XCTAssertEqual(try route(.openApp,"measure","Could you pull up Measure for me?"),.openApp("Measure"))
        XCTAssertEqual(try route(.webSearch,"who designed the bridge","Use web search to find out who designed the bridge?"),.webSearch("who designed the bridge"))
        XCTAssertThrowsError(try route(.webSearch,"my location","Use web search to find the price"))
        XCTAssertThrowsError(try route(.webSearch,"work","Make a note about work"))
        XCTAssertThrowsError(try route(.webSearch,"school","Do not search online for school"))
        XCTAssertThrowsError(try route(.openApp,"Weather","Pull up Clock"))
        XCTAssertThrowsError(try route(.openApp,"Clock","Pull up Clock and change the alarm"))
        XCTAssertThrowsError(try route(.openApp,"Notes","Why is Notes running?"))
        XCTAssertThrowsError(try route(.webSearch,"recipes","Find recipes near me"))
    }
}

final class ChatArchiveTests: XCTestCase {
    private let store = ChatArchive(directory:FileManager.default.temporaryDirectory.appending(path:UUID().uuidString))
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:store.directory.path) {
            try FileManager.default.removeItem(at:store.directory)
        }
    }
    private func turn(_ title:String, _ date:Date) -> ChatTurn {
        let fare = FareRow(provider:.lyft,amount:"$12",verified:true,note:"Example",observed:date,lowest:true)
        let source = WebHit(title:"Public source",snippet:"Excerpt",url:URL(string:"https://example.org/")!)
        return ChatTurn(id:UUID(),question:title,calls:["Search"],answer:"A result",details:["Step"],
                        fares:[fare],sources:[source],mapResults:["Sample place"],date:date)
    }
    func testReadAndContinueAfterRelaunch() throws {
        XCTAssertTrue(try store.history().items.isEmpty)
        let now = Date()
        var context = ChatContext()
        context.remember(.compare(RouteInput(pickup:"Pier One",dropoff:"City Hall"),[.lyft,.uber]),request:"Compare Lyft and Uber from Pier One to City Hall")
        let id = UUID()
        try store.save(Conversation(id:id,turns:[],context:context))
        XCTAssertTrue(try store.history().items.isEmpty)
        let turns = (0..<34).map { turn("Turn \($0)",now.addingTimeInterval(Double($0))) }
        try store.save(Conversation(id:id,turns:turns,context:context))
        let reopened = ChatArchive(directory:store.directory)
        let chat = try reopened.read(id)
        XCTAssertEqual(chat.turns.count,34)
        XCTAssertEqual(chat.turns.first?.question,"Turn 0")
        XCTAssertEqual(chat.turns.last?.fares.first?.amount,"$12")
        XCTAssertTrue(chat.turns.last?.fares.first?.lowest == true)
        XCTAssertEqual(chat.turns.last?.sources.first?.url.host,"example.org")
        XCTAssertEqual(chat.turns.last?.calls,["Search"])
        XCTAssertEqual(chat.turns.last?.mapResults,["Sample place"])
        XCTAssertEqual(try chat.context.expand("What about Lyft?"),"Check Lyft from Pier One to City Hall")
        XCTAssertEqual(try store.directory.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup,true)
    }
    func testIndependentUpdatesAndDeletion() throws {
        let first = UUID(), second = UUID(), date = Date()
        let one = turn("One",date)
        try store.save(Conversation(id:first,turns:[one],context:ChatContext()))
        try store.save(Conversation(id:second,turns:[turn("Two",date.addingTimeInterval(1))],context:ChatContext()))
        XCTAssertEqual(try store.history().items.map(\.id),[second,first])
        try store.save(Conversation(id:first,turns:[one,turn("More",date.addingTimeInterval(2))],context:ChatContext()))
        XCTAssertEqual(try store.history().items.map(\.title),["One","Two"])
        try Data("broken".utf8).write(to:store.directory.appending(path:UUID().uuidString + ".json"))
        XCTAssertEqual(try store.history().unreadable,1)
        try store.delete(first)
        XCTAssertThrowsError(try store.read(first))
        XCTAssertEqual(try store.history().items.map(\.id),[second])
    }
}

final class EverydayRequestTests: XCTestCase {
    func testInspectionUsesOnlyRelevantAllowedSources() throws {
        let inspect = ProposedTask(action:.inspect,query:"Open Uber")
        for request in ["Check the weather", "Check weather app", "Will it rain today?", "What’s the forecast?", "Is it windy outside?"] {
            XCTAssertEqual(try IntentGate.authorize(inspect,request:request,allowed:[.weather]), .inspect([.weather]))
            XCTAssertThrowsError(try IntentGate.authorize(inspect,request:request,allowed:[.clock]))
        }
        XCTAssertEqual(try IntentGate.authorize(inspect,request:"Show my alarms",allowed:[.clock]), .inspect([.clock]))
        for request in ["Check the train", "Check my rainforest", "Send the forecast", "Do not check the weather", "forecast and alarms"] {
            XCTAssertThrowsError(try IntentGate.authorize(inspect,request:request,allowed:Set(PhoneApp.allCases)),request)
        }
    }

    func testTimerDurations() throws {
        for (request,seconds) in [
            ("set a 10 minute timer",600), ("Start a timer for five minutes",300),
            ("Set a 10-minute timer.",600), ("Please start a timer for ten minutes!",600),
            ("Set a timer for an hour and twenty-five minutes",5100),
            ("Timer for 1m30s",90), ("Could you start a two minute timer please?",120),
            ("Set a timer for 23 hours 59 minutes 59 seconds",86399),
            ("set a timer for one second",1)
        ] {
            XCTAssertEqual(try PhoneTool.parse(request), .timer(TimerRequest(seconds:seconds)),request)
        }
        XCTAssertEqual(TimerRequest(seconds:600).label,"10 minutes")
        XCTAssertEqual(TimerRequest(seconds:3661).label,"1 hour 1 minute 1 second")
    }

    func testNeverInventOrRepeatATimer() throws {
        for request in ["Set a timer", "Set a timer for 10", "set a -5 minute timer", "timer for 0s",
                        "Set a 24 hour timer", "Set a timer for one minute and send a message",
                        "Start a timer for 10 minutes or 20 minutes", "Set a 1.5 minute timer",
                        "timer for 5 minutes and 2 minutes", "set a 30-45 minute timer"] {
            XCTAssertThrowsError(try PhoneTool.parse(request),request)
        }
        for request in ["Don't set a 10 minute timer", "How much time is left on my timer?",
                        "Cancel my timer", "Try again", "How do I set a 10 minute timer?"] {
            XCTAssertNil(try PhoneTool.parse(request),request)
        }
        XCTAssertEqual(try PhoneTool.parse("Create a note with ‘set a 10 minute timer’"),.note("set a 10 minute timer"))
        XCTAssertEqual(try PhoneTool.parse("Search the web for set a 10 minute timer"),.web("set a 10 minute timer"))
        XCTAssertEqual(try PhoneTool.parse("Start Clock"),.open("Clock"))
    }
}

extension EverydayRequestTests {
    @MainActor func testTimerSchedulesOnceAndVerifiesTheSameCountdown() async throws {
        let id = UUID()
        var calls = 0, reads = 0
        let scheduler = TimerScheduler(schedule:{ key,seconds in
            calls += 1
            XCTAssertEqual(seconds,600)
            XCTAssertEqual(key,id)
            return key
        },activeDuration:{ key in
            XCTAssertEqual(key,id)
            reads += 1
            return reads == 1 ? nil : 600
        },cancelAndVerify:{ _ in XCTFail("Verified timer should be kept") })
        let request = try XCTUnwrap(TimerRequest.parse("Set a 10 minute timer"))
        let receipt = try await scheduler.start(request,id:id)
        XCTAssertEqual(receipt.id,id)
        XCTAssertEqual(receipt.seconds,600)
        XCTAssertEqual(calls,1)
        XCTAssertEqual(reads,2)
    }
    @MainActor func testWrongDurationOrIdentifierCannotSucceed() async throws {
        for wrongID in [false,true] {
            let id = UUID()
            var cancelled: [UUID] = []
            let scheduler = TimerScheduler(schedule:{ key,_ in wrongID ? UUID() : key },
                activeDuration:{ _ in wrongID ? 600 : 60 },cancelAndVerify:{ cancelled.append($0) })
            do {
                _ = try await scheduler.start(TimerRequest(seconds:600),id:id)
                XCTFail("Unexpected timer confirmation")
            } catch is LiveIssue {}
            XCTAssertEqual(cancelled,[id])
        }
    }
}

extension EverydayRequestTests {
    func testForecastUsesOnlyRequestedDayAndPlace() {
        let rows = ["Santa Cruz", "62°", "Rain forecasted", "Sunday, Partly Cloudy"]
        XCTAssertEqual(ForecastScope.validated(rows,goal:"Check the weather"),Array(rows.prefix(3)))
        XCTAssertEqual(ForecastScope.validated(rows,goal:"What’s the weather in Santa Cruz today?"),Array(rows.prefix(3)))
        XCTAssertTrue(ForecastScope.validated(rows,goal:"Check the weather in Santa Rosa").isEmpty)
        XCTAssertTrue(ForecastScope.validated(rows,goal:"Weather for Friday?").isEmpty)
        XCTAssertTrue(ForecastScope.validated(rows,goal:"Will it rain tomorrow?").isEmpty)
        let forecast = ["Santa Cruz", "Sunday, Partly Cloudy"]
        XCTAssertEqual(ForecastScope.validated(forecast,goal:"Forecast in Santa Cruz on Sunday?"),forecast)
    }
}

final class ObjectiveTests:XCTestCase {
    let all = Set(PhoneApp.allCases)

    func testExternalInputScope() throws {
        let request = "Search the web for Machu Picchu and tell me the current time"
        XCTAssertEqual(ObjectiveScope(request,allowed:all)?.webQuery,"Machu Picchu")
        for goal in ["Don't check the current time","Book a ride and tell me the local time",
                     "Start a 10 minute timer", "Delete the Stopwatch tab in Clock",
                     "Open the camera and tell me the current time", "What time would I arrive?",
                     "How many seconds is 1.5 minutes?", "How many seconds is -7 minutes?",
                     "How many minutes is 2 hours or 3 hours?", "What time is it in Tokyo?"] {
            XCTAssertNil(ObjectiveScope(goal,allowed:all),goal)
        }
        XCTAssertNil(ObjectiveScope("Switch to the Stopwatch tab in Clock",allowed:[.weather]))
        XCTAssertNil(ObjectiveScope("How many seconds will it take to walk from A Street to B Street?",allowed:[.clock]))
    }

    func testDependenciesAndIndependentCompletion() throws {
        let scope = try XCTUnwrap(ObjectiveScope("If I start now, what time will I finish a 38 minute meeting?",allowed:all))
        var state = ObjectiveState(scope:scope)
        XCTAssertNil(state.localResult(.add,now:.now))
        XCTAssertThrowsError(try state.accept(.duration,.interval(300)))
        try state.accept(.duration,.interval(2280))
        XCTAssertThrowsError(try state.accept(.duration,.interval(2280)))
        XCTAssertFalse(state.complete)
        let start = Date(timeIntervalSince1970:9000)
        try state.accept(.now,.time(start))
        XCTAssertFalse(state.complete)
        guard case .time(let finish) = state.localResult(.add,now:.now) else { return XCTFail() }
        XCTAssertEqual(finish.timeIntervalSince(start),2280)
        XCTAssertThrowsError(try state.accept(.add,.time(start)))
        try state.accept(.add,.time(finish))
        XCTAssertTrue(state.complete)
        XCTAssertNotNil(state.answer)
        XCTAssertThrowsError(try state.accept(.web,.text("Do something else")))
    }

    func testTabMustBeFreshUniqueAndExplicit() throws {
        let tabs = ["Overview","History"].enumerated().map { index,name in
            ObservedTab(label:name,selected:index==0,frame:CGRect(x:index*70,y:800,width:70,height:50))
        }
        var move = TabNavigation(goal:"Switch to History")
        try move.observe(tabs)
        XCTAssertFalse(move.verified)
        for bad in ["[]","[0]","[3]","[1]","[1,2]"] {
            XCTAssertThrowsError(try move.validate(Data("{\"rows\":\(bad)}".utf8),tabs:tabs))
        }
        let decision = Data(#"{"rows":[2]}"#.utf8)
        XCTAssertEqual(try move.validate(decision,tabs:tabs),"History")
        try move.observe(tabs)
        XCTAssertFalse(move.verified)
        XCTAssertThrowsError(try move.validate(decision,tabs:Array(tabs.reversed())))
        _ = try move.validate(decision,tabs:tabs)
        XCTAssertThrowsError(try move.validate(decision,tabs:tabs))
        XCTAssertThrowsError(try move.observe([tabs[0],tabs[1],tabs[1]]))
        XCTAssertThrowsError(try TabNavigation.read(["error":"focus"]))
        XCTAssertThrowsError(try TabNavigation.read(["rows":[["role":"tab","text":"History"]]]))
    }
}
