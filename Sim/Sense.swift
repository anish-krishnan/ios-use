// macOS-only synthetic UI test host. No access to the phone driver.
import AppKit
import FoundationModels

struct Row: Decodable { let id, role, label:String; let y:Int; let enabled:Bool }
struct Input: Decodable {
    let mode, instructions, payload, title, app:String
    let ids:[String]
    let rows:[Row]
}

@MainActor func crop(_ request:Input) -> NSBitmapImageRep {
    let height = max(340, (request.rows.map(\.y).max() ?? 100) + 64)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:480,pixelsHigh:height,
        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSColor(white:0.956,alpha:1).setFill()
    NSRect(x:0,y:0,width:480,height:height).fill()
    func text(_ value:String, x:Int,y:Int,size:CGFloat,color:NSColor,weight:NSFont.Weight) {
        (value as NSString).draw(at:NSPoint(x:x,y:height-y),withAttributes:[
            .font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color])
    }
    let dark = NSColor(calibratedRed:0.09,green:0.16,blue:0.23,alpha:1)
    let blue = NSColor(calibratedRed:0.03,green:0.29,blue:0.66,alpha:1)
    text(request.app,x:24,y:35,size:16,color:blue,weight:.semibold)
    text(request.title,x:24,y:81,size:29,color:dark,weight:.bold)
    for row in request.rows {
        let actionable = row.role != "text"
        NSColor.white.setFill()
        NSBezierPath(roundedRect:NSRect(x:14,y:height-row.y-27,width:452,height:54),xRadius:11,yRadius:11).fill()
        let ink = row.enabled ? (actionable ? blue : dark) : NSColor.gray
        text(row.id,x:26,y:row.y+9,size:15,color:ink,weight:.semibold)
        text(row.label,x:76,y:row.y+11,size:19,color:ink,weight:actionable ? .medium : .regular)
    }
    NSGraphicsContext.current?.flushGraphics()
    return bitmap
}

@main enum Host {
    @MainActor static func handle(_ input:Input) async throws -> [String:String] {
        let bitmap = input.mode == "text" ? nil : crop(input)
        if input.mode == "render" {
            return ["png":bitmap!.representation(using:.png,properties:[:])!.base64EncodedString()]
        }
        let schema = DynamicGenerationSchema(name:"Decision",properties:[
            .init(name:"id",description:"One visible ID or stop",schema:.init(name:"ID",anyOf:input.ids.sorted()))
        ])
        let format = try GenerationSchema(root:schema,dependencies:[])
        let session = LanguageModelSession(model:.default,instructions:input.instructions)
        let options = GenerationOptions(samplingMode:.greedy,maximumResponseTokens:48)
        let output: GeneratedContent
        if let image = bitmap?.cgImage {
            let attachment = Attachment(image)
            output = try await session.respond(schema:format,options:options) {
                input.payload
                attachment
            }.content
        } else {
            output = try await session.respond(to:input.payload,schema:format,options:options).content
        }
        return ["id":try output.value(String.self,forProperty:"id"),"model":SystemLanguageModel.default.variant.displayName]
    }
    @MainActor static func main() async {
        while let line = readLine() {
            let result:[String:String]
            do { result = try await handle(JSONDecoder().decode(Input.self,from:Data(line.utf8))) }
            catch { result = ["error":String(describing:error)] }
            FileHandle.standardOutput.write(try! JSONEncoder().encode(result) + Data([10]))
        }
    }
}
