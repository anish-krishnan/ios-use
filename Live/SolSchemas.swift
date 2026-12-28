import Foundation

// Only the transport sees the strict envelope. All modes feed the same
// SolPlan authorizer, label checks and tool-free final response validator.
enum SolSchemas {
    private typealias Schema = [String:Any]
    private typealias Fields = [String:Schema]

    private static func object(_ fields:Fields) -> Schema {
        ["type":"object","properties":fields,"required":fields.keys.sorted(),"additionalProperties":false]
    }
    private static func list(_ item:Schema) -> Schema { ["type":"array","items":item] }
    private static func values(_ labels:[String]) -> Schema { ["type":"string","enum":labels] }
    private static func optional(_ item:Schema) -> Schema { ["anyOf":[item,["type":"null"]]] }
    private static let string:Schema = ["type":"string"]
    private static let ids = list(["type":"integer"])

    static func orderedFormat(count:Int) -> [String:Any] {
        let citations:Schema = ["type":"array","items":["type":"integer","enum":Array(1...count)] as Schema,
                                "minItems":1,"maxItems":count]
        return ["type":"json_schema","name":"ordered_observations","strict":true,
                "schema":object(["outcome":values(["observed"]),"citations":citations,"introduction":string])]
    }

    static func orderedReply(_ data:Data) throws -> Data {
        struct Reply:Decodable { let outcome:String, citations:[Int], introduction:String }
        let value = try JSONDecoder().decode(Reply.self,from:data)
        let lines = value.citations.map { "[[\($0)]]" }
        let answer = ([value.introduction] + lines).joined(separator:"\n")
        return try JSONSerialization.data(withJSONObject:["outcome":value.outcome,
            "citations":value.citations,"answer":answer] as Schema)
    }

    // The root must be a closed object. A nested discriminated union
    // lets each tool request only its own arguments, including on resumption.
    private static func plans(ongoing:Bool) -> [String:Fields] {
        let strings = list(string)
        let flag:Schema = ["type":"boolean"]
        let mode = values(TravelMode.allCases.map(\.rawValue))
        let route = ["pickup":optional(string),"dropoff":optional(string),
                     "reuseRoute":optional(valuesForReuse)]
        var variants:[String:Fields] = [
            "explore":["query":string,"criteria":strings,"sources":strings],
            "inspect":["apps":strings],
            "openApp":["query":string],
            "webSearch":["query":string],
            "mapSearch":["query":string,"open":flag],
            "travelTime":route.merging(["mode":mode]) { _,new in new },
            "readFares":route.merging(["apps":strings]) { _,new in new },
            "faresFromHere":["dropoff":string,"apps":strings],
            "objective":route.merging(["mode":optional(mode),"duration":optional(string),
                "unit":optional(values(["seconds","minutes","hours"])),"local":flag,"future":flag]) { _,new in new },
            "timer":["query":string,"duration":string],
            "ask":["query":string],
            "unsupported":[:]
        ]
        if ongoing {
            variants["finish"] = ["support":ids]
        } else {
            variants["task"] = ["apps":strings,"criteria":strings,"sources":strings,"subjects":strings,
                "receipts":list(values(["screen","launched","timer","web","places","travel","time","preview"]))]
            variants["note"] = ["text":string]
            variants["photo"] = [:]
            variants["history"] = [:]
        }
        return variants
    }
    // A false flag is redundant on a new trip and could be mistaken for a
    // supplied route on a time-only calculation. Absence means no prior route.
    private static let valuesForReuse:Schema = ["type":"boolean","enum":[true]]

    static func format(_ form:OutputForm, instructions:String) -> [String:Any]? {
        let name:String, schema:Schema
        switch form {
        case .intent where instructions.hasPrefix(SolPlan.instructions):
            let ongoing = instructions.hasSuffix(SolPlan.continuation)
            name = ongoing ? "next_tool" : "task_intent"
            let options = plans(ongoing:ongoing).sorted { $0.key < $1.key }.map { action,fields in
                var properties = fields
                properties["action"] = values([action])
                properties["query"] = fields["query"] ?? values([""])
                return object(properties)
            }
            schema = object(["plan":["anyOf":options]])
        case .choice:
            name = "choice"
            schema = object(["label":string])
        case .finalResponse:
            name = "final_response"
            schema = object(["outcome":values(["verified","observed","partial","needsInput","unverified","blocked"]),
                             "citations":ids,"answer":string])
        default: return nil
        }
        return ["type":"json_schema","name":name,"strict":true,"schema":schema]
    }

    // Only unwrap a strict plan. A legacy JSON proposal must never enter
    // this path. Strip explicit nulls solely for declared nullable arguments.
    static func normalize(_ data:Data,form:OutputForm) throws -> Data {
        guard form == .intent else { return data }
        guard let envelope = try JSONSerialization.jsonObject(with:data) as? Schema, envelope.count == 1,
              let plan = envelope["plan"] as? Schema, let action = plan["action"] as? String,
              let fields = plans(ongoing:action == "finish")[action],
              Set(plan.keys) == Set(fields.keys).union(["action","query"]) else { throw IntentGate.unsupported }
        var result = plan
        for (key, value) in plan where value is NSNull {
            guard fields[key]?["anyOf"] != nil else { throw IntentGate.unsupported }
            result.removeValue(forKey:key)
        }
        return try JSONSerialization.data(withJSONObject:result)
    }
}
