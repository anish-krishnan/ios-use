import Foundation

extension QuoteClaim {
    fileprivate static func fields(image:Bool) -> [String:Any] {
        let text = ["type":"string"]
        let coordinate:[String:Any] = ["type":"integer","minimum":0,"maximum":1000]
        return ["product":text,"currency":text,"pickup":text,"dropoff":text,
                "access":["type":"string","enum":Access.allCases.map(\.rawValue)] as [String:Any],
                "uncertainties":["type":"array","items":text,"maxItems":4] as [String:Any],
                "region":["type":"array","items":coordinate,"maxItems":image ? 4 : 0] as [String:Any]]
    }

    // Same closed shape for tools, structured text and legacy JSON. A region
    // cites pixels on this screenshot and is never a dispatch target.
    static func parse(_ raw:Any?, image:Bool) -> Self? {
        guard let object = raw as? [String:Any], Set(object.keys) == Set(fields(image:image).keys),
              let data = try? JSONSerialization.data(withJSONObject:object),
              let claim = try? JSONDecoder().decode(Self.self,from:data),
              claim.validQuoteFields, image || claim.region.isEmpty else { return nil }
        return claim
    }
}

/// A single observation's vocabulary. Both strict transports return the same
/// proposal as the legacy JSON path. Only GeneralAgent can authorize a proposal.
struct SolActions {
    private typealias Object = [String:Any]
    private enum Action:String, CaseIterable {
        case tap, focus, type, replace_text, scroll, swipe, adjust_picker, back, wait, capture, ask, finish, finish_visual, stop

        var description:String {
            switch self {
            case .tap: return "Activate a marked tap, tab or authorized Start control."
            case .focus: return "Focus the marked location field."
            case .type: return "Fill an empty field with the approved value."
            case .replace_text: return "Replace the existing field contents with the requested text."
            case .scroll: return "Scroll in the direction specified by this control."
            case .swipe: return "Swipe in the direction specified by this control."
            case .adjust_picker: return "Set one picker to the requested integer."
            case .back: return "Go back using this control."
            case .wait: return "Get a fresh observation if loading or unclear."
            case .capture: return "Keep evidence before moving to another screen in this app."
            case .ask: return "Ask the user for a missing detail or decision."
            case .finish_visual: return "Report a visible fact that the accessibility rows cannot express. Never report an action or use for an unclear answer."
            case .finish: return "Finish this visit with evidence from the current observation."
            case .stop: return "Stop if unsafe or stuck."
            }
        }
    }

    let input:String
    private let preview:Bool, image:Bool, canFinish:Bool, canWait:Bool
    private let quoteObservation:String?, visualObservation:String?
    private let captureLimit:Int, sources:[String]
    private var rowNumbers = [String:Int]()
    private var targets = [Action:[String]]()
    private var evidence = [String]()
    private var pickerValues = [String:[Int]]()
    private var navigation = Set<String>()
    private static let invalid = LiveIssue("Sol returned an invalid action for this observation.")

    init(input:String) throws {
        guard var page = try JSONSerialization.jsonObject(with:Data(input.utf8)) as? Object,
              var rows = page["rows"] as? [Object], rows.count <= 100 else { throw Self.invalid }
        preview = page["preview"] as? Bool == true
        image = page["hasImage"] as? Bool == true
        if page["quoteRequest"] != nil {
            guard preview, let id = page["observation"] as? String, UUID(uuidString:id) != nil else { throw Self.invalid }
            quoteObservation = id
        } else { quoteObservation = nil }
        visualObservation = image && !preview ? page["observation"] as? String : nil
        canFinish = page.removeValue(forKey:"canFinish") as? Bool ?? true
        canWait = page.removeValue(forKey:"canWait") as? Bool ?? true
        captureLimit = min(6,page.removeValue(forKey:"captureLimit") as? Int ?? 6)
        sources = page["sources"] as? [String] ?? []

        // The local executor still uses indices. A model call from a prior
        // observation cannot address a new control in the same position.
        let prefix = String(UUID().uuidString.prefix(8)) + "-"
        for i in rows.indices {
            let row = rows[i]
            guard let number = row["id"] as? Int, number == i+1, let role = row["role"] as? String else { throw Self.invalid }
            let id = prefix + String(number)
            rowNumbers[id] = number
            rows[i]["id"] = id
            if role != "scroll" { evidence.append(id) }
            guard row["disabled"] as? Bool != true, row["selected"] as? Bool != true, row["unavailable"] == nil else { continue }
            let action:Action
            if let nav = row["navigation"] as? String {
                switch nav {
                case "tap","tab","startTimer": action = .tap
                case "scrollUp","scrollDown": action = .scroll
                case "swipeLeft","swipeRight": action = .swipe
                case "back": action = .back
                case "focus" where preview: action = .focus
                case "type" where preview: action = .type
                case "adjust" where !preview: action = .adjust_picker
                default: continue
                }
                if action != .adjust_picker { navigation.insert(id) }
            } else {
                guard !preview, let options = row["actions"] as? [String], options.count == 1,
                      let candidate = Action(rawValue:options[0]),
                      [.type,.replace_text,.tap,.adjust_picker].contains(candidate) else { continue }
                action = candidate
            }
            if action == .adjust_picker {
                let values = (row["desired"] as? Int).map { [$0] } ?? row["values"] as? [Int] ?? []
                guard !values.isEmpty else { continue }
                pickerValues[id] = values
            }
            targets[action,default:[]].append(id)
        }
        page["rows"] = rows
        self.input = String(decoding:try JSONSerialization.data(withJSONObject:page,options:.sortedKeys),as:UTF8.self)
    }

