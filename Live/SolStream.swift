import Foundation

// The stream describes one proposal. Only the completed response supplies a
// decision. Deltas and earlier item events can veto it, never authorize it.
enum SolStream {
    enum Output: Equatable {
        case text(String)
        case call(name:String,arguments:Data)
    }
    struct Result {
        let output:Output
        let inputTokens, outputTokens:Int?
    }
    enum Failure: Error, Equatable {
        case server(String?), malformed, incomplete, refused, ambiguous
    }

    private struct Event:Decodable {
        let type:String
        let response:Response?
        let item:Item?
        let part:Part?
        let output_index, content_index:Int?
        let item_id, name, delta, text, arguments, code:String?
        let error:Issue?
    }
    private struct Response:Decodable {
        let id, status:String?
        let output:[Item]?
        let usage:Usage?
        let error:Issue?
    }
    private struct Issue:Decodable { let code:String? }
    private struct Usage:Decodable { let input_tokens, output_tokens:Int? }
    private struct Part:Decodable { let type:String; let text:String? }
    private struct Item:Decodable {
        let type:String
        let id, status, role, name, call_id, arguments:String?
        let content:[Part]?

        func decision() throws -> Output {
            guard status == "completed" else { throw Failure.incomplete }
            switch type {
            case "message":
                if content?.contains(where:{ $0.type == "refusal" }) == true { throw Failure.refused }
                guard role == "assistant", let content, content.count == 1,
                      content[0].type == "output_text", let text = content[0].text,
                      !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw Failure.malformed }
                return .text(text)
            case "function_call":
                guard let name, !name.isEmpty, let call_id, !call_id.isEmpty,
                      let arguments, arguments.utf8.count <= 8192 else { throw Failure.malformed }
                let data = Data(arguments.utf8)
                guard (try? JSONSerialization.jsonObject(with:data)) is [String:Any] else { throw Failure.malformed }
                return .call(name:name,arguments:data)
            default: throw Failure.malformed
            }
        }
    }

    static func parse(_ data:Data) throws -> Result {
        guard data.count <= 4 * 1024 * 1024, let wire = String(data:data,encoding:.utf8) else { throw Failure.malformed }
        let decoder = JSONDecoder()
        var events = [Event]()
        var completed:Response?, ended = false, responseID:String?
        // An SSE event may use CRLF, comments and multiple data fields.
        let lines = wire.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        for frame in lines.components(separatedBy:"\n\n") {
            var fields = [Substring](), eventName:String?
            for line in frame.split(separator:"\n") {
                if line.hasPrefix(":") || line.hasPrefix("id:") || line.hasPrefix("retry:") { continue }
                guard let colon = line.firstIndex(of:":") else { throw Failure.malformed }
                var value = line[line.index(after:colon)...]
                if value.first == " " { value = value.dropFirst() }
                switch line[..<colon] {
                case "event": eventName = String(value)
                case "data": fields.append(value)
                default: throw Failure.malformed
                }
            }
            guard !fields.isEmpty else { continue }
            guard !ended else { throw Failure.ambiguous }
            let payload = fields.joined(separator:"\n")
            if payload == "[DONE]" { ended = true; continue }
            guard completed == nil else { throw Failure.ambiguous }
            guard let event = try? decoder.decode(Event.self,from:Data(payload.utf8)),
                  eventName == nil || eventName == "message" || eventName == event.type else { throw Failure.malformed }
            if let id = event.response?.id {
                guard responseID == nil || id == responseID else { throw Failure.ambiguous }
                responseID = id
            }
            switch event.type {
            case "error", "response.failed":
                throw Failure.server(event.response?.error?.code ?? event.error?.code ?? event.code)
            case "response.incomplete", "response.cancelled": throw Failure.incomplete
            case "response.refusal.delta", "response.refusal.done": throw Failure.refused
            case "response.completed":
                guard let response = event.response, response.status == "completed", response.error == nil
                else { throw Failure.incomplete }
                completed = response
            case "response.created", "response.queued", "response.in_progress":
                guard event.response?.output?.isEmpty != false else { throw Failure.ambiguous }
            case "response.metadata":
                // The authenticated endpoint may include metadata before or
                // after output_item.done. It never contributes a decision.
                guard event.item == nil, event.part == nil, event.delta == nil,
                      event.arguments == nil, event.response?.output?.isEmpty != false else { throw Failure.malformed }
            default: events.append(event)
            }
        }
        guard let completed, let items = completed.output else { throw Failure.incomplete }
        let candidates = items.indices.filter { items[$0].type != "reasoning" }
        guard candidates.count == 1, let index = candidates.first else { throw Failure.ambiguous }
        let item = items[index], output = try item.decision()
        try check(events,against:items,index:index,output:output)
        let value:Output
        if case .text(let text) = output { value = .text(text.trimmingCharacters(in:.whitespacesAndNewlines)) }
        else { value = output }
        return Result(output:value,inputTokens:completed.usage?.input_tokens,outputTokens:completed.usage?.output_tokens)
    }

    private static func check(_ events:[Event],against items:[Item],index:Int,output:Output) throws {
        let target = items[index], message = target.type == "message"
        let value:Data
        switch output {
        case .text(let text): value = Data(text.utf8)
        case .call(_,let data): value = data
        }
        var deltas = Data(), hasDelta = false, done = false, added = false, closed = false
        for event in events {
            if event.type.hasPrefix("response.reasoning") { continue }
            if event.item?.type == "reasoning" {
                guard let i = event.output_index, items.indices.contains(i), items[i].type == "reasoning",
                      items[i].id == event.item?.id else { throw Failure.ambiguous }
                continue
            }
            guard !closed, event.output_index == nil || event.output_index == index,
                  event.item_id == nil || event.item_id == target.id,
                  event.content_index == nil || event.content_index == 0 else { throw Failure.ambiguous }
            switch event.type {
            case "response.output_item.added", "response.output_item.done":
                guard let item = event.item, item.type == target.type, item.id == target.id,
                      item.call_id == target.call_id, item.name == target.name else { throw Failure.ambiguous }
                if item.content?.contains(where:{ $0.type == "refusal" }) == true { throw Failure.refused }
                if event.type == "response.output_item.added" {
                    guard !added else { throw Failure.ambiguous }
                    added = true
                } else {
                    guard try item.decision() == output else { throw Failure.malformed }
                    closed = true
                }
            case "response.content_part.added", "response.content_part.done":
                if event.part?.type == "refusal" { throw Failure.refused }
                guard message, event.part?.type == "output_text" else { throw Failure.malformed }
                if event.type == "response.content_part.done", event.part?.text.map({ Data($0.utf8) }) != value {
                    throw Failure.malformed
                }
            case "response.output_text.delta", "response.function_call_arguments.delta":
                guard !done, message == (event.type == "response.output_text.delta"),
                      let delta = event.delta else { throw Failure.malformed }
                hasDelta = true
                deltas.append(contentsOf:delta.utf8)
            case "response.output_text.done", "response.function_call_arguments.done":
                guard !done, message == (event.type == "response.output_text.done"),
                      event.name == nil || event.name == target.name,
                      let final = message ? event.text : event.arguments, Data(final.utf8) == value
                else { throw Failure.malformed }
                done = true
            default: throw Failure.malformed
            }
        }
        guard !hasDelta || deltas == value else { throw Failure.incomplete }
    }
}
