import XCTest

final class StreamTests:XCTestCase {
    private typealias JSON = [String:Any]
    private let args = #"{"element":17}"#
    private var call:JSON {
        ["id":"fc_1","type":"function_call","call_id":"call_1","name":"tap",
         "status":"completed","arguments":args]
    }
    private var message:JSON {
        ["id":"msg_1","type":"message","role":"assistant","status":"completed",
         "content":[["type":"output_text","text":" 52\n"]]]
    }
    private func final(_ items:[JSON],status:String = "completed") -> JSON {
        ["type":"response.completed","response":["id":"resp_1","status":status,"output":items,
           "usage":["input_tokens":23,"output_tokens":4]]]
    }
    private func wire(_ events:[JSON]) throws -> Data {
        var text = ": keepalive\r\n\r\n"
        for event in events {
            let data = try JSONSerialization.data(withJSONObject:event)
            text += "event: " + (event["type"] as? String ?? "") + "\r\ndata: " + String(decoding:data,as:UTF8.self) + "\r\n\r\n"
        }
        return Data(text.utf8)
    }
    private func rejected(_ events:[JSON],as failure:SolStream.Failure? = nil,
                          file:StaticString = #filePath,line:UInt = #line) throws {
        let data = try wire(events)
        XCTAssertThrowsError(try SolStream.parse(data),file:file,line:line) { error in
            if let failure { XCTAssertEqual(error as? SolStream.Failure,failure,file:file,line:line) }
        }
    }

    func testOneCompletedCallWithReasoningAndSplitArguments() throws {
        let reasoning:JSON = ["type":"reasoning","id":"rs_1","summary":[]]
        var adding = call
        adding["arguments"] = ""
        adding["status"] = "in_progress"
        let data = try wire([
            ["type":"response.created","response":["id":"resp_1","output":[]]],
            ["type":"response.metadata","metadata":["client":"test"]],
            ["type":"response.output_item.added","output_index":0,"item":reasoning],
            ["type":"response.reasoning_summary_text.delta","output_index":0,"delta":"Looking up"],
            ["type":"response.output_item.done","output_index":0,"item":reasoning],
            ["type":"response.output_item.added","output_index":1,"item":adding],
            ["type":"response.function_call_arguments.delta","item_id":"fc_1","output_index":1,"delta":#"{"element":"#],
            ["type":"response.function_call_arguments.delta","item_id":"fc_1","output_index":1,"delta":"17}"],
            ["type":"response.function_call_arguments.done","item_id":"fc_1","output_index":1,"name":"tap","arguments":args],
            ["type":"response.output_item.done","output_index":1,"item":call],
            ["type":"response.metadata","metadata":["client":"test"]],
            final([reasoning,call])
        ])
        let result = try SolStream.parse(data)
        XCTAssertEqual(result.output,.call(name:"tap",arguments:Data(args.utf8)))
        XCTAssertEqual(result.inputTokens,23)
        XCTAssertEqual(result.outputTokens,4)
    }

    func testTextAndSSEFormatting() throws {
        var data = try wire([
            ["type":"response.output_text.delta","item_id":"msg_1","delta":" 5"],
            ["type":"response.output_text.delta","item_id":"msg_1","delta":"2\n"],
            ["type":"response.output_text.done","text":" 52\n"],final([message])
        ])
        data.append(Data("data: [DONE]\n\n".utf8))
        XCTAssertEqual(try SolStream.parse(data).output,.text("52"))
        let lines = """
        data: {"type":"response.completed",
        data: "response":{"status":"completed","output":[{"type":"message","status":"completed",
        data: "role":"assistant","content":[{"type":"output_text","text":"hello"}]}]}}
        """
        XCTAssertEqual(try SolStream.parse(Data(lines.utf8)).output,.text("hello"))
    }

    func testInterruptionsAndErrorsNeverYieldAnAction() throws {
        let done:JSON = ["type":"response.output_item.done","item":call]
        try rejected([done],as:.incomplete)
        try rejected([done,["type":"response.incomplete"],final([call])],as:.incomplete)
        try rejected([done,final([call],status:"incomplete")],as:.incomplete)
        try rejected([done,["type":"response.failed","response":["error":["code":"rate_limit_exceeded"]]]],
                     as:.server("rate_limit_exceeded"))
        try rejected([["type":"error","code":"invalid_request_error"]],as:.server("invalid_request_error"))
        try rejected([final([call]),["type":"response.failed"]])
        var partial = call
        partial["status"] = "in_progress"
        try rejected([final([partial])],as:.incomplete)
        for broken in ["data: {","data: [DONE]\n\n","event: error\ndata: {\"type\":\"response.created\"}\n\n"] {
            var data = Data(broken.utf8)
            data.append(try wire([final([call])]))
            XCTAssertThrowsError(try SolStream.parse(data))
        }
        XCTAssertThrowsError(try SolStream.parse(Data([255])))
    }

    func testRejectsParallelCallsAndAmbiguousOutput() throws {
        try rejected([final([call,call])],as:.ambiguous)
        try rejected([final([message,call])],as:.ambiguous)
        try rejected([final([message,message])],as:.ambiguous)
        try rejected([final([])],as:.ambiguous)
        try rejected([final([call]),final([call])],as:.ambiguous)
        try rejected([["type":"response.output_item.added","item":call],
                      ["type":"response.output_item.added","item":call],final([call])],as:.ambiguous)
        try rejected([["type":"response.output_text.delta","delta":args],final([call])])
        try rejected([["type":"response.function_call_arguments.done","name":"tap","arguments":args],final([message])])
        try rejected([["type":"response.created","response":["id":"resp_2"]],final([call])])
        try rejected([["type":"response.metadata","item":call],final([call])])
    }

    func testMismatchedArgumentsOrTargetsFailClosed() throws {
        for bad in ["", "[]", "{", "null", #"{"element":1}{"element":2}"#] {
            var invalid = call
            invalid["arguments"] = bad
            try rejected([final([invalid])],as:.malformed)
        }
        for bad in [["item_id":"other"],["output_index":1],["name":"type"],["arguments":"{}"]] as [JSON] {
            let event:JSON = ["type":"response.function_call_arguments.done","arguments":args]
            try rejected([event.merging(bad) { _,new in new },final([call])])
        }
        try rejected([["type":"response.function_call_arguments.delta","delta":"{}"],final([call])])
        try rejected([["type":"response.output_text.delta","delta":"wrong"],final([message])])
        var old = call
        old["arguments"] = #"{"element":3}"#
        try rejected([["type":"response.output_item.done","item":old],final([call])])
    }

    func testRefusalsAtAnyStagePreventDispatch() throws {
        var refusal = message
        refusal["content"] = [["type":"refusal","refusal":"No."]]
        try rejected([final([refusal])],as:.refused)
        try rejected([["type":"response.refusal.delta","delta":"No."],final([call])],as:.refused)
        try rejected([["type":"response.content_part.added","part":["type":"refusal"]],final([message])],as:.refused)
    }
}