    private static func schema(_ properties:Object) -> Object {
        ["type":"object","properties":properties,"required":properties.keys.sorted(),"additionalProperties":false]
    }

    // Both tool parameters and the structured-output alternative use these
    // exact fields. Only ephemeral IDs and numbers enter the schema, never
    // untrusted labels or the user's text.
    private func fields(_ action:Action) -> Object? {
        switch action {
        case .stop: return [:]
        case .wait: return canWait ? [:] : nil
        case .ask: return ["question":["type":"string"]]
        case .finish_visual:
            guard canFinish, let visualObservation, UUID(uuidString:visualObservation) != nil else { return nil }
            return ["observation":["type":"string","enum":[visualObservation]] as Object,
                    "subject":["type":"string"],"value":["type":"string"],
                    "region":["type":"array","items":["type":"integer","minimum":0,"maximum":1000] as Object,
                              "minItems":4,"maxItems":4] as Object]
        case .finish,.capture:
            let imageOnly = action == .finish && preview && image
            guard imageOnly || !evidence.isEmpty else { return nil }
            if action == .finish {
                guard canFinish else { return nil }
            } else if preview || captureLimit < 1 { return nil }
            var item:Object = ["type":"string"]
            if !evidence.isEmpty { item["enum"] = evidence }
            let limit = action == .finish ? 6 : captureLimit
            let rows:Object = ["type":"array","items":item,"minItems":imageOnly ? 0 : 1,"maxItems":min(limit,evidence.count)]
            var properties:Object = ["rows":rows]
            if preview { properties["fare"] = ["type":"string"] }
            if let quoteObservation {
                properties["observation"] = ["type":"string","enum":[quoteObservation]] as Object
                properties["quote"] = Self.schema(QuoteClaim.fields(image:image))
            }
            return properties
        default:
            guard let ids = targets[action], !ids.isEmpty else { return nil }
            var fields:Object = ["element":["type":"string","enum":ids] as Object]
            if action == .adjust_picker {
                fields["value"] = ["type":"integer","enum":Set(pickerValues.values.joined()).sorted()] as Object
            } else if !preview && (action == .type || action == .replace_text) {
                fields["text"] = ["type":"string"]
            }
            return fields
        }
    }

    var tools:[[String:Any]] {
        Action.allCases.compactMap { action in
            guard let params = fields(action) else { return nil }
            return ["type":"function","name":action.rawValue,"strict":true,"parameters":Self.schema(params),
                    "description":action == .type && preview ? "Enter the already authorized location for this field." : action.description]
        }
    }

    var format:[String:Any] {
        let alternatives:[Object] = Action.allCases.compactMap { action in
            guard var params = fields(action) else { return nil }
            params["action"] = ["type":"string","enum":[action.rawValue]] as Object
            return Self.schema(params)
        }
        return ["type":"json_schema","name":"screen_action","strict":true,
                "schema":Self.schema(["decision":["anyOf":alternatives]])]
    }

    func proposal(name:String,arguments:Data) throws -> Data {
        guard let args = try JSONSerialization.jsonObject(with:arguments) as? Object else { throw Self.invalid }
        return try proposal(name,args)
    }

    func proposal(structured:Data) throws -> Data {
        guard let body = try JSONSerialization.jsonObject(with:structured) as? Object, body.count == 1,
              var args = body["decision"] as? Object, let name = args.removeValue(forKey:"action") as? String
        else { throw Self.invalid }
        return try proposal(name,args)
    }

    private func proposal(_ name:String,_ args:Object) throws -> Data {
        guard let action = Action(rawValue:name), let expected = fields(action),
              Set(args.keys) == Set(expected.keys) else { throw Self.invalid }
        var out:Object = ["action":name,"question":"","rows":[Int]()]
        switch action {
        case .wait,.stop: break
        case .finish_visual:
            guard args["observation"] as? String == visualObservation else { throw Self.invalid }
            out["observation"] = visualObservation
            out["visual"] = args.filter { $0.key != "observation" }
        case .ask:
            guard let question = args["question"] as? String else { throw Self.invalid }
            out["question"] = question
        case .finish,.capture:
            guard let ids = args["rows"] as? [String], Set(ids).count == ids.count,
                  ids.count <= (action == .capture ? captureLimit : 6), ids.allSatisfy(evidence.contains),
                  !ids.isEmpty || (preview && image) else { throw Self.invalid }
            out["rows"] = ids.compactMap { rowNumbers[$0] }
            if preview {
                guard let fare = args["fare"] as? String else { throw Self.invalid }
                out["fare"] = fare
            }
            if let quoteObservation {
                guard args["observation"] as? String == quoteObservation,
                      let claim = QuoteClaim.parse(args["quote"],image:image),
                      !ids.isEmpty || !claim.region.isEmpty else { throw Self.invalid }
                out["observation"] = quoteObservation
                out["quote"] = args["quote"]
            }
        default:
            guard let id = args["element"] as? String, targets[action]?.contains(id) == true,
                  let number = rowNumbers[id] else { throw Self.invalid }
            out["rows"] = [number]
            if navigation.contains(id) {
                out["action"] = "navigate"
            } else if action == .adjust_picker {
                guard let number = args["value"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let value = number as? Int, pickerValues[id]?.contains(value) == true else { throw Self.invalid }
                out["value"] = value
            } else if action == .type || action == .replace_text {
                guard let text = args["text"] as? String, sources.contains(text) else { throw Self.invalid }
                out["text"] = text
            }
        }
        return try JSONSerialization.data(withJSONObject:out,options:.sortedKeys)
    }
}
